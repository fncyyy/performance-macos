import Darwin
import PerformanceCore

/// Reads power, temperatures, fans and the battery. What a Mac doesn't have stays empty.
struct SensorSampler {
    /// Which sensors this Mac has. Finding out takes over 10 ms, so it happens once, even if nothing turns up.
    private struct Hardware {
        var smc: SMC?
        var systemPower: SMC.Key?
        var adapterPower: SMC.Key?
        var temperatures: [(name: String, part: SensorReading.Temperature.Part, key: SMC.Key)] = []
        var fans: [(id: Int, speed: SMC.Key, maximum: Double?)] = []
        var battery = BatterySampler()

        init() {
            guard let smc = SMC() else { return }
            self.smc = smc
            systemPower = smc.key("PSTR")
            adapterPower = smc.key("PDTR")
            for sensor in SensorCatalog.choose(from: smc.names(), chip: Self.chip()) {
                if let key = smc.key(sensor.name) { temperatures.append((sensor.name, sensor.part, key)) }
            }
            let fanCount = smc.key("FNum").flatMap(smc.read) ?? 0
            for id in 0..<min(10, Int(fanCount)) { // One digit in the name.
                guard let speed = smc.key("F\(id)Ac") else { continue }
                let maximum = smc.key("F\(id)Mx").flatMap(smc.read)
                fans.append((id, speed, maximum.flatMap { $0 > 0 ? $0 : nil }))
            }
        }

        private static func chip() -> String {
            var name = [CChar](repeating: 0, count: 128)
            var size = name.count - 1
            guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 else { return "" }
            return String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        }
    }

    /// The battery and the temperatures outside the processor barely change within seconds, so they're read less often.
    /// The rest joins them while nobody is looking, because the many sensors cost more than everything else.
    private struct Slow {
        var at: UInt64
        var isPluggedIn: Bool
        var battery: SensorReading.Battery?
        var temperatures: [SensorReading.Temperature]
        /// Includes the CPU and GPU.
        var hasAll: Bool
    }

    private lazy var hardware = Hardware()
    private var slow: Slow?
    private var recent = RecentTemperatures()
    private var capacityReadAt: UInt64?

    init() {}

    /// - Parameter isWatched: whether CPU and GPU temperatures are on screen. Otherwise they can be ten seconds old.
    mutating func sample(isWatched: Bool = true) -> SensorReading {
        let slow = sampleSlow(all: !isWatched)
        var reading = SensorReading(battery: slow.battery)
        guard let smc = hardware.smc else { return reading }
        reading.systemPower = hardware.systemPower.flatMap(smc.read).flatMap(Self.watts)
        reading.adapterPower = hardware.adapterPower.flatMap(smc.read).flatMap(Self.watts)
        reading.temperatures = slow.hasAll ? slow.temperatures : temperatures { $0 == .cpu || $0 == .gpu } + slow.temperatures
        for fan in hardware.fans {
            guard let rpm = smc.read(fan.speed), rpm >= 0 else { continue }
            reading.fans.append(.init(id: fan.id, rpm: rpm, maximum: fan.maximum))
        }
        return reading
    }

    private mutating func sampleSlow(all: Bool) -> Slow {
        let now = uptimeNanoseconds()
        let isPluggedIn = hardware.battery?.isPluggedIn ?? true
        // Plugging in or out should show right away.
        if let slow, now - slow.at < 10_000_000_000, slow.isPluggedIn == isPluggedIn, slow.hasAll == all { return slow }
        let new = Slow(
            at: now, isPluggedIn: isPluggedIn, battery: hardware.battery?.sample(),
            temperatures: temperatures { all || ($0 != .cpu && $0 != .gpu) }, hasAll: all
        )
        slow = new
        return new
    }

    private mutating func temperatures(of isWanted: (SensorReading.Temperature.Part) -> Bool) -> [SensorReading.Temperature] {
        guard let smc = hardware.smc else { return [] }
        let now = uptimeNanoseconds()
        var found: [SensorReading.Temperature] = []
        for sensor in hardware.temperatures where isWanted(sensor.part) {
            guard let celsius = recent.value(sensor.name, smc.read(sensor.key), at: now) else { continue }
            found.append(.init(id: sensor.name, part: sensor.part, celsius: celsius))
        }
        return found
    }

    /// No Mac uses more than a few hundred watts.
    static func watts(_ value: Double) -> Double? { value >= 0 && value < 2000 ? value : nil }

    // MARK: - Battery health

    /// True once a day on Macs with a battery. The answer goes to `setMaximumCapacity`.
    mutating func maximumCapacityIsDue() -> Bool {
        guard hardware.battery != nil else { return false }
        let now = uptimeNanoseconds()
        if let capacityReadAt, now - capacityReadAt < 86_400_000_000_000 { return false }
        capacityReadAt = now
        return true
    }

    mutating func setMaximumCapacity(_ capacity: Double?) {
        guard let battery = hardware.battery else { return }
        battery.maximumCapacity = capacity ?? battery.maximumCapacity ?? battery.estimatedCapacity()
        slow = nil // Shows it in the next reading.
    }
}
