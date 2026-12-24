import Testing
@testable import PerformanceCore

private let second: UInt64 = 1_000_000_000

private func reading(
    _ pid: Int32, started: UInt64 = 1, parent: Int32 = 1, at: UInt64, cpu: Double, children: Double = 0,
    source: ProcessReading.Source = .direct, age: Double? = nil
) -> ProcessReading {
    ProcessReading(
        key: ProcessKey(pid: pid, started: started), parent: parent, name: "p\(pid)", source: source,
        measuredAt: at * second, cpuTime: UInt64(cpu * 1e9), childCPUTime: UInt64(children * 1e9),
        age: age.map { UInt64($0 * 1e9) }
    )
}

@Suite struct UsageMeterTests {
    @Test func firstPassReportsNothing() {
        var meter = UsageMeter()
        let usage = meter.update([reading(1, at: 10, cpu: 500)])
        #expect(usage.values.allSatisfy { $0 == ProcessUsage(cores: 0, added: 0) })
    }

    @Test func reportsCoresInUse() {
        var meter = UsageMeter()
        _ = meter.update([reading(1, at: 10, cpu: 5)])
        let usage = meter.update([reading(1, at: 12, cpu: 8)])
        #expect(usage[ProcessKey(pid: 1, started: 1)]?.cores == 1.5)
    }

    @Test func countsNewProcessFromItsStart() {
        var meter = UsageMeter()
        _ = meter.update([reading(1, at: 10, cpu: 5)])
        let usage = meter.update([reading(1, at: 12, cpu: 5), reading(2, at: 12, cpu: 1, age: 1.5)])
        #expect(usage[ProcessKey(pid: 2, started: 1)]?.cores == 0.5)
    }

    @Test func oldProcessThatBecomesReadableIsNotABurst() {
        var meter = UsageMeter()
        _ = meter.update([reading(1, at: 10, cpu: 5)])
        let usage = meter.update([reading(1, at: 12, cpu: 5), reading(2, at: 12, cpu: 90, age: 4000)])
        #expect(usage[ProcessKey(pid: 2, started: 1)]?.cores == 0)
    }

    @Test func reusedPidStartsAgain() {
        var meter = UsageMeter()
        _ = meter.update([reading(7, started: 1, at: 10, cpu: 100)])
        let usage = meter.update([reading(7, started: 2, at: 12, cpu: 1, age: 1)])
        #expect(usage[ProcessKey(pid: 7, started: 2)]?.cores == 0.5)
    }

    @Test func parentIsCreditedForChildrenNeverSeen() {
        var meter = UsageMeter()
        _ = meter.update([reading(1, at: 10, cpu: 0)])
        let usage = meter.update([reading(1, at: 12, cpu: 0, children: 4)])
        #expect(usage[ProcessKey(pid: 1, started: 1)]?.cores == 2)
    }

    @Test func childSeenBeforeExitingIsNotCountedTwice() {
        var meter = UsageMeter()
        _ = meter.update([reading(1, at: 10, cpu: 0)])
        var total: UInt64 = 0
        // The child uses 3 s while visible and 1 more second before it exits.
        total += meter.update([reading(1, at: 12, cpu: 0), reading(2, parent: 1, at: 12, cpu: 3, age: 2)])
            .values.reduce(0) { $0 + $1.added }
        total += meter.update([reading(1, at: 14, cpu: 0, children: 4)]).values.reduce(0) { $0 + $1.added }
        #expect(total == 4 * second)
    }

    @Test func childCollectedLateIsNotCountedTwice() {
        var meter = UsageMeter()
        _ = meter.update([reading(1, at: 10, cpu: 0)])
        _ = meter.update([reading(1, at: 12, cpu: 0), reading(2, parent: 1, at: 12, cpu: 3, age: 2)])
        _ = meter.update([reading(1, at: 14, cpu: 0)])
        let usage = meter.update([reading(1, at: 16, cpu: 0, children: 3)])
        #expect(usage[ProcessKey(pid: 1, started: 1)]?.added == 0)
    }

    @Test func slowSourceKeepsItsRateBetweenRuns() {
        var meter = UsageMeter()
        let key = ProcessKey(pid: 1, started: 1)
        _ = meter.update([reading(1, at: 10, cpu: 0, source: .ps)])
        #expect(meter.update([reading(1, at: 20, cpu: 5, source: .ps)])[key] == ProcessUsage(cores: 0.5, added: 5 * second))
        #expect(meter.update([reading(1, at: 20, cpu: 5, source: .ps)])[key] == ProcessUsage(cores: 0.5, added: 0))
    }
}
