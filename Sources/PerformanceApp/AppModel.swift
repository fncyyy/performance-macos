import AppKit
import Observation
import PerformanceCore
import PerformanceHistory
import PerformanceSystem

/// Everything the interface shows, including view state such as the current search.
///
/// Views don't use `@State`: since the macOS 27 SDK it needs a compiler plugin that only
/// ships with Xcode, and this project should build with just the Command Line Tools.
@MainActor @Observable
final class AppModel {
    /// How far back the live graphs go.
    static let liveSeconds = 120.0

    /// Everything running, refreshed every few seconds.
    private(set) var activity: Activity?
    /// Totals and sensors over the past two minutes, newest last.
    private(set) var live: [SystemReading] = []
    /// The latest totals and sensors.
    var now: SystemReading? { live.last }
    let preferences: Preferences
    /// Opens windows and so on. Set by the app delegate.
    @ObservationIgnored var commands = AppCommands()

    // The panel
    var metric = Metric.cpu
    var hoveredRow: String?

    // Slowdowns
    /// From the past day, newest first.
    private(set) var recentIncidents: [Incident] = []
    /// Noticed since the user last looked.
    private(set) var unseenIncidents = Set(UserDefaults.standard.stringArray(forKey: "unseenIncidents") ?? []) {
        didSet { if !isDemo { UserDefaults.standard.set(unseenIncidents.sorted(), forKey: "unseenIncidents") } }
    }
    /// Why history isn't being saved.
    private(set) var historyProblem: String?

    // The window
    var screen = Screen.overview { didSet { if screen != oldValue { refreshHistory() } } }
    /// What the History screen shows.
    let past: HistoryModel
    var selection: AppUsage.ID?
    var filter = Filter.all
    var search = ""
    var order = [KeyPathComparator(\AppUsage.cpu, order: .reverse)]

    var settingsPane = SettingsPane.general

    let isDemo: Bool
    /// What is on screen decides how often to look.
    @ObservationIgnored var isPanelOpen = false { didSet { visibilityChanged(from: oldValue, to: isPanelOpen) } }
    @ObservationIgnored var isWindowVisible = false { didSet { visibilityChanged(from: oldValue, to: isWindowVisible) } }
    @ObservationIgnored private var hasBaseline = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var liveLoop: Task<Void, Never>?
    @ObservationIgnored private var lastMemoryRefresh: ContinuousClock.Instant?
    @ObservationIgnored private var lastHistoryRefresh: ContinuousClock.Instant?
    @ObservationIgnored private let monitor = ActivityMonitor()
    @ObservationIgnored private let recorder: Recorder

    init(isDemo: Bool = false, historyURL: URL = Recorder.defaultURL, demoDate: Date = Date()) {
        self.isDemo = isDemo
        preferences = Preferences(defaults: isDemo ? nil : .standard)
        recorder = Recorder(url: isDemo ? nil : historyURL)
        if isDemo {
            let history = DemoHistory(now: demoDate)
            past = HistoryModel(source: history, now: { demoDate })
            recentIncidents = history.recorded(since: demoDate.addingTimeInterval(-86_400))
            activity = DemoData.activity
            live = DemoData.live
        } else {
            past = HistoryModel(source: recorder)
        }
    }

    var headline: Headline? { activity.map(Headline.init) }
    var ongoingIncident: Incident? { recentIncidents.first(where: \.isOngoing) }
    /// The latest slowdown the user hasn't looked at yet.
    var unseenIncident: Incident? { recentIncidents.first { unseenIncidents.contains($0.id.uuidString) } }

    func start() {
        guard !isDemo else { return }
        startLive()
        loop?.cancel()
        loop = Task { [weak self, monitor] in
            if self?.hasBaseline == false {
                await self?.refreshRecentIncidents()
                // Rates need two readings, so the first one is only a starting point.
                _ = await monitor.sample()
                self?.hasBaseline = true
                try? await Task.sleep(for: .seconds(1))
            }
            while !Task.isCancelled {
                guard let self else { return }
                let seconds = interval
                // Macs overload for reasons only `ps` can see, such as Spotlight, so look more often while it lasts.
                let isOverloaded = (activity?.system.cpu ?? 0) >= 0.85
                let activity = await monitor.sample(psInterval: isOverloaded ? 5 : seconds < 5 ? 10 : 30)
                show(activity)
                await record(activity)
                // Letting macOS shift the wake-up saves power.
                try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(seconds / 10))
            }
        }
    }

    /// Totals and sensors have their own pace, because they're far cheaper to read than every process.
    private func startLive() {
        liveLoop?.cancel()
        liveLoop = Task { [weak self, monitor] in
            if self?.live.isEmpty == true {
                // Rates need two readings, so the first one is only a starting point.
                _ = await monitor.live()
                try? await Task.sleep(for: .milliseconds(500))
            }
            while !Task.isCancelled {
                guard let isWatched = self?.showsTemperatures else { return }
                let reading = await monitor.live(isWatched: isWatched)
                guard let self, !Task.isCancelled else { return }
                live.removeAll { reading.date.timeIntervalSince($0.date) > Self.liveSeconds + 10 }
                live.append(reading)
                let seconds = ProcessInfo.processInfo.isLowPowerModeEnabled ? 5 : preferences.updateInterval
                try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(seconds / 10))
            }
        }
    }

    /// Merged ones don't count: they come with every CPU readout, which should stay cheap. They can be ten seconds old.
    private var showsTemperatures: Bool {
        isPanelOpen || isWindowVisible || preferences.menuBarItems.contains { $0.use != nil && !preferences.isMerged($0) }
    }

    private var interval: Double {
        if ProcessInfo.processInfo.isLowPowerModeEnabled { return 5 }
        return isPanelOpen ? 2 : isWindowVisible ? 3 : 5
    }

    private func visibilityChanged(from old: Bool, to new: Bool) {
        guard new, !old else { return }
        start() // Bring everything up to date now instead of at the next pass.
        refreshMemoryIfNeeded()
        if isPanelOpen { unseenIncidents = [] }
        if isWindowVisible { refreshHistory() }
    }

    /// Saves what's unfinished, before quitting.
    func stop() async {
        loop?.cancel()
        liveLoop?.cancel()
        if !isDemo { await recorder.finish() }
    }

    private func show(_ activity: Activity) {
        self.activity = activity
        refreshMemoryIfNeeded()
    }

    /// Exact memory for macOS processes is expensive, so without anyone looking it's only refreshed often enough
    /// for later slowdowns to be compared with something real.
    private func refreshMemoryIfNeeded() {
        guard !isDemo else { return }
        let now = ContinuousClock.now
        let isNeeded = isPanelOpen || isWindowVisible || (activity?.system.pressure ?? .normal) > .normal
        if let last = lastMemoryRefresh, now - last < .seconds(isNeeded ? 60 : 1800) { return }
        lastMemoryRefresh = now
        Task { await monitor.refreshSystemMemory() }
    }

    // MARK: - Slowdowns

    private func record(_ activity: Activity) async {
        let changes = await recorder.record(
            activity, uptime: uptimeNanoseconds(), frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            ignoredApps: Set(preferences.ignoredApps.keys)
        )
        let isDue = lastHistoryRefresh.map { ContinuousClock.now - $0 >= .seconds(60) } ?? true
        guard !changes.isEmpty || isDue else { return }
        await refreshRecentIncidents()
        refreshHistory()
        for case .started(let incident, causedByFrontmost: false) in changes {
            if !isPanelOpen { unseenIncidents.insert(incident.id.uuidString) }
            if preferences.notifiedKinds.contains(incident.kind) { commands.notify(incident) }
        }
    }

    private func refreshRecentIncidents() async {
        lastHistoryRefresh = .now
        let incidents = await recorder.incidents(since: Date(timeIntervalSinceNow: -86_400))
        if incidents != recentIncidents { recentIncidents = incidents }
        let problem = await recorder.problem
        if problem != historyProblem { historyProblem = problem }
    }

    /// Only while someone is looking at it.
    private func refreshHistory() {
        guard screen == .history, isWindowVisible || isDemo else { return }
        unseenIncidents = []
        Task { await past.reload() }
    }

    /// Asks first.
    func deleteHistory() {
        let alert = NSAlert()
        alert.messageText = "Delete all history?"
        alert.informativeText = "This removes everything Performance has recorded, including past slowdowns. You can't undo this."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        commands.removeNotifications()
        Task { await deleteHistoryNow() }
    }

    private func deleteHistoryNow() async {
        do {
            try await recorder.deleteAll()
        } catch {
            NSAlert(error: error).runModal()
        }
        unseenIncidents = []
        past.clearSelection()
        await refreshRecentIncidents()
        refreshHistory()
    }

    var historyActions: HistoryActions {
        HistoryActions(
            canQuit: { [isDemo] app in isDemo ? app.kind == .app : app.running != nil },
            quit: { [isDemo] app in if !isDemo { app.running?.terminate() } },
            showInList: { [weak self] in self?.showRunning($0) },
            isIgnored: { [weak self] in self?.preferences.ignoredApps[$0.id] != nil },
            setIgnored: { [weak self] in self?.preferences.setIgnored($0.id, name: $0.name, $1) }
        )
    }

    // MARK: - Getting around

    func show(_ screen: Screen) {
        self.screen = screen
        commands.showWindow()
    }

    /// Shows one app in the list of everything running.
    func showApp(_ id: AppUsage.ID) {
        filter = .all
        search = ""
        selection = id
        show(.apps)
    }

    func showIncident(_ id: Incident.ID) {
        show(.history)
        past.show(id)
    }

    func showSettings(_ pane: SettingsPane? = nil) {
        if let pane { settingsPane = pane }
        commands.showSettings()
    }

    private func showRunning(_ app: AppIdentity) {
        if activity?.apps.contains(where: { $0.id == app.id }) == true { return showApp(app.id) }
        let alert = NSAlert()
        alert.messageText = "\(app.name) isn't running now"
        alert.runModal()
    }
}

/// What views can ask of the rest of the app. Does nothing in demos and screenshots.
@MainActor
struct AppCommands {
    var showWindow: () -> Void = {}
    var showSettings: () -> Void = {}
    var closeWelcome: () -> Void = {}
    var openPanel: () -> Void = {}
    var notify: (Incident) -> Void = { _ in }
    var removeNotifications: () -> Void = {}
}

enum Screen: String, CaseIterable { case overview = "Overview", apps = "Apps", history = "History" }

/// What the panel shows details for.
enum Metric: String, CaseIterable { case cpu = "CPU", gpu = "GPU", memory = "RAM", power = "Power" }

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General", menuBar = "Menu Bar", notifications = "Notifications", history = "History", about = "About"
    var id: Self { self }
}

enum Filter: String, CaseIterable {
    case all = "Everything", app = "Apps", command = "Commands", background = "Background", system = "macOS"

    func includes(_ app: AppUsage) -> Bool {
        switch self {
        case .all: true
        case .app: app.identity.kind == .app
        case .command: app.identity.kind == .command
        case .background: app.identity.kind == .background
        case .system: app.identity.kind == .system
        }
    }
}
