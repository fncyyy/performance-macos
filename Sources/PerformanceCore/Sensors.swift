import Foundation

/// What the hardware reports about itself. Everything is optional, because it differs between Macs.
public struct SensorReading: Sendable, Equatable {
    /// One temperature sensor, in degrees Celsius.
    public struct Temperature: Sendable, Equatable, Identifiable {
        public enum Part: String, Sendable, CaseIterable {
            case cpu = "CPU", gpu = "GPU", memory = "Memory", storage = "SSD", battery = "Battery", wifi = "Wi-Fi", other = "Other"
        }

        /// The sensor's own name, such as "Tp01".
        public var id: String
        public var part: Part
        public var celsius: Double

        public init(id: String, part: Part, celsius: Double) {
            self.id = id
            self.part = part
            self.celsius = celsius
        }
    }

    public struct Fan: Sendable, Equatable, Identifiable {
        public var id: Int
        public var rpm: Double
        public var maximum: Double?

        public init(id: Int, rpm: Double, maximum: Double? = nil) {
            self.id = id
            self.rpm = rpm
            self.maximum = maximum
        }
    }

    public struct Battery: Sendable, Equatable {
        /// 0 to 1.
        public var level: Double
        public var isPluggedIn: Bool
        public var isCharging: Bool
        /// Until empty, or until full while charging. Nil while macOS is still working it out.
        public var minutesLeft: Int?
        public var cycles: Int?
        /// How much of its original capacity is left, 0 to 1.
        public var health: Double?

        public init(level: Double, isPluggedIn: Bool, isCharging: Bool, minutesLeft: Int? = nil, cycles: Int? = nil, health: Double? = nil) {
            self.level = level
            self.isPluggedIn = isPluggedIn
            self.isCharging = isCharging
            self.minutesLeft = minutesLeft
            self.cycles = cycles
            self.health = health
        }
    }

    /// What the whole Mac is using, in watts, including the display.
    public var systemPower: Double?
    /// What comes in from the power adapter, in watts. Includes charging the battery.
    public var adapterPower: Double?
    public var temperatures: [Temperature]
    /// Empty on Macs without fans.
    public var fans: [Fan]
    /// Nil on Macs without one.
    public var battery: Battery?

    public init(
        systemPower: Double? = nil, adapterPower: Double? = nil, temperatures: [Temperature] = [], fans: [Fan] = [], battery: Battery? = nil
    ) {
        self.systemPower = systemPower
        self.adapterPower = adapterPower
        self.temperatures = temperatures
        self.fans = fans
        self.battery = battery
    }

    /// The average of a part's sensors, as other monitors show it.
    public func temperature(_ part: Temperature.Part) -> Double? {
        let values = temperatures.filter { $0.part == part }.map(\.celsius)
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// The hottest spot in a part.
    public func hottest(_ part: Temperature.Part) -> Double? { temperatures.filter { $0.part == part }.map(\.celsius).max() }
}

/// One processor core.
public struct CoreUse: Sendable, Equatable {
    /// Performance cores are fast, efficiency cores save power.
    public var isPerformance: Bool
    /// 0 to 1.
    public var use: Double

    public init(isPerformance: Bool, use: Double) {
        self.isPerformance = isPerformance
        self.use = use
    }
}

/// Where the memory went, in bytes, named as in Activity Monitor.
public struct MemoryBreakdown: Sendable, Equatable {
    public var app: UInt64
    public var wired: UInt64
    public var compressed: UInt64
    /// Files kept for speed. Given up as soon as an app needs the room.
    public var cached: UInt64

    public init(app: UInt64 = 0, wired: UInt64 = 0, compressed: UInt64 = 0, cached: UInt64 = 0) {
        self.app = app
        self.wired = wired
        self.compressed = compressed
        self.cached = cached
    }
}
