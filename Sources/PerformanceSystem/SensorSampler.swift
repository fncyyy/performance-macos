import PerformanceCore

/// Reads power, temperatures, fans and the battery.
struct SensorSampler {
    init() {}

    mutating func sample() -> SensorReading { SensorReading() }
}
