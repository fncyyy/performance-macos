import Foundation

/// Everything one app is using right now.
public struct AppUsage: Identifiable, Sendable {
    public struct Member: Identifiable, Sendable {
        public var id: ProcessKey
        public var name: String
        public var path: String
        public var cores: Double
        public var memory: UInt64

        public init(id: ProcessKey, name: String, path: String, cores: Double, memory: UInt64) {
            self.id = id
            self.name = name
            self.path = path
            self.cores = cores
            self.memory = memory
        }
    }

    public var identity: AppIdentity
    /// Share of the whole Mac's processor, 0 to 1.
    public var cpu: Double
    /// Average share since recording began, up to an hour.
    public var cpuPastHour: Double
    public var memory: UInt64
    /// True when memory came from `ps`, which reads lower than Activity Monitor.
    public var memoryIsEstimate: Bool
    public var members: [Member]

    public var id: String { identity.id }
    public var name: String { identity.name }
    /// True when the app itself isn't open and only its widgets or helpers are running.
    public var isOnlyHelpers: Bool {
        identity.kind == .app && !members.isEmpty
            && !members.contains { $0.path.hasPrefix(identity.path + "/Contents/MacOS/") }
    }
    public var started: Date? { members.map(\.id.startDate).min() }

    public init(
        identity: AppIdentity, cpu: Double, cpuPastHour: Double = 0, memory: UInt64 = 0,
        memoryIsEstimate: Bool = false, members: [Member] = []
    ) {
        self.identity = identity
        self.cpu = cpu
        self.cpuPastHour = cpuPastHour
        self.memory = memory
        self.memoryIsEstimate = memoryIsEstimate
        self.members = members
    }
}

public struct Activity: Sendable {
    public var system: SystemReading
    public var apps: [AppUsage]
    /// How much time `cpuPastHour` covers, in seconds. At most an hour.
    public var recordedSeconds: Double

    public init(system: SystemReading, apps: [AppUsage], recordedSeconds: Double = 0) {
        self.system = system
        self.apps = apps
        self.recordedSeconds = recordedSeconds
    }

    public func busiest(_ count: Int) -> [AppUsage] {
        Array(apps.sorted { ($0.cpu, $0.memory) > ($1.cpu, $1.memory) }.prefix(count))
    }

    public func largest(_ count: Int) -> [AppUsage] {
        Array(apps.sorted { $0.memory > $1.memory }.prefix(count))
    }
}

/// Combines successive readings into per-app activity.
public struct ActivityTracker: Sendable {
    private struct Named {
        var name: String
        var path: String
        var parent: Int32
        var identity: AppIdentity
        var executable: String
    }

    private var meter = UsageMeter()
    private var hour = HourlyUsage()
    private var identities: [ProcessKey: Named] = [:]

    public init() {}

    public mutating func update(system: SystemReading, processes: [ProcessReading], uptime: UInt64) -> Activity {
        let usage = meter.update(processes)
        let grouper = Grouper(processes)

        var known: [ProcessKey: Named] = [:]
        known.reserveCapacity(processes.count)
        var apps: [String: AppUsage] = [:]
        var added: [String: UInt64] = [:]
        for process in processes {
            // A process can turn into a different program or lose its parent, so check before reusing.
            let named: Named
            if let old = identities[process.key], old.name == process.name, old.path == process.path, old.parent == process.parent {
                named = old
            } else {
                named = Named(
                    name: process.name, path: process.path, parent: process.parent,
                    identity: grouper.identity(of: process), executable: Grouper.executableName(process)
                )
            }
            known[process.key] = named

            let used = usage[process.key] ?? ProcessUsage(cores: 0, added: 0)
            let id = named.identity.id
            var app = apps[id] ?? AppUsage(identity: named.identity, cpu: 0)
            app.cpu += used.cores / Double(system.cores)
            app.memory += process.memory
            app.memoryIsEstimate = app.memoryIsEstimate || (process.memory > 0 && !process.memoryIsExact)
            app.members.append(.init(
                id: process.key, name: named.executable, path: process.path,
                cores: used.cores, memory: process.memory
            ))
            apps[id] = app
            added[id, default: 0] += used.added
        }
        identities = known

        hour.add(added, at: uptime)
        let averages = hour.averageCores(at: uptime)
        for id in apps.keys {
            apps[id]?.cpuPastHour = (averages[id] ?? 0) / Double(system.cores)
            apps[id]?.members.sort { ($0.cores, $0.memory) > ($1.cores, $1.memory) }
        }

        let accounted = apps.values.reduce(0) { $0 + $1.cpu }
        apps[AppIdentity.kernel.id] = AppUsage(identity: .kernel, cpu: max(0, system.cpu - accounted))

        return Activity(system: system, apps: Array(apps.values), recordedSeconds: hour.seconds(at: uptime))
    }
}

/// CPU time per app over the last hour, kept in one-minute buckets.
public struct HourlyUsage: Sendable {
    private static let minute: UInt64 = 60_000_000_000

    private var buckets: [UInt64: [String: UInt64]] = [:]
    private var began: UInt64?

    public init() {}

    public mutating func add(_ usage: [String: UInt64], at uptime: UInt64) {
        if began == nil {
            began = uptime
            return // The first pass has nothing to compare with.
        }
        let index = uptime / Self.minute
        for (id, time) in usage where time > 0 {
            buckets[index, default: [:]][id, default: 0] += time
        }
        buckets = buckets.filter { $0.key + 60 > index }
    }

    public func seconds(at uptime: UInt64) -> Double {
        guard let began, uptime > began else { return 0 }
        // The oldest bucket is dropped whole, so the window is 59 full minutes plus this one.
        let window = 59 * Self.minute + uptime % Self.minute
        return Double(min(uptime - began, window)) / 1e9
    }

    public func averageCores(at uptime: UInt64) -> [String: Double] {
        let seconds = seconds(at: uptime)
        guard seconds > 0 else { return [:] }
        var totals: [String: UInt64] = [:]
        for bucket in buckets.values { totals.merge(bucket, uniquingKeysWith: +) }
        return totals.mapValues { Double($0) / 1e9 / seconds }
    }
}

extension AppUsage {
    public enum SortKey: Sendable { case name, cpu, cpuPastHour, memory }

    /// Sorts by what the user can see. Processor use is compared to a tenth of a percent, so
    /// rows that look the same hold still, in alphabetical order, instead of trading places.
    public static func order(_ key: SortKey, ascending: Bool) -> (AppUsage, AppUsage) -> Bool {
        func alphabetical(_ a: AppUsage, _ b: AppUsage) -> Bool {
            let result = a.name.caseInsensitiveCompare(b.name)
            return result == .orderedSame ? a.id < b.id : result == .orderedAscending
        }
        func number(_ app: AppUsage) -> Double {
            switch key {
            case .name: 0
            case .cpu: (app.cpu * 1000).rounded()
            case .cpuPastHour: (app.cpuPastHour * 1000).rounded()
            case .memory: Double(app.memory >> 20)
            }
        }
        return { a, b in
            if key == .name { return ascending ? alphabetical(a, b) : alphabetical(b, a) }
            let (x, y) = (number(a), number(b))
            if x != y { return ascending ? x < y : x > y }
            return alphabetical(a, b)
        }
    }
}
