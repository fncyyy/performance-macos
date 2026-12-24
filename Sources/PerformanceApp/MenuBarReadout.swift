import Foundation
import PerformanceCore

/// Exactly what the menu bar shows, as text. Two equal readouts look the same, so nothing needs drawing again.
struct MenuBarReadout: Equatable, Sendable {
    typealias Kind = Preferences.MenuBarItem

    struct Item: Equatable, Sendable {
        var kind: Kind
        /// The small first line, or the upload speed.
        var top: String
        var bottom: String
        /// The longest `bottom` can get. Its width is always kept free, so that nothing moves as numbers change.
        var widest: String
        /// The same in words.
        var words: String
    }

    enum Badge: String, Sendable {
        case ongoing = "exclamationmark.triangle"
        case unseen = "clock.badge.exclamationmark"
    }

    /// Empty shows a gauge instead.
    var items: [Item] = []
    var badge: Badge?
    var tooltip = "Performance"

    init(
        live: [SystemReading], chosen: Set<Kind>, memoryFormat: Preferences.MemoryFormat = .percent,
        unit: Preferences.TemperatureUnit = .celsius, ongoing: Incident? = nil, unseen: Incident? = nil
    ) {
        items = Kind.allCases
            .filter { chosen.contains($0) && Self.exists($0, in: live) }
            .map { Self.item($0, live.last, memoryFormat, unit) }
        badge = ongoing != nil ? .ongoing : unseen != nil ? .unseen : nil
        let incident = (ongoing ?? unseen).map { ["\($0.title). \($0.causeText)"] } ?? []
        let lines = incident + items.map(\.words)
        if !lines.isEmpty { tooltip = lines.joined(separator: "\n") }
    }

    @MainActor init(_ model: AppModel, showsSlowdowns: Bool = true) {
        let preferences = model.preferences
        self.init(
            live: model.live, chosen: preferences.menuBarItems, memoryFormat: preferences.memoryFormat, unit: preferences.temperatureUnit,
            ongoing: showsSlowdowns ? model.ongoingIncident : nil, unseen: showsSlowdowns ? model.unseenIncident : nil
        )
    }

    /// Whether this Mac has the hardware. One reading without a value could be a hiccup, so this looks at all of them.
    private static func exists(_ kind: Kind, in live: [SystemReading]) -> Bool {
        live.isEmpty || live.contains { reading in
            switch kind {
            case .cpu, .memory, .network: true
            case .gpu: reading.gpu != nil
            case .power: reading.sensors.systemPower != nil
            case .cpuTemperature: reading.sensors.temperature(.cpu) != nil
            case .gpuTemperature: reading.sensors.temperature(.gpu) != nil
            case .battery: reading.sensors.battery != nil
            }
        }
    }

    private static func item(
        _ kind: Kind, _ now: SystemReading?, _ memoryFormat: Preferences.MemoryFormat, _ unit: Preferences.TemperatureUnit
    ) -> Item {
        switch kind {
        case .cpu:
            return percent(kind, "CPU", now?.cpu, "CPU")
        case .gpu:
            return percent(kind, "GPU", now?.gpu, "GPU")
        case .memory:
            guard memoryFormat == .gigabytes, let now else { return percent(kind, "RAM", now?.memoryUse, "RAM") }
            let text = PanelText.gigabytes(now)
            return Item(
                kind: kind, top: "RAM", bottom: text.used + "/" + text.total,
                widest: (now.memoryTotal >= PanelText.hundredGigabytes ? "00.0" : text.total) + "/" + text.total,
                words: "RAM \(text.used) of \(text.total) GB"
            )
        case .power:
            let watts = now?.sensors.systemPower.map { "\(Int($0.rounded()))" }
            return Item(kind: kind, top: "PWR", bottom: watts.map { $0 + "W" } ?? "–", widest: "000W", words: "Power \(watts.map { $0 + " W" } ?? "unknown")")
        case .cpuTemperature:
            return temperature(kind, "CPU", now?.sensors.temperature(.cpu), unit)
        case .gpuTemperature:
            return temperature(kind, "GPU", now?.sensors.temperature(.gpu), unit)
        case .network:
            let up = now.map { Format.rate($0.networkOut) } ?? "–", down = now.map { Format.rate($0.networkIn) } ?? "–"
            return Item(kind: kind, top: up, bottom: down, widest: "0000 MB/s", words: "Network \(down) down, \(up) up")
        case .battery:
            let battery = now?.sensors.battery
            var item = percent(kind, "BAT", battery?.level, "Battery")
            if battery?.isCharging == true { item.words += ", charging" }
            return item
        }
    }

    private static func percent(_ kind: Kind, _ label: String, _ share: Double?, _ name: String) -> Item {
        Item(kind: kind, top: label, bottom: Format.percent(share), widest: "100%", words: "\(name) \(share == nil ? "unknown" : Format.percent(share))")
    }

    private static func temperature(_ kind: Kind, _ part: String, _ celsius: Double?, _ unit: Preferences.TemperatureUnit) -> Item {
        let text = Format.temperature(celsius, unit)
        // The unit's letter is left out to save room.
        let short = celsius == nil ? text : String(text.dropLast())
        return Item(kind: kind, top: part, bottom: short, widest: "000°", words: "\(part) temperature \(celsius == nil ? "unknown" : text)")
    }
}
