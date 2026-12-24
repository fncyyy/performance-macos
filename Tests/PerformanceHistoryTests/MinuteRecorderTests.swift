import Foundation
import PerformanceCore
import Testing
@testable import PerformanceHistory

/// The start of a wall-clock minute.
private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func activity(
    _ seconds: Double, cpu: Double = 0, memory: UInt64 = 0, pressure: MemoryPressure = .normal,
    thermal: ThermalLevel = .normal, apps: [(id: String, cpu: Double, memory: UInt64)] = []
) -> Activity {
    Activity(
        system: SystemReading(
            date: start.addingTimeInterval(seconds), cpu: cpu, memoryUsed: memory, memoryTotal: 1000,
            pressure: pressure, thermal: thermal
        ),
        apps: apps.map { AppUsage(identity: AppIdentity(id: $0.id, name: $0.id, kind: .app), cpu: $0.cpu, memory: $0.memory) }
    )
}

private func close(_ a: Double?, _ b: Double) -> Bool { abs((a ?? .infinity) - b) < 1e-9 }

@Suite struct MinuteRecorderTests {
    @Test func returnsAMinuteOnceTheNextBegins() throws {
        var recorder = MinuteRecorder()
        #expect(recorder.add(activity(0, cpu: 0.5)) == nil)
        #expect(recorder.add(activity(59.9, cpu: 0.5)) == nil)
        let finished = recorder.add(activity(60, cpu: 0.1))
        let record = try #require(finished)
        #expect(record.date == start)
        #expect(close(record.cpu, 0.5))
        #expect(record.memoryTotal == 1000)
        #expect(recorder.flush()?.date == start.addingTimeInterval(60))
        #expect(recorder.flush() == nil)
    }

    @Test func weighsReadingsByTheTimeTheyCover() {
        var recorder = MinuteRecorder()
        _ = recorder.add(activity(-1))
        // Five seconds at full use, then two at none.
        _ = recorder.add(activity(4, cpu: 1, memory: 700, apps: [("a", 0.7, 70)]))
        _ = recorder.add(activity(6, cpu: 0, apps: [("a", 0, 0)]))
        let record = recorder.flush()
        #expect(close(record?.cpu, 5.0 / 7))
        #expect(record?.cpuPeak == 1)
        #expect(record?.memoryUsed == 500)
        #expect(close(record?.apps.first?.cpu, 0.5))
        #expect(record?.apps.first?.memory == 50)
    }

    @Test func aReadingAfterSleepCountsForTenSecondsAtMost() {
        var recorder = MinuteRecorder()
        _ = recorder.add(activity(-7200))
        _ = recorder.add(activity(0, cpu: 1))
        _ = recorder.add(activity(5, cpu: 0))
        #expect(close(recorder.flush()?.cpu, 10.0 / 15))
    }

    @Test func missingAppsCountAsZero() {
        var recorder = MinuteRecorder()
        _ = recorder.add(activity(-5))
        _ = recorder.add(activity(0, apps: [("a", 0.4, 400)]))
        _ = recorder.add(activity(5, apps: [("b", 0.2, 100)]))
        let apps = recorder.flush()?.apps ?? []
        #expect(apps.map(\.identity.id) == ["a", "b"])
        #expect(apps.map(\.memory) == [200, 50])
        #expect(close(apps.first?.cpu, 0.2) && close(apps.last?.cpu, 0.1))
    }

    @Test func keepsTheWorstLevels() {
        var recorder = MinuteRecorder()
        _ = recorder.add(activity(0, pressure: .critical))
        _ = recorder.add(activity(5, pressure: .warning, thermal: .serious))
        _ = recorder.add(activity(10))
        let record = recorder.flush()
        #expect(record?.pressure == .critical)
        #expect(record?.thermal == .serious)
    }

    @Test func keepsTheBusiestAndTheLargest() {
        var recorder = MinuteRecorder()
        // Busiest first, largest last, and idle ones with neither.
        // Spelled out in steps, because older compilers give up on it as one expression.
        var apps: [(id: String, cpu: Double, memory: UInt64)] = []
        for index in 0..<30 {
            let cpu: Double = Double(30 - index) / 100
            let memory: UInt64 = UInt64(index) + 1
            apps.append((id: "app \(index)", cpu: cpu, memory: memory))
        }
        apps.append((id: "idle", cpu: 0, memory: 0))
        _ = recorder.add(activity(0, apps: apps))
        let ids = recorder.flush()?.apps.map(\.identity.id)
        let kept: [Int] = Array(0..<10) + Array(20..<30)
        let expected: [String] = kept.map { "app \($0)" }
        #expect(ids == expected)
    }

    @Test func theKernelIsKeptOnlyForItsCPUUse() {
        var recorder = MinuteRecorder()
        _ = recorder.add(activity(0, apps: [("kernel", 0.2, 900), ("a", 0.1, 5)]))
        #expect(recorder.flush()?.apps.map(\.memory) == [0, 5])
        _ = recorder.add(activity(5, apps: [("kernel", 0, 900), ("a", 0.1, 5)]))
        #expect(recorder.flush()?.apps.map(\.identity.id) == ["a"])
    }

    @Test func aClockSetBackFinishesTheMinute() {
        var recorder = MinuteRecorder()
        _ = recorder.add(activity(120, cpu: 0.5))
        #expect(recorder.add(activity(0, cpu: 0.2))?.date == start.addingTimeInterval(120))
        _ = recorder.add(activity(5, cpu: 0.2))
        let record = recorder.add(activity(3600))
        #expect(record?.date == start)
        #expect(close(record?.cpu, 0.2))
    }

    @Test func everyMinuteComesOutOnce() {
        var recorder = MinuteRecorder()
        var dates = stride(from: 0.0, to: 3600, by: 3.7).compactMap { recorder.add(activity($0))?.date }
        dates += [recorder.flush()?.date].compactMap { $0 }
        #expect(dates == (0..<60).map { start.addingTimeInterval(Double($0) * 60) })
    }
}
