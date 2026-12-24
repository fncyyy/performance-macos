import AppKit
import Observation
import PerformanceCore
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
    var hoveredApp: AppUsage.ID?

    // The window
    var selection: AppUsage.ID?
    var filter = Filter.all
    var search = ""
    var order = [KeyPathComparator(\AppUsage.cpu, order: .reverse)]

    // Settings
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled
    var showsPercentInMenuBar = UserDefaults.standard.bool(forKey: "showsPercentInMenuBar") {
        didSet { UserDefaults.standard.set(showsPercentInMenuBar, forKey: "showsPercentInMenuBar") }
    }

    let isDemo: Bool
    /// What is on screen decides how often to look.
    @ObservationIgnored var isPanelOpen = false { didSet { visibilityChanged(from: oldValue, to: isPanelOpen) } }
    @ObservationIgnored var isWindowVisible = false { didSet { visibilityChanged(from: oldValue, to: isWindowVisible) } }
    @ObservationIgnored private var hasBaseline = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastMemoryRefresh: ContinuousClock.Instant?
    @ObservationIgnored private let monitor = ActivityMonitor()

    init(isDemo: Bool = false) {
        self.isDemo = isDemo
        if isDemo { loadDemo() }
    }

    var headline: Headline? { activity.map(Headline.init) }

    func start() {
        guard !isDemo else { return }
        loop?.cancel()
        loop = Task { [weak self, monitor] in
            if self?.hasBaseline == false {
                // Rates need two readings, so the first one is only a starting point.
                _ = await monitor.sample()
                self?.hasBaseline = true
                try? await Task.sleep(for: .seconds(1))
            }
            while !Task.isCancelled {
                guard let seconds = self?.interval else { return }
                let activity = await monitor.sample(psInterval: seconds < 5 ? 10 : 20)
                self?.show(activity)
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
        if isPanelOpen || isWindowVisible { refreshMemoryIfNeeded() }
    }

    private func refreshMemoryIfNeeded() {
        guard !isDemo else { return }
        let now = ContinuousClock.now
        if let last = lastMemoryRefresh, now - last < .seconds(60) { return }
        lastMemoryRefresh = now
        Task { await monitor.refreshSystemMemory() }
    }

    private func loadDemo() {
        activity = DemoData.activity
        history = DemoData.history
    }
}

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
