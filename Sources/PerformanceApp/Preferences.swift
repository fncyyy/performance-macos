import AppKit
import Observation
import PerformanceCore
import ServiceManagement

/// Everything the user can choose. Saved as soon as it changes.
@MainActor @Observable
final class Preferences {
    /// What can be shown in the menu bar, in the order it appears there.
    enum MenuBarItem: String, CaseIterable, Identifiable {
        case cpu, gpu, memory, power, cpuTemperature, gpuTemperature, network, battery
        var id: Self { self }

        /// For a temperature, how busy the same part is.
        var use: Self? {
            switch self {
            case .cpuTemperature: .cpu
            case .gpuTemperature: .gpu
            default: nil
            }
        }
    }

    enum MemoryFormat: String, CaseIterable { case percent, gigabytes }
    enum TemperatureUnit: String, CaseIterable { case celsius, fahrenheit }

    var menuBarItems: Set<MenuBarItem> { didSet { save(menuBarItems.map(\.rawValue).sorted(), "menuBarItems") } }
    /// Shows CPU and GPU temperature below their use, which takes less room than side by side.
    var mergesTemperatures: Bool { didSet { save(mergesTemperatures, "mergesTemperatures") } }
    var memoryFormat: MemoryFormat { didSet { save(memoryFormat.rawValue, "memoryFormat") } }
    var temperatureUnit: TemperatureUnit { didSet { save(temperatureUnit.rawValue, "temperatureUnit") } }
    static let updateIntervals = [1.0, 2, 3, 5]
    /// Seconds between updates of the live numbers, one of `updateIntervals`.
    var updateInterval: Double { didSet { save(updateInterval, "updateInterval") } }
    /// Kinds of slowdown to send notifications about.
    var notifiedKinds: Set<Incident.Kind> {
        didSet { save(Set(Incident.Kind.allCases).subtracting(notifiedKinds).map(\.rawValue).sorted(), "mutedKinds") }
    }
    /// Names of apps that may be busy in the background, by their ids.
    private(set) var ignoredApps: [String: String] { didSet { save(ignoredApps, "ignoredApps") } }
    var hasSeenWelcome: Bool { didSet { save(hasSeenWelcome, "hasSeenWelcome") } }

    /// Turned off in System Settings, so `notifiedKinds` has no effect.
    var notificationsAreBlocked = false
    private(set) var opensAtLogin = SMAppService.mainApp.status == .enabled

    /// Nil for demos, which start with the defaults and save nothing.
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        menuBarItems = defaults?.stringArray(forKey: "menuBarItems").map { Set($0.compactMap(MenuBarItem.init)) } ?? [.cpu, .memory, .power]
        mergesTemperatures = defaults?.object(forKey: "mergesTemperatures") as? Bool ?? true
        memoryFormat = defaults?.string(forKey: "memoryFormat").flatMap(MemoryFormat.init) ?? .percent
        temperatureUnit = defaults?.string(forKey: "temperatureUnit").flatMap(TemperatureUnit.init)
            ?? (defaults != nil && Locale.current.measurementSystem == .us ? .fahrenheit : .celsius)
        let interval = defaults?.double(forKey: "updateInterval") ?? 0
        updateInterval = Self.updateIntervals.contains(interval) ? interval : 2
        let muted = Set(defaults?.stringArray(forKey: "mutedKinds") ?? [])
        notifiedKinds = Set(Incident.Kind.allCases.filter { !muted.contains($0.rawValue) })
        ignoredApps = defaults?.dictionary(forKey: "ignoredApps") as? [String: String] ?? [:]
        hasSeenWelcome = defaults?.bool(forKey: "hasSeenWelcome") ?? true
    }

    /// Whether this temperature is part of another readout instead of one of its own.
    func isMerged(_ item: MenuBarItem) -> Bool {
        guard mergesTemperatures, let use = item.use else { return false }
        return menuBarItems.contains(use)
    }

    func setIgnored(_ id: String, name: String, _ isIgnored: Bool) { ignoredApps[id] = isIgnored ? name : nil }

    /// The user can also change this in System Settings.
    func refreshOpensAtLogin() { opensAtLogin = SMAppService.mainApp.status == .enabled }

    func setOpensAtLogin(_ wanted: Bool) {
        guard defaults != nil else { return }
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

    private func save(_ value: Any, _ key: String) { defaults?.set(value, forKey: key) }
}
