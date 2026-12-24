import Foundation
import PerformanceCore

/// A made-up month for screenshots and `--demo`. The same moment always gives the same history.
struct DemoHistory: HistorySource {
    private let now: Date
    private let all: [Incident]

    init(now: Date = Date()) {
        self.now = now
        all = Self.incidents(now: now)
    }

    func points(from: Date, to: Date, maximum: Int) async -> [HistoryPoint] {
        let step = max(60, to.timeIntervalSince(from) / Double(max(1, maximum)))
        let looks = max(1, min(12, Int(step / 60)))
        return (0..<maximum).compactMap { index in
            let start = from.addingTimeInterval(Double(index) * step)
            let values = (0..<looks).compactMap { cpu(at: start.addingTimeInterval(Double($0) * step / Double(looks))) }
            guard start < to, !values.isEmpty else { return nil }
            let average = values.reduce(0, +) / Double(values.count)
            return HistoryPoint(date: start, cpu: average, cpuPeak: min(1, (values.max() ?? 0) + 0.05), memory: 0.55 + average * 0.3)
        }
    }

    func apps(from: Date, to: Date, limit: Int) async -> [AppHistory] {
        let length = max(60, to.timeIntervalSince(from))
        guard (0...20).contains(where: { cpu(at: from.addingTimeInterval(length * Double($0) / 20)) != nil }) else { return [] }
        var apps = Self.usual.enumerated().map { index, app in
            // Shifts a little from one period to another.
            let sway = 1 + 0.3 * sin(from.timeIntervalSince(now) / 7_000 + Double(index) * 1.7)
            return AppHistory(identity: app.0, cpu: app.1 * sway, memory: UInt64(app.2 * (0.9 + sway * 0.1) * Self.gigabyte))
        }
        for incident in all where incident.start < to && (incident.end ?? now) > from {
            let overlap = min(to, incident.end ?? now).timeIntervalSince(max(from, incident.start)) / length
            for share in incident.cause.apps {
                let isMemory = incident.kind == .memory
                let cpu = isMemory ? 0 : share.during * overlap
                let memory = UInt64(isMemory ? share.during : 0)
                if let index = apps.firstIndex(where: { $0.id == share.id }) {
                    apps[index].cpu += cpu
                    apps[index].memory = max(apps[index].memory, memory)
                } else if share.app != .kernel {
                    apps.append(AppHistory(identity: share.app, cpu: cpu, memory: max(memory, UInt64(0.6 * Self.gigabyte))))
                }
            }
        }
        return Array(apps.sorted { $0.cpu > $1.cpu }.prefix(limit))
    }

    func incidents(since: Date) async -> [Incident] { recorded(since: since) }

    func recorded(since: Date) -> [Incident] { all.filter { ($0.end ?? now) >= since } }

    // MARK: - The month

    /// Processor use, or nil while the Mac is asleep.
    private func cpu(at date: Date) -> Double? {
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: date)
        let hour = date.timeIntervalSince(midnight) / 3600
        let day = calendar.dateComponents([.day], from: midnight, to: calendar.startOfDay(for: now)).day ?? 0
        let incident = all.first { $0.start <= date && date < ($0.end ?? now) }
        let isNearIncident = all.contains { abs($0.start.timeIntervalSince(date)) < 2400 }
        let wakes = 8.2 + 0.9 * Self.noise(day * 3), sleeps = 22.6 + 1.2 * Self.noise(day * 5)
        guard incident != nil || isNearIncident || now.timeIntervalSince(date) < 4 * 3600 || (wakes...sleeps).contains(hour) else { return nil }

        let isWeekend = calendar.isDateInWeekend(date)
        // Busiest mid-morning and mid-afternoon.
        let work = max(0, exp(-pow((hour - 10.8) / 1.6, 2)) + exp(-pow((hour - 15.4) / 2, 2)))
        let minute = Int(date.timeIntervalSince(midnight) / 60)
        let drift = Self.noise(day * 97 + minute / 17), jitter = Self.noise(day * 1441 + minute)
        var cpu = 0.07 + work * (isWeekend ? 0.07 : 0.17) + 0.13 * drift * drift + 0.05 * jitter
        switch incident?.kind {
        case .processor: cpu = 0.9 + 0.06 * jitter
        case .heat: cpu = 0.62 + 0.1 * jitter
        case .background: cpu += 0.13
        case .memory: cpu += 0.2
        case nil: break
        }
        return min(1, cpu)
    }

    /// 0 to 1, always the same for the same number.
    private static func noise(_ seed: Int) -> Double {
        let value = sin(Double(seed) * 12.9898) * 43_758.5453
        return value - value.rounded(.down)
    }

    private static let gigabyte = 1_073_741_824.0

    private static func bundle(_ name: String, _ folder: String = "/System/Applications") -> AppIdentity {
        AppIdentity(id: name, name: name, kind: .app, path: "\(folder)/\(name).app")
    }

    private static func system(_ process: String) -> AppIdentity {
        let entry = SystemCatalog.entry(for: process)
        return AppIdentity(id: process, name: entry?.name ?? process, kind: .system, path: "/usr/libexec/\(process)", summary: entry?.summary)
    }

    private static let safari = bundle("Safari", "/System/Cryptexes/App/System/Applications")
    private static let build = AppIdentity(id: "swift", name: "swift-build", kind: .command, path: "/usr/bin/swift-build", host: "Terminal")
    private static let ollama = AppIdentity(id: "ollama", name: "ollama", kind: .background, path: "/opt/homebrew/bin/ollama")

    /// Average processor share and gigabytes of memory on an ordinary day.
    private static let usual: [(AppIdentity, Double, Double)] = [
        (safari, 0.052, 3.4), (build, 0.036, 2.2), (system("WindowServer"), 0.027, 0.6), (bundle("Photos"), 0.013, 1.1),
        (bundle("Music"), 0.011, 0.4), (system("mds_stores"), 0.009, 0.4), (bundle("Mail"), 0.005, 0.5),
        (system("backupd"), 0.004, 0.1), (bundle("Notes"), 0.002, 0.2), (bundle("Terminal"), 0.001, 0.1),
    ]

    private static func incidents(now: Date) -> [Incident] {
        func incident(
            _ number: UInt8, _ kind: Incident.Kind, daysAgo: Int, hour: Double, minutes: Double,
            _ verdict: Cause.Verdict, _ count: Int, _ apps: [(AppIdentity, Double?, Double)]
        ) -> Incident {
            let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Calendar.current.startOfDay(for: now)) ?? now
            // Today's is placed relative to now, so that it's never in the future.
            let start = daysAgo == 0 ? now.addingTimeInterval(-hour * 3600) : day.addingTimeInterval(hour * 3600)
            let scale = kind == .memory ? gigabyte : 1
            return Incident(
                id: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, number)),
                kind: kind, start: start, end: start.addingTimeInterval(minutes * 60),
                cause: Cause(verdict: verdict, count: count, apps: apps.map { .init(app: $0.0, before: $0.1.map { $0 * scale }, during: $0.2 * scale) })
            )
        }
        return [
            incident(1, .memory, daysAgo: 0, hour: 2.3, minutes: 7, .main, 1, [
                (safari, 3.1, 7.8), (build, 1.4, 1.9), (bundle("Photos"), 0.7, 0.8), (bundle("Mail"), 0.4, 0.4),
            ]),
            incident(2, .processor, daysAgo: 1, hour: 20.6, minutes: 23, .several, 2, [
                (build, 0.03, 0.41), (bundle("Photos"), 0.01, 0.27), (safari, 0.04, 0.09), (system("mds_stores"), 0.01, 0.06),
                (system("WindowServer"), 0.03, 0.04),
            ]),
            incident(3, .background, daysAgo: 3, hour: 14.2, minutes: 48, .main, 1, [
                (ollama, 0.001, 0.12), (safari, 0.05, 0.05), (system("WindowServer"), 0.03, 0.03),
            ]),
            incident(4, .processor, daysAgo: 5, hour: 9.4, minutes: 6, .unclear, 0, [
                (safari, 0.04, 0.15), (system("mds_stores"), 0.01, 0.14), (bundle("Mail"), 0.01, 0.13),
                (system("backupd"), nil, 0.12), (bundle("Photos"), 0.02, 0.11),
            ]),
            incident(5, .heat, daysAgo: 12, hour: 16.1, minutes: 74, .main, 1, [
                (bundle("iMovie", "/Applications"), 0.11, 0.52), (system("WindowServer"), 0.03, 0.06), (safari, 0.02, 0.02),
            ]),
            incident(6, .processor, daysAgo: 21, hour: 11.5, minutes: 4, .system, 0, [
                (.kernel, 0.02, 0.58), (system("WindowServer"), 0.03, 0.12), (safari, 0.05, 0.08),
            ]),
        ]
    }
}
