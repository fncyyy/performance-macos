// Prints what Performance sees, for checking it against Activity Monitor or `top`.
//
//   swift run -c release performance-probe [seconds] [--all | --processes]
//   swift run -c release performance-probe [seconds] --sensors
//   swift run -c release performance-probe --benchmark

import Foundation
import PerformanceCore
import PerformanceSystem

let arguments = CommandLine.arguments.dropFirst()
let seconds = arguments.compactMap(Double.init).first ?? 11
let monitor = ActivityMonitor()

if arguments.contains("--sensors") {
    _ = await monitor.live() // Core use covers the time between two readings.
    try await Task.sleep(for: .seconds(arguments.compactMap(Double.init).first ?? 1))
    printSensors(await monitor.live())
    exit(0)
}

_ = await monitor.sample()

if arguments.contains("--benchmark") {
    let passes = 200
    var start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    func report(_ what: String, passes: Int) {
        let now = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
        print(String(format: "%.2f ms of CPU time per %@", Double(now - start) / Double(passes) / 1e6, what))
        start = now
    }
    for _ in 0..<passes { _ = await monitor.sample() }
    report("pass", passes: passes)
    _ = await monitor.live()
    report("first live reading, which looks for sensors", passes: 1)
    try await Task.sleep(for: .seconds(1)) // Lets the one-time battery health check finish.
    start = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    for _ in 0..<passes { _ = await monitor.live() }
    report("live reading", passes: passes)
    exit(0)
}

try await Task.sleep(for: .seconds(max(1, seconds)))
let activity = await monitor.sample()

let system = activity.system
print("CPU \(Headline.percent(system.cpu))  memory \(system.memoryUsed >> 20) of \(system.memoryTotal >> 20) MB  pressure \(system.pressure)  heat \(system.thermal)")

if arguments.contains("--processes") {
    // Same units as `top`: 100 is one full core.
    for app in activity.apps {
        for member in app.members {
            print("\(member.id.pid)\t\(String(format: "%.1f", member.cores * 100))\t\(member.memory >> 20)\t\(member.name)\t\(app.name)")
        }
    }
} else {
    for app in activity.busiest(arguments.contains("--all") ? .max : 20) {
        let place = app.identity.host.map { " (in \($0))" } ?? ""
        print("\(Headline.percent(app.cpu).padding(toLength: 7, withPad: " ", startingAt: 0)) \(app.memory >> 20) MB\t\(app.name)\(place)\t[\(app.identity.kind), \(app.members.count)]")
    }
}

func printSensors(_ reading: SystemReading) {
    func number(_ value: Double?, _ unit: String) -> String { value.map { String(format: "%.1f ", $0) + unit } ?? "unknown" }
    let sensors = reading.sensors

    print("Power     \(number(sensors.systemPower, "W")), from the adapter \(number(sensors.adapterPower, "W"))")
    for part in SensorReading.Temperature.Part.allCases {
        let all = sensors.temperatures.filter { $0.part == part }
        if all.isEmpty { continue }
        print("\(part.rawValue)  average \(number(sensors.temperature(part), "°C")), hottest \(number(sensors.hottest(part), "°C"))")
        for sensor in all { print("  \(sensor.id)  \(number(sensor.celsius, "°C"))") }
    }
    if sensors.fans.isEmpty { print("Fans      none") }
    for fan in sensors.fans { print("Fan \(fan.id)     \(number(fan.rpm, "rpm")) of \(number(fan.maximum, "rpm"))") }
    if let battery = sensors.battery {
        let state = battery.isCharging ? "charging" : battery.isPluggedIn ? "plugged in, not charging" : "in use"
        let left = battery.minutesLeft.map { "\($0) min left" } ?? "time left unknown"
        let health = battery.health.map(Headline.percent) ?? "unknown"
        print("Battery   \(Headline.percent(battery.level)), \(state), \(left), \(battery.cycles ?? 0) cycles, health \(health)")
    } else {
        print("Battery   none")
    }
    print("CPU       \(Headline.percent(reading.cpu)), GPU \(reading.gpu.map(Headline.percent) ?? "unknown")")
    for (index, core) in reading.coreUse.enumerated() {
        print("  \(core.isPerformance ? "performance" : "efficiency ") \(index)  \(Headline.percent(core.use))")
    }
    let memory = reading.memory
    print("Memory    \(reading.memoryUsed >> 20) of \(reading.memoryTotal >> 20) MB used")
    print("  app \(memory.app >> 20), wired \(memory.wired >> 20), compressed \(memory.compressed >> 20), cached \(memory.cached >> 20) MB")
}
