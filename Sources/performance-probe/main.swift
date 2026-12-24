// Prints what Performance sees, for checking it against Activity Monitor or `top`.
//
//   swift run -c release performance-probe [seconds] [--all | --processes]
//   swift run -c release performance-probe --benchmark

import Foundation
import PerformanceCore
import PerformanceSystem

let arguments = CommandLine.arguments.dropFirst()
let seconds = arguments.compactMap(Double.init).first ?? 11
let monitor = ActivityMonitor()
_ = await monitor.sample()

if arguments.contains("--benchmark") {
    let passes = 200
    let before = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
    for _ in 0..<passes { _ = await monitor.sample() }
    let used = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - before
    print(String(format: "%.2f ms of CPU time per pass", Double(used) / Double(passes) / 1e6))
    exit(0)
}

try await Task.sleep(for: .seconds(max(1, seconds)))
let activity = await monitor.sample()

let system = activity.system
print("Processor \(Headline.percent(system.cpu))  memory \(system.memoryUsed >> 20) of \(system.memoryTotal >> 20) MB  pressure \(system.pressure)  heat \(system.thermal)")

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
