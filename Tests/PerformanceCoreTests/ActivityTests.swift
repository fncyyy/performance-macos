import Testing
@testable import PerformanceCore

private let second: UInt64 = 1_000_000_000

@Suite struct ActivityTests {
    private func process(_ pid: Int32, _ path: String, at: UInt64, cpu: Double, memory: UInt64 = 100) -> ProcessReading {
        ProcessReading(
            key: ProcessKey(pid: pid, started: 1), name: "x", path: path,
            measuredAt: at * second, cpuTime: UInt64(cpu * 1e9), memory: memory
        )
    }

    @Test func addsUpHelpersAndLeavesTheRestToTheKernel() throws {
        var tracker = ActivityTracker()
        let main = "/Applications/A.app/Contents/MacOS/A", helper = "/Applications/A.app/Contents/Helper"
        let system = SystemReading(cores: 10, cpu: 0.5)
        _ = tracker.update(system: system, processes: [process(2, main, at: 10, cpu: 0), process(3, helper, at: 10, cpu: 0)], uptime: 10 * second)
        let activity = tracker.update(
            system: system, processes: [process(2, main, at: 12, cpu: 2), process(3, helper, at: 12, cpu: 4)], uptime: 12 * second
        )
        let app = try #require(activity.apps.first { $0.name == "A" })
        #expect(abs(app.cpu - 0.3) < 0.0001)
        #expect(app.memory == 200)
        #expect(app.members.count == 2)
        let kernel = try #require(activity.apps.first { $0.identity == .kernel })
        #expect(abs(kernel.cpu - 0.2) < 0.0001)
        #expect(activity.busiest(1).first?.name == "A")
    }

    @Test func noticesWhenOnlyAWidgetIsRunning() {
        func app(_ path: String) -> AppUsage {
            AppUsage(
                identity: AppIdentity(id: "w", name: "Weather", kind: .app, path: "/Weather.app"), cpu: 0,
                members: [.init(id: ProcessKey(pid: 1, started: 1), name: "x", path: path, cores: 0, memory: 0)]
            )
        }
        #expect(app("/Weather.app/Contents/PlugIns/W.appex/Contents/MacOS/W").isOnlyHelpers)
        #expect(!app("/Weather.app/Contents/MacOS/Weather").isOnlyHelpers)
    }

    @Test func hourlyAverageCoversOnlyRecordedTime() {
        var hour = HourlyUsage()
        hour.add([:], at: 0)
        hour.add(["a": 30 * second], at: 60 * second)
        #expect(hour.averageCores(at: 60 * second)["a"] == 0.5)
        #expect(hour.averageCores(at: 120 * second)["a"] == 0.25)
    }

    @Test func hourlyAverageForgetsOldUse() {
        var hour = HourlyUsage()
        hour.add([:], at: 0)
        hour.add(["a": 60 * second], at: 60 * second)
        hour.add(["b": second], at: 2 * 3600 * second)
        #expect(hour.averageCores(at: 2 * 3600 * second)["a"] == nil)
        #expect(hour.seconds(at: 2 * 3600 * second) <= 3600)
    }

    @Test func steadyUseAveragesToItself() throws {
        var hour = HourlyUsage()
        for tick in 0...4000 { hour.add(["a": 2 * second], at: UInt64(tick) * 2 * second) }
        let average = try #require(hour.averageCores(at: 8000 * second)["a"])
        #expect(abs(average - 1) < 0.01)
    }
}

@Suite struct SortingTests {
    private func sorted(_ apps: [(String, Double)], _ key: AppUsage.SortKey, ascending: Bool = false) -> [String] {
        apps.map { AppUsage(identity: AppIdentity(id: $0.0, name: $0.0, kind: .app), cpu: $0.1) }
            .sorted(by: AppUsage.order(key, ascending: ascending)).map(\.name)
    }

    @Test func busiestFirst() { #expect(sorted([("a", 0.1), ("b", 0.3), ("c", 0.2)], .cpu) == ["b", "c", "a"]) }
    @Test func invisibleDifferencesDoNotMoveRows() {
        #expect(sorted([("b", 0.00012), ("a", 0.0001), ("C", 0)], .cpu) == ["a", "b", "C"])
    }
    @Test func namesIgnoreCase() {
        #expect(sorted([("b", 0), ("A", 0), ("C", 0)], .name, ascending: true) == ["A", "b", "C"])
        #expect(sorted([("b", 0), ("A", 0), ("C", 0)], .name) == ["C", "b", "A"])
    }
}

@Suite struct HeadlineTests {
    private func headline(cpu: Double = 0.1, pressure: MemoryPressure = .normal, thermal: ThermalLevel = .normal, apps: [(String, Double, UInt64)] = []) -> Headline {
        Headline(Activity(
            system: SystemReading(cores: 10, cpu: cpu, pressure: pressure, thermal: thermal),
            apps: apps.map { AppUsage(identity: AppIdentity(id: $0.0, name: $0.0, kind: .app), cpu: $0.1, memory: $0.2) }
        ))
    }

    @Test func quiet() { #expect(headline(apps: [("A", 0.02, 1)]).title == "All quiet") }
    @Test func oneBusyApp() { #expect(headline(cpu: 0.8, apps: [("A", 0.6, 1), ("B", 0.1, 1)]).title == "A is keeping your Mac busy") }
    @Test func manyBusyApps() { #expect(headline(cpu: 0.8, apps: [("A", 0.2, 1), ("B", 0.2, 1)]).title == "Several apps are busy at once") }
    @Test func fullCore() {
        #expect(headline(cpu: 0.15, apps: [("A", 0.1, 1)]).title == "A is working")
        #expect(headline(cpu: 0.15, apps: [("A", 0.1, 1)]).detail.contains("room to spare"))
        #expect(!headline(cpu: 0.6, apps: [("A", 0.4, 1)]).detail.contains("room to spare"))
    }
    @Test func memoryNamesTheLargestApp() {
        let result = headline(cpu: 0.9, pressure: .warning, apps: [("A", 0.8, 1), ("B", 0, 9)])
        #expect(result.detail == "B is using the most")
        #expect(result.tone == .strained)
    }
    @Test func heatComesFirst() { #expect(headline(pressure: .critical, thermal: .serious).title.contains("hot")) }

    @Test(arguments: [(0.0, "0%"), (0.0004, "<0.1%"), (0.034, "3.4%"), (0.0996, "10%"), (1.0, "100%")])
    func percent(share: Double, text: String) { #expect(Headline.percent(share) == text) }
}

@Suite struct PSOutputTests {
    @Test func readsRows() {
        #expect(PSOutput.parse("  102 157:14.91  82768\n    1   0:00.02     10\n") == [
            .init(pid: 102, cpuTime: 9_434_910_000_000, memory: 82768 * 1024), .init(pid: 1, cpuTime: 20_000_000, memory: 10240),
        ])
    }
    @Test func acceptsLongerFormats() {
        #expect(PSOutput.nanoseconds("1-02:03:04") == 93_784 * second)
        #expect(PSOutput.nanoseconds("0:01,50") == 1_500_000_000)
    }
    @Test func skipsNonsense() { #expect(PSOutput.parse("hello\n1 x 2\n1 -0:01 5\n1 2 3\n").isEmpty) }
    @Test func readsMemoryFromTop() {
        let output = "Processes: 2 total\nPhysMem: 15G used\n\nPID    MEM  \n102    529M+\n7      6272K\n8      1G-\n9      0B\n"
        #expect(TopOutput.memory(output) == [102: 529 << 20, 7: 6272 << 10, 8: 1 << 30, 9: 0])
        #expect(TopOutput.memory("").isEmpty)
    }
}
