import Foundation
import IOKit
import PerformanceCore

/// Reads the battery. Asks for single values, because everything the battery reports at once is slow to copy.
final class BatterySampler {
    private let service: io_service_t
    /// What System Settings shows as "Maximum Capacity". See `readMaximumCapacity`.
    var maximumCapacity: Double?

    /// Nil on Macs without a battery.
    init?() {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0, value("BatteryInstalled") != 0, value("CurrentCapacity") != nil else { return nil }
    }

    /// Also runs when `init` gives up.
    deinit { if service != 0 { IOObjectRelease(service) } }

    var isPluggedIn: Bool { value("ExternalConnected") == 1 }

    func sample() -> SensorReading.Battery? {
        Self.battery(value, maximumCapacity: maximumCapacity)
    }

    /// The battery's own estimate, for when macOS won't say. It can be several percent lower than what macOS shows.
    func estimatedCapacity() -> Double? {
        guard let now = value("NominalChargeCapacity") ?? value("AppleRawMaxCapacity"),
              let new = value("DesignCapacity"), now > 0, new > 0 else { return nil }
        return min(1, Double(now) / Double(new))
    }

    private func value(_ key: String) -> Int? {
        let property = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)
        return (property?.takeRetainedValue() as? NSNumber)?.intValue // Yes and no become 1 and 0.
    }

    static func battery(_ value: (String) -> Int?, maximumCapacity: Double?) -> SensorReading.Battery? {
        guard let level = value("CurrentCapacity") else { return nil }
        let full = value("MaxCapacity") ?? 100
        let isPluggedIn = value("ExternalConnected") == 1
        let isCharging = value("IsCharging") == 1
        // Plugged in without charging, it neither fills nor empties.
        let minutes = isCharging ? value("AvgTimeToFull") : isPluggedIn ? nil : value("AvgTimeToEmpty")
        return SensorReading.Battery(
            level: full > 0 ? min(1, max(0, Double(level) / Double(full))) : 0,
            isPluggedIn: isPluggedIn, isCharging: isCharging,
            minutesLeft: minutes.flatMap { $0 > 0 && $0 < 65535 ? $0 : nil }, // 65535 means unknown.
            cycles: value("CycleCount"), health: maximumCapacity
        )
    }

    // MARK: - Maximum capacity

    /// macOS smooths this figure and only gives it to its own tools, so ask one of them. Takes about 40 ms of CPU time.
    static func readMaximumCapacity() -> Double? {
        ProcessSampler.run("/usr/sbin/system_profiler", ["-json", "SPPowerDataType"]).flatMap(maximumCapacity(fromProfile:))
    }

    static func maximumCapacity(fromProfile json: String) -> Double? {
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let sections = root["SPPowerDataType"] as? [[String: Any]] else { return nil }
        for section in sections {
            guard let health = section["sppower_battery_health_info"] as? [String: Any],
                  let text = health["sppower_battery_health_maximum_capacity"] as? String, // "98 %"
                  let percent = Double(text.filter(\.isNumber)), percent > 0, percent <= 100 else { continue }
            return percent / 100
        }
        return nil
    }
}
