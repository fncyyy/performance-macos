import AppKit
import Observation
import PerformanceCore
import PerformanceHistory
import PerformanceSystem
import ServiceManagement

/// Everything the interface shows, including view state such as the current search.
///
/// Views don't use `@State`: since the macOS 27 SDK it needs a compiler plugin that only
/// ships with Xcode, and this project should build with just the Command Line Tools.
@MainActor @Observable
final class AppModel {
    struct Point {
        var date: Date
        var value: Double
    }

    static let historySeconds = 120.0

    private(set) var activity: Activity?
    /// Processor use, newest last.
    private(set) var history: [Point] = []

    // The panel
    var ranking = Ranking.processor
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
    var screen = Screen.running { didSet { if screen != oldValue { refreshHistory() } } }
    /// What the History screen shows.
    let past: HistoryModel
    var selection: AppUsage.ID?
    var filter = Filter.all
    var search = ""
    var order = [KeyPathComparator(\AppUsage.cpu, order: .reverse)]

    // Settings
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled
    var showsPercentInMenuBar = UserDefaults.standard.bool(forKey: "showsPercentInMenuBar") {
        didSet { UserDefaults.standard.set(showsPercentInMenuBar, forKey: "showsPercentInMenuBar") }
    }
    /// Kinds of slowdown the user doesn't want notifications about.
    var mutedKinds = Set(UserDefaults.standard.stringArray(forKey: "mutedKinds") ?? []) {
        didSet { UserDefaults.standard.set(mutedKinds.sorted(), forKey: "mutedKinds") }
    }
    /// Turned off in System Settings, so the choices above have no effect.
    var notificationsAreBlocked = false
    /// Names of apps that may be busy in the background, by their ids.
    private(set) var ignoredApps = UserDefaults.standard.dictionary(forKey: "ignoredApps") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(ignoredApps, forKey: "ignoredApps") }
    }

    let isDemo: Bool
    /// What is on screen decides how often to look.
    @ObservationIgnored var isPanelOpen = false { didSet { visibilityChanged(from: oldValue, to: isPanelOpen) } }
    @ObservationIgnored var isWindowVisible = false { didSet { visibilityChanged(from: oldValue, to: isWindowVisible) } }
    @ObservationIgnored private var hasBaseline = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastMemoryRefresh: ContinuousClock.Instant?
    @ObservationIgnored private var lastHistoryRefresh: ContinuousClock.Instant?
    @ObservationIgnored private let monitor = ActivityMonitor()
    @ObservationIgnored private let recorder: Recorder
    /// Called with slowdowns worth a notification.
    @ObservationIgnored var notify: (Incident) -> Void = { _ in }

    init(isDemo: Bool = false, historyURL: URL = Recorder.defaultURL, demoDate: Date = Date()) {
        self.isDemo = isDemo
        recorder = Recorder(url: isDemo ? nil : historyURL)
        if isDemo {
            let history = DemoHistory(now: demoDate)
            past = HistoryModel(source: history, now: { demoDate })
            recentIncidents = history.recorded(since: demoDate.addingTimeInterval(-86_400))
            activity = DemoData.activity
            self.history = DemoData.history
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
        if !isDemo { await recorder.finish() }
    }

    func setOpensAtLogin(_ wanted: Bool) {
        do {
            if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSAlert(error: error).runModal()
        }
        let status = SMAppService.mainApp.status
        opensAtLogin = status == .enabled
        // macOS can require the user to allow it first.
        if wanted, status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    private func show(_ activity: Activity) {
        self.activity = activity
        let now = activity.system.date
        history.removeAll { now.timeIntervalSince($0.date) > Self.historySeconds + 10 }
        history.append(Point(date: now, value: activity.system.cpu))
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
            ignoredApps: Set(ignoredApps.keys)
        )
        let isDue = lastHistoryRefresh.map { ContinuousClock.now - $0 >= .seconds(60) } ?? true
        guard !changes.isEmpty || isDue else { return }
        await refreshRecentIncidents()
        refreshHistory()
        for case .started(let incident, causedByFrontmost: false) in changes {
            if !isPanelOpen { unseenIncidents.insert(incident.id.uuidString) }
            if !mutedKinds.contains(incident.kind.rawValue) { notify(incident) }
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

    func setIgnored(_ id: String, name: String, _ isIgnored: Bool) { ignoredApps[id] = isIgnored ? name : nil }

    func deleteHistory() async {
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
            isIgnored: { [weak self] in self?.ignoredApps[$0.id] != nil },
            setIgnored: { [weak self] in self?.setIgnored($0.id, name: $0.name, $1) }
        )
    }

    private func showRunning(_ app: AppIdentity) {
        guard activity?.apps.contains(where: { $0.id == app.id }) == true else {
            let alert = NSAlert()
            alert.messageText = "\(app.name) isn't running now"
            alert.runModal()
            return
        }
        filter = .all
        search = ""
        selection = app.id
        screen = .running
    }
}

enum Screen: String, CaseIterable { case running = "Running Now", history = "History" }

enum Ranking: String, CaseIterable { case processor = "Processor", memory = "Memory" }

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
