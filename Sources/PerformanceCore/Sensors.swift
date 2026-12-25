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

/// Bridges short gaps: the sensors of a sleeping GPU report nothing useful until it's needed again.
public struct RecentTemperatures: Sendable {
    /// Long enough for a nap, short enough that the last reading is still about right.
    static let nanoseconds: UInt64 = 60_000_000_000
    private var last: [String: (celsius: Double, at: UInt64)] = [:]

    public init() {}

    /// The new reading if it makes sense, otherwise the last one that did if it's recent.
    public mutating func value(_ sensor: String, _ celsius: Double?, at now: UInt64) -> Double? {
        if let celsius, SensorCatalog.isPlausible(celsius: celsius) {
            last[sensor] = (celsius, now)
            return celsius
        }
        guard let old = last[sensor], now - old.at <= Self.nanoseconds else { return nil }
        return old.celsius
    }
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

/// Picks the temperature sensors worth reading out of the hundreds a Mac has.
///
/// Apple doesn't document them. Their names are four characters, and what they mean differs between chips.
public enum SensorCatalog {
    /// Which sensors to read, and the part each belongs to.
    ///
    /// - Parameters:
    ///   - names: every sensor this Mac has.
    ///   - chip: the chip's name, such as "Apple M4 Pro".
    public static func choose(from names: [String], chip: String) -> [(name: String, part: SensorReading.Temperature.Part)] {
        let known = generation(of: chip).flatMap { cores[$0] }
        func pick(_ list: [String]?, otherwise prefixes: [String]) -> [String] {
            let found = names.filter { list?.contains($0) ?? false }
            return found.isEmpty ? names.filter { name in prefixes.contains { name.hasPrefix($0) } } : found
        }
        // On a chip that isn't in the table, all of a part's sensors together still give a fair average.
        let parts: [(SensorReading.Temperature.Part, [String])] = [
            (.cpu, pick(known?.cpu, otherwise: ["Tp", "Te"])),
            (.gpu, pick(known?.gpu, otherwise: ["Tg"])),
            (.memory, names.filter { $0.hasPrefix("Tm") }),
            (.storage, pick(["TH0x"], otherwise: ["TH0"])),
            (.battery, names.filter { $0.hasPrefix("TB") && $0.hasSuffix("T") }),
            (.wifi, names.filter { $0 == "TW0P" }),
        ]
        return parts.flatMap { part, names in names.map { ($0, part) } }
    }

    /// A sleeping part of the chip reports about 0, and a broken sensor can report anything.
    public static func isPlausible(celsius: Double) -> Bool { celsius > 10 && celsius < 130 }

    /// "M4" for "Apple M4 Pro".
    static func generation(of chip: String) -> String? {
        let words = chip.components(separatedBy: " ")
        return words.first { $0.hasPrefix("M") && Int($0.dropFirst()) != nil }
    }

    /// One sensor per core or so, the same ones other monitors average.
    ///
    /// On M4 each core has three in a row, such as Tp00, Tp01 and Tp02: a cool edge, a middle value and the hottest
    /// spot, which can be 20 degrees apart. These are the middle ones.
    /// Only M4 was checked on a real Mac. The others follow what other open source monitors use.
    /// Names a Mac doesn't have are skipped, so each list covers the Pro, Max and Ultra versions too.
    private static let cores: [String: (cpu: [String], gpu: [String])] = [
        "M1": (
            cpu: ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0T", "Tp0X", "Tp0b"],
            gpu: ["Tg05", "Tg0D", "Tg0L", "Tg0T"]
        ),
        "M2": (
            cpu: ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j", "Tp1h", "Tp1l", "Tp1p", "Tp1t"],
            gpu: ["Tg0f", "Tg0j"]
        ),
        "M3": (
            cpu: [
                "Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A", "Tf0B", "Tf0D", "Tf0E",
                "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E",
            ],
            gpu: ["Tf14", "Tf18", "Tf19", "Tf1A", "Tf24", "Tf28", "Tf29", "Tf2A"]
        ),
        "M4": (
            cpu: ["Te05", "Te09", "Te0H", "Te0S", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e"],
            gpu: ["Tg0G", "Tg0H", "Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0k", "Tg1U", "Tg1k"]
        ),
        "M5": (
            cpu: [
                "Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K", "Tp0O", "Tp0R", "Tp0U", "Tp0X", "Tp0a", "Tp0d",
                "Tp0g", "Tp0j", "Tp0m", "Tp0p", "Tp0u", "Tp0y",
            ],
            gpu: ["Tg0U", "Tg0X", "Tg0d", "Tg0g", "Tg0j", "Tg1Y", "Tg1c", "Tg1g"]
        ),
    ]
}
