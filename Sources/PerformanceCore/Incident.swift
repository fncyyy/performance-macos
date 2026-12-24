import Foundation

/// A period when something was slowing the Mac down.
public struct Incident: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// The processor was nearly fully used.
        case processor
        /// One app that wasn't in front kept a core busy for minutes.
        case background
        /// macOS was short on memory.
        case memory
        /// macOS slowed the Mac to cool it down.
        case heat
    }

    public var id: UUID
    public var kind: Kind
    public var start: Date
    /// Nil while it's still going on.
    public var end: Date?
    public var cause: Cause

    public init(id: UUID = UUID(), kind: Kind, start: Date, end: Date? = nil, cause: Cause = Cause(verdict: .unclear)) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.cause = cause
    }

    public var isOngoing: Bool { end == nil }

    public func duration(until now: Date = Date()) -> TimeInterval { max(0, (end ?? now).timeIntervalSince(start)) }
}

/// What was behind an incident, and the figures that say so.
public struct Cause: Codable, Hashable, Sendable {
    public enum Verdict: String, Codable, Sendable {
        /// One app stands out: the first in `apps`.
        case main
        /// The first `count` in `apps` stand out, but none is behind most of it alone. Usually two or three;
        /// a single one means the rest was spread over many apps.
        case several
        /// Many apps were busy and none stands out.
        case unclear
        /// Mostly work that macOS doesn't attribute to any process.
        case system
    }

    /// One app's part in an incident.
    public struct Share: Identifiable, Codable, Hashable, Sendable {
        public var app: AppIdentity
        /// Average use before the incident, or nil if there was no recording to compare with.
        /// A share of the whole processor (0 to 1), or bytes for memory incidents.
        public var before: Double?
        /// Average processor use during the incident, or the most memory used.
        public var during: Double

        public var id: String { app.id }

        public init(app: AppIdentity, before: Double?, during: Double) {
            self.app = app
            self.before = before
            self.during = during
        }
    }

    public var verdict: Verdict
    /// How many of `apps` the verdict names. 1 for `main`, 1 to 3 for `several`, otherwise 0.
    public var count: Int
    /// The evidence: up to five apps, the most responsible first.
    public var apps: [Share]

    public init(verdict: Verdict, count: Int = 0, apps: [Share] = []) {
        self.verdict = verdict
        self.count = count
        self.apps = apps
    }

    /// The apps the verdict names.
    public var named: [AppIdentity] { apps.prefix(count).map(\.app) }
}

// MARK: - Saved history

/// One minute of the whole Mac, averaged.
public struct MinuteRecord: Sendable, Equatable {
    public struct App: Sendable, Equatable {
        public var identity: AppIdentity
        /// Average share of the whole processor, 0 to 1.
        public var cpu: Double
        /// Average bytes.
        public var memory: UInt64

        public init(identity: AppIdentity, cpu: Double, memory: UInt64) {
            self.identity = identity
            self.cpu = cpu
            self.memory = memory
        }
    }

    /// Start of the minute.
    public var date: Date
    public var cpu: Double
    /// The highest single reading in the minute.
    public var cpuPeak: Double
    public var memoryUsed: UInt64
    public var memoryTotal: UInt64
    /// The worst level reached in the minute.
    public var pressure: MemoryPressure
    public var thermal: ThermalLevel
    /// The apps that used the most.
    public var apps: [App]

    public init(
        date: Date, cpu: Double, cpuPeak: Double, memoryUsed: UInt64, memoryTotal: UInt64,
        pressure: MemoryPressure = .normal, thermal: ThermalLevel = .normal, apps: [App] = []
    ) {
        self.date = date
        self.cpu = cpu
        self.cpuPeak = cpuPeak
        self.memoryUsed = memoryUsed
        self.memoryTotal = memoryTotal
        self.pressure = pressure
        self.thermal = thermal
        self.apps = apps
    }
}

/// A point on the history graph, covering one or more minutes.
public struct HistoryPoint: Identifiable, Sendable, Equatable {
    /// Start of the period.
    public var date: Date
    public var cpu: Double
    public var cpuPeak: Double
    /// Share of the Mac's memory in use, 0 to 1.
    public var memory: Double

    public var id: Date { date }

    public init(date: Date, cpu: Double, cpuPeak: Double, memory: Double) {
        self.date = date
        self.cpu = cpu
        self.cpuPeak = cpuPeak
        self.memory = memory
    }
}

/// What one app used over a period of saved history.
public struct AppHistory: Identifiable, Sendable, Equatable {
    public var identity: AppIdentity
    /// Average share of the whole processor across the full period, 0 to 1.
    public var cpu: Double
    /// The most memory used in any minute, in bytes.
    public var memory: UInt64

    public var id: String { identity.id }

    public init(identity: AppIdentity, cpu: Double, memory: UInt64) {
        self.identity = identity
        self.cpu = cpu
        self.memory = memory
    }
}

/// Where the interface reads saved history from.
public protocol HistorySource: Sendable {
    /// At most `maximum` evenly spaced points, oldest first. Periods with no recording are left out.
    func points(from: Date, to: Date, maximum: Int) async -> [HistoryPoint]
    /// The apps that used the most over the period, by processor.
    func apps(from: Date, to: Date, limit: Int) async -> [AppHistory]
    /// Newest first.
    func incidents(since: Date) async -> [Incident]
}
