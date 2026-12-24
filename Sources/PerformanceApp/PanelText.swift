import Foundation
import PerformanceCore

/// What the panel and menu bar say, kept apart from how they look.
enum PanelText {
    static let hundredGigabytes: UInt64 = 100 << 30

    /// "11.4" and "16.0". From 100 GB on the decimal is dropped, because it no longer matters and takes room.
    static func gigabytes(_ system: SystemReading) -> (used: String, total: String) {
        func text(_ bytes: UInt64) -> String {
            let value = Double(bytes) / 1_073_741_824
            return String(format: value < 99.95 ? "%.1f" : "%.0f", value)
        }
        return (text(system.memoryUsed), text(system.memoryTotal))
    }

    /// A tile's big number, split so that the unit can be smaller.
    static func main(_ metric: Metric, _ system: SystemReading, _ format: Preferences.MemoryFormat) -> (number: String, unit: String) {
        func percent(_ share: Double?) -> (String, String) {
            share == nil ? ("–", "") : (String(Format.percent(share).dropLast()), "%")
        }
        switch metric {
        case .cpu: return percent(system.cpu)
        case .gpu: return percent(system.gpu)
        case .memory: return format == .percent ? percent(system.memoryUse) : (gigabytes(system).used, "GB")
        case .power:
            guard let watts = system.sensors.systemPower else { return ("–", "") }
            return (String(Format.watts(watts).dropLast(2)), "W")
        }
    }

    /// The line below a tile's number, or nil if there is nothing to say.
    static func note(
        _ metric: Metric, _ system: SystemReading, _ format: Preferences.MemoryFormat, _ unit: Preferences.TemperatureUnit
    ) -> String? {
        switch metric {
        case .cpu:
            return system.sensors.temperature(.cpu).map { Format.temperature($0, unit) } ?? "\(system.cores) cores"
        case .gpu:
            if let celsius = system.sensors.temperature(.gpu) { return Format.temperature(celsius, unit) }
            return system.gpu == nil ? "Not reported" : nil
        case .memory:
            return format == .percent ? Format.memoryUse(system, .gigabytes) : "\(Format.percent(system.memoryUse)) of \(gigabytes(system).total)"
        case .power:
            guard let battery = system.sensors.battery else { return "Plugged in" }
            if battery.isCharging { return "Charging" }
            return battery.isPluggedIn ? "Plugged in" : "On battery"
        }
    }

    static func battery(_ battery: SensorReading.Battery) -> String {
        let time = battery.minutesLeft.map { HistoryFormat.duration(Double($0) * 60) }
        if battery.isCharging { return time.map { "Charging, full in \($0)" } ?? "Charging" }
        if battery.isPluggedIn { return battery.level >= 0.995 ? "Full" : "Plugged in, not charging" }
        return time.map { "\($0) left" } ?? "On battery"
    }

    /// How many times it was used up and charged, and how much it can still hold.
    static func batteryAge(_ battery: SensorReading.Battery) -> String? {
        let parts = [battery.health.map { "\(Format.percent($0)) health" }, battery.cycles.map { "\($0) cycles" }].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    static func pressure(_ pressure: MemoryPressure) -> String {
        switch pressure {
        case .normal: "Normal"
        case .warning: "High, closing apps helps"
        case .critical: "Very high, close some apps"
        }
    }

    static func fans(_ fans: [SensorReading.Fan]) -> String {
        if fans.allSatisfy({ $0.rpm < 1 }) { return "Off" }
        return fans.map { "\(Int($0.rpm.rounded()))" }.joined(separator: ", ") + " rpm"
    }

    /// A round number above the highest value, for the top of a graph in watts.
    static func ceiling(_ values: [Double]) -> Double {
        let highest = values.max() ?? 0
        return [10, 20, 30, 40, 60, 80, 100, 150, 200, 300, 400].first { $0 >= highest } ?? (highest / 100).rounded(.up) * 100
    }
}
