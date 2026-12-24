import Foundation
import PerformanceCore

/// Averages passes into one-minute records.
public struct MinuteRecorder: Sendable {
    private struct Total {
        var identity: AppIdentity
        var cpu = 0.0
        var memory = 0.0

        mutating func add(_ app: AppUsage, weight: Double) {
            cpu += app.cpu * weight
            memory += Double(app.memory) * weight
        }
    }

    /// How many apps to keep by processor, and again by memory.
    private static let kept = 10

    private var minute: Double?
    private var previous: Date?
    private var seconds = 0.0
    private var cpu = 0.0
    private var cpuPeak = 0.0
    private var memoryUsed = 0.0
    private var memoryTotal: UInt64 = 0
    private var pressure = MemoryPressure.normal
    private var thermal = ThermalLevel.normal
    private var apps: [String: Total] = [:]

    public init() {}

    /// Called on every pass (every 2-5 s, irregular). Returns the finished minute when `activity` belongs to
    /// another wall-clock minute. That is normally a later one, or an earlier one if the clock was set back.
    public mutating func add(_ activity: Activity) -> MinuteRecord? {
        let system = activity.system
        let now = (system.date.timeIntervalSince1970 / 60).rounded(.down)
        let finished = now == minute ? nil : flush()
        minute = now

        // A reading describes the time since the one before it. After sleep that can be hours, so it's capped.
        // With nothing before it, or after the clock was set back, it counts a little.
        let elapsed = previous.map { system.date.timeIntervalSince($0) } ?? 0
        let weight = elapsed > 0 ? min(elapsed, 10) : 1
        previous = system.date

        seconds += weight
        cpu += system.cpu * weight
        cpuPeak = max(cpuPeak, system.cpu)
        memoryUsed += Double(system.memoryUsed) * weight
        memoryTotal = system.memoryTotal
        pressure = max(pressure, system.pressure)
        thermal = max(thermal, system.thermal)
        for app in activity.apps {
            apps[app.identity.id, default: Total(identity: app.identity)].add(app, weight: weight)
        }
        return finished
    }

    /// The unfinished minute, for quitting. Clears it.
    public mutating func flush() -> MinuteRecord? {
        guard let minute else { return nil }
        let record = MinuteRecord(
            date: Date(timeIntervalSince1970: minute * 60), cpu: cpu / seconds, cpuPeak: cpuPeak,
            memoryUsed: UInt64(memoryUsed / seconds), memoryTotal: memoryTotal,
            pressure: pressure, thermal: thermal, apps: top()
        )
        let previous = previous
        self = MinuteRecorder()
        self.previous = previous
        return record
    }

    /// The busiest apps and the largest ones, busiest first.
    private func top() -> [MinuteRecord.App] {
        func busier(_ a: Total, _ b: Total) -> Bool {
            (a.cpu, a.memory, b.identity.id) > (b.cpu, b.memory, a.identity.id)
        }
        let busiest = apps.values.filter { $0.cpu > 0 }.sorted(by: busier).prefix(Self.kept)
        let chosen = Set(busiest.map(\.identity.id))
        // The kernel's memory isn't comparable with an app's.
        let largest = apps.values.filter { $0.memory > 0 && $0.identity.id != AppIdentity.kernel.id }
            .sorted { ($0.memory, $1.identity.id) > ($1.memory, $0.identity.id) }.prefix(Self.kept)
        return (busiest + largest.filter { !chosen.contains($0.identity.id) }.sorted(by: busier)).map {
            // Divided by the whole minute, so time when the app wasn't running counts as zero.
            .init(
                identity: $0.identity, cpu: $0.cpu / seconds,
                memory: $0.identity.id == AppIdentity.kernel.id ? 0 : UInt64($0.memory / seconds)
            )
        }
    }
}
