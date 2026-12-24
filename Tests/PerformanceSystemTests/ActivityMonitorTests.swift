import Darwin
import Foundation
import PerformanceCore
import Testing
@testable import PerformanceSystem

@Suite(.serialized) struct ActivityMonitorTests {
    @Test func seesThisProcessAndSystemProcesses() async throws {
        let monitor = ActivityMonitor()
        _ = await monitor.sample()
        try await Task.sleep(for: .milliseconds(300))
        let activity = await monitor.sample()

        let pids = Set(activity.apps.flatMap(\.members).map(\.id.pid))
        #expect(pids.contains(getpid()))
        #expect(pids.contains(1))
        #expect(activity.system.memoryUsed > 0)
        #expect(activity.system.memoryUsed <= activity.system.memoryTotal)
        #expect((0...1).contains(activity.system.cpu))
        #expect(activity.apps.contains { $0.identity.kind == .system && $0.memory > 0 })
    }

    /// Checks the conversion from hardware ticks: a wrong one is off by about 40 times on Apple Silicon.
    @Test func cpuTimeAgreesWithTheKernel() throws {
        var sampler = ProcessSampler()
        let end = Date().addingTimeInterval(0.3)
        var x = 1.0
        while Date() < end { x = sin(x) + 1 }
        #expect(x != 0)
        let mine = try #require(sampler.sample(includingOthers: false).first { $0.key.pid == getpid() })
        let expected = Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID))
        #expect(abs(Double(mine.cpuTime) - expected) < expected * 0.1)
    }
}
