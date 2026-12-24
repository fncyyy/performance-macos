import Foundation
import PerformanceCore

/// Exactly what the menu bar shows, as text. Two equal readouts look the same, so nothing needs drawing again.
struct MenuBarReadout: Equatable, Sendable {
    typealias Kind = Preferences.MenuBarItem

    struct Item: Equatable, Sendable {
        var kind: Kind
        /// Set if `top` is how busy this part is and `bottom` its temperature. Goes sideways next to them.
        var side: String?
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
        live: [SystemReading], chosen: Set<Kind>, mergesTemperatures: Bool = true, memoryFormat: Preferences.MemoryFormat = .percent,
        unit: Preferences.TemperatureUnit = .celsius, ongoing: Incident? = nil, unseen: Incident? = nil
    ) {
        for kind in Kind.allCases where chosen.contains(kind) && Self.exists(kind, in: live) {
            // Already below the use of the same part.
            if mergesTemperatures, let use = kind.use, items.contains(where: { $0.kind == use }) { continue }
            var item = Self.item(kind, live.last, memoryFormat, unit)
            if mergesTemperatures, let warmth = Kind.allCases.first(where: { $0.use == kind }), Self.exists(warmth, in: live) {
                item = Self.merged(item, Self.item(warmth, live.last, memoryFormat, unit))
            }
            items.append(item)
        }
        badge = ongoing != nil ? .ongoing : unseen != nil ? .unseen : nil
        let incident = (ongoing ?? unseen).map { ["\($0.title). \($0.causeText)"] } ?? []
        let lines = incident + items.map(\.words)
        if !lines.isEmpty { tooltip = lines.joined(separator: "\n") }
    }

    @MainActor init(_ model: AppModel, showsSlowdowns: Bool = true) {
        let preferences = model.preferences
        self.init(
            live: model.live, chosen: preferences.menuBarItems, mergesTemperatures: preferences.mergesTemperatures,
            memoryFormat: preferences.memoryFormat, unit: preferences.temperatureUnit,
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

    private static func merged(_ use: Item, _ temperature: Item) -> Item {
        Item(
            kind: use.kind, side: use.top, top: use.bottom, bottom: temperature.bottom, widest: use.widest,
            words: use.words + "\n" + temperature.words
        )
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
