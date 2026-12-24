import Foundation

/// A process, told apart from a later one that reuses its pid.
public struct ProcessKey: Hashable, Sendable {
    public var pid: Int32
    /// Start time in microseconds since 1970.
    public var started: UInt64

    public init(pid: Int32, started: UInt64) {
        self.pid = pid
        self.started = started
    }

    public var startDate: Date { Date(timeIntervalSince1970: Double(started) / 1_000_000) }
}

/// One process as the system reported it, with running totals rather than rates.
public struct ProcessReading: Sendable {
    /// Which tool measured the process. The two run on different schedules.
    public enum Source: Hashable, Sendable {
        /// Read directly. Only possible for the user's own processes.
        case direct
        /// Read through `ps`. Memory is less exact and child time is unknown.
        case ps
    }

    public var key: ProcessKey
    public var parent: Int32
    public var responsible: Int32
    public var userID: UInt32
    public var name: String
    public var path: String
    public var source: Source
    /// When the totals were measured, in nanoseconds of uptime. Zero if never measured.
    public var measuredAt: UInt64
    /// CPU time used so far, in nanoseconds.
    public var cpuTime: UInt64
    /// CPU time of children that have already exited, in nanoseconds.
    public var childCPUTime: UInt64
    public var memory: UInt64
    /// False when memory came from `ps`, which leaves out compressed and graphics memory.
    public var memoryIsExact: Bool
    /// How long the process had been running when measured, in nanoseconds, if known.
    public var age: UInt64?

    public init(
        key: ProcessKey, parent: Int32 = 1, responsible: Int32? = nil, userID: UInt32 = 501,
        name: String, path: String = "", source: Source = .direct,
        measuredAt: UInt64 = 0, cpuTime: UInt64 = 0, childCPUTime: UInt64 = 0, memory: UInt64 = 0,
        memoryIsExact: Bool = true, age: UInt64? = nil
    ) {
        self.key = key
        self.parent = parent
        self.responsible = responsible ?? key.pid
        self.userID = userID
        self.name = name
        self.path = path
        self.source = source
        self.measuredAt = measuredAt
        self.cpuTime = cpuTime
        self.childCPUTime = childCPUTime
        self.memory = memory
        self.memoryIsExact = memoryIsExact
        self.age = age
    }
}

public enum MemoryPressure: Int, Sendable, Comparable {
    case normal = 1, warning = 2, critical = 4

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public enum ThermalLevel: Int, Sendable, Comparable {
    case normal, fair, serious, critical

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// The whole Mac at one moment.
public struct SystemReading: Sendable {
    public var date: Date
    public var cores: Int
    /// Share of all cores in use, 0 to 1.
    public var cpu: Double
    public var memoryUsed: UInt64
    public var memoryTotal: UInt64
    public var swapUsed: UInt64
    public var pressure: MemoryPressure
    /// Share of the GPU in use, 0 to 1, or nil if the Mac doesn't report it.
    public var gpu: Double?
    /// Bytes per second.
    public var diskRead: Double
    public var diskWrite: Double
    public var networkIn: Double
    public var networkOut: Double
    public var thermal: ThermalLevel
    /// Each core, efficiency cores first.
    public var coreUse: [CoreUse]
    public var memory: MemoryBreakdown
    /// Only filled in for live readings.
    public var sensors: SensorReading

    public init(
        date: Date = Date(), cores: Int = 10, cpu: Double = 0,
        memoryUsed: UInt64 = 0, memoryTotal: UInt64 = 0, swapUsed: UInt64 = 0,
        pressure: MemoryPressure = .normal, gpu: Double? = nil,
        diskRead: Double = 0, diskWrite: Double = 0, networkIn: Double = 0, networkOut: Double = 0,
        thermal: ThermalLevel = .normal, coreUse: [CoreUse] = [], memory: MemoryBreakdown = .init(), sensors: SensorReading = .init()
    ) {
        self.date = date
        self.cores = cores
        self.cpu = cpu
        self.memoryUsed = memoryUsed
        self.memoryTotal = memoryTotal
        self.swapUsed = swapUsed
        self.pressure = pressure
        self.gpu = gpu
        self.diskRead = diskRead
        self.diskWrite = diskWrite
        self.networkIn = networkIn
        self.networkOut = networkOut
        self.thermal = thermal
        self.coreUse = coreUse
        self.memory = memory
        self.sensors = sensors
    }
}
