import Foundation
import Testing
@testable import PerformanceCore

private let gigabyte = 1_073_741_824.0

/// A made-up ten-core Mac that feeds the detector readings.
private struct Mac {
    struct App {
        var identity: AppIdentity
        var cores: Double
        var gigabytes: Double

        init(_ name: String, cores: Double = 0, gigabytes: Double = 0.2, kind: AppIdentity.Kind = .app, host: String? = nil, id: String? = nil) {
            identity = AppIdentity(id: id ?? name, name: name, kind: kind, host: host)
            self.cores = cores
            self.gigabytes = gigabytes
        }
    }

    static let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    var detector = IncidentDetector()
    var changes: [IncidentDetector.Change] = []
    /// Seconds since the first reading, not counting sleep.
    var uptime = 0.0
    var slept = 0.0
    var ignored: Set<String> = []
    /// Apps running all the time. Their pids follow from their names.
    var light: [App] = [App("Safari", cores: 0.2, gigabytes: 2), App("Mail", cores: 0.05, gigabytes: 0.5)]

    /// Starts out with 15 minutes of light use, so there's something to compare with.
    init(settled: Bool = true) {
        read()
        if settled { run(900) }
    }

    var now: Date { Self.epoch + uptime + slept }
    var started: [Incident] { changes.compactMap { if case .started(let incident, _) = $0 { incident } else { nil } } }
    var updated: [Incident] { changes.compactMap { if case .updated(let incident) = $0 { incident } else { nil } } }
    var ended: [Incident] { changes.compactMap { if case .ended(let incident) = $0 { incident } else { nil } } }

    static func pid(_ name: String) -> Int32 { name.utf8.reduce(1) { ($0 &* 31 &+ Int32($1)) & 0xFFFFFF } }

    mutating func read(
        _ apps: [App] = [], cpu: Double? = nil, kernel: Double = 0.1, used: Double? = nil,
        pressure: MemoryPressure = .normal, thermal: ThermalLevel = .normal, front: String? = nil
    ) {
        let running = light + apps
        let busy = min(1, cpu ?? (running.reduce(kernel) { $0 + $1.cores } / 10))
        let system = SystemReading(
            date: now, cores: 10, cpu: busy,
            memoryUsed: UInt64((used ?? running.reduce(2) { $0 + $1.gigabytes }) * gigabyte), memoryTotal: UInt64(16 * gigabyte),
            pressure: pressure, thermal: thermal
        )
        let usage = running.map { app in
            AppUsage(
                identity: app.identity, cpu: app.cores / 10, memory: UInt64(app.gigabytes * gigabyte),
                members: [.init(id: ProcessKey(pid: Self.pid(app.identity.name), started: 1), name: app.identity.name, path: "", cores: app.cores, memory: 0)]
            )
        }
        let apart = max(0, busy - usage.reduce(0) { $0 + $1.cpu })
        changes += detector.update(
            Activity(system: system, apps: usage + [AppUsage(identity: .kernel, cpu: apart)]),
            uptime: UInt64((1000 + uptime) * 1e9), frontmostPID: front.map(Self.pid), ignoredApps: ignored
        )
    }

    /// Takes readings until `seconds` from now, including one at the end but not one at the start.
    mutating func run(
        _ seconds: Double, every step: Double = 5, _ apps: [App] = [], cpu: Double? = nil, kernel: Double = 0.1,
        used: Double? = nil, pressure: MemoryPressure = .normal, thermal: ThermalLevel = .normal, front: String? = nil
    ) {
        let end = uptime + seconds
        while uptime < end - 0.001 {
            uptime = min(end, uptime + step)
            read(apps, cpu: cpu, kernel: kernel, used: used, pressure: pressure, thermal: thermal, front: front)
        }
    }
}

private let script = Mac.App("yes", cores: 9.6, kind: .command, host: "Terminal")
private let hog = Mac.App("Dropbox", cores: 1)

@Suite struct ProcessorIncidentTests {
    @Test func scriptOnAllCoresGivesOneIncidentNamingIt() throws {
        var mac = Mac()
        let before = mac.now
        mac.run(60, [script])
        #expect(mac.detector.ongoing.count == 1)
        mac.run(300)
        #expect(mac.changes.count == 2)
        let incident = try #require(mac.ended.first)
        #expect(mac.started.map(\.id) == [incident.id])
        #expect(incident.kind == .processor)
        #expect(incident.cause.verdict == .main)
        #expect(incident.cause.named.map(\.name) == ["yes"])
        // From the first busy reading to the first quiet one, without the time spent making sure.
        #expect(incident.start == before + 5)
        #expect(incident.end == before + 65)
        // Winding down doesn't lower the figures.
        #expect(abs((incident.cause.apps.first?.during ?? 0) - 0.96) < 0.001)
        #expect(mac.detector.ongoing.isEmpty)
    }

    @Test func startsAfterExactlyThirtySeconds() {
        var mac = Mac()
        mac.run(30, [script]) // The first busy reading is 5 s in, so this covers 25 s.
        #expect(mac.changes.isEmpty)
        mac.run(5, [script])
        #expect(mac.started.count == 1)
    }

    @Test func aDipBeforeItStartsMeansStartingOver() {
        var mac = Mac()
        mac.run(25, [script])
        mac.run(5, [], cpu: 0.84)
        mac.run(25, [script])
        #expect(mac.changes.isEmpty)
    }

    @Test func aDipWhileOngoingDoesNotEndIt() {
        var mac = Mac()
        mac.run(60, [script])
        mac.run(25)
        mac.run(5, [script])
        mac.run(25)
        mac.run(60, [script])
        // Neither overloaded nor over.
        mac.run(120, [Mac.App("yes", cores: 7.2, kind: .command, host: "Terminal")])
        #expect(mac.ended.isEmpty)
        #expect(mac.started.count == 1)
    }

    @Test func oneReadingAfterALongGapIsNotEnough() {
        var mac = Mac()
        mac.run(200, every: 200, [script])
        #expect(mac.changes.isEmpty)
    }

    @Test func irregularReadings() {
        var mac = Mac()
        let before = mac.now
        for step in [3, 7, 4.5, 11, 2, 6] { mac.run(step, every: step, [script]) }
        #expect(mac.started.map(\.start) == [before + 3])
    }

    @Test func frontmostCauseIsMarked() {
        var mac = Mac()
        mac.run(60, [Mac.App("Final Cut", cores: 9)], front: "Final Cut")
        guard case .started(_, causedByFrontmost: true) = mac.changes.first else { Issue.record("Not marked"); return }

        // A command counts as the terminal it runs in.
        mac = Mac()
        mac.run(60, [script, Mac.App("Terminal")], front: "Terminal")
        guard case .started(_, causedByFrontmost: true) = mac.changes.first else { Issue.record("Not marked"); return }

        mac = Mac()
        mac.run(60, [script], front: "Safari")
        guard case .started(_, causedByFrontmost: false) = mac.changes.first else { Issue.record("Marked"); return }
    }

    @Test func spotlightIsNamed() {
        var mac = Mac()
        mac.run(60, [Mac.App("Spotlight index", cores: 9, kind: .system, id: "system:mds_stores")])
        #expect(mac.started.first?.cause.named.map(\.id) == ["system:mds_stores"])
    }

    @Test func eightBusyAppsHaveNoSingleCause() {
        var mac = Mac()
        // Each stays below the limit for background incidents too.
        mac.run(400, (1...8).map { Mac.App("App \($0)", cores: 0.88) }, kernel: 1.6)
        #expect(mac.started.count == 1)
        #expect(mac.started.first?.cause.verdict == .unclear)
        #expect(mac.started.first?.cause.apps.count == 5)
    }

    @Test func workNobodyAccountsForIsMacOS() {
        var mac = Mac()
        mac.run(60, [Mac.App("Zoom", cores: 3)], kernel: 6)
        #expect(mac.started.first?.cause.verdict == .system)
        #expect(mac.started.first?.cause.apps.contains { $0.app == .kernel } == false)
    }

    @Test func alreadyBusyAppAndNewcomerAreBothNamed() {
        var mac = Mac()
        mac.light.append(Mac.App("HandBrake", cores: 5.5))
        mac.run(600, front: "HandBrake")
        mac.run(60, [Mac.App("Xcode", cores: 3.5)], front: "HandBrake")
        #expect(mac.started.first?.cause.verdict == .several)
        #expect(mac.started.first?.cause.named.map(\.name) == ["HandBrake", "Xcode"])
    }

    @Test func updatesOnlyWhenTheCauseChanges() {
        var mac = Mac()
        mac.run(60, [script])
        #expect(mac.changes.count == 1)
        mac.run(200, [Mac.App("Xcode", cores: 9)])
        #expect(mac.updated.map { $0.cause.named.map(\.name) } == [["Xcode"]])
        #expect(Set(mac.updated.map(\.id)) == Set(mac.started.map(\.id)))
        #expect(mac.detector.ongoing.first?.cause.named.map(\.name) == ["Xcode"])
    }

    @Test func soonAfterwardsContinuesTheSameIncident() throws {
        var mac = Mac()
        let before = mac.now
        mac.run(60, [script])
        mac.run(115) // The first quiet reading is 5 s in, so the next busy one comes 115 s after the end.
        #expect(mac.ended.count == 1)
        mac.run(60, [script])
        #expect(mac.started.count == 1)
        let resumed = try #require(mac.updated.first)
        #expect(resumed.id == mac.started.first?.id)
        #expect(resumed.start == before + 5)
        #expect(resumed.end == nil)
        // Still compared with before the first part.
        #expect(resumed.cause.apps.first?.before == 0)
        mac.run(60)
        #expect(mac.ended.count == 2)
    }

    @Test func twoMinutesLaterIsANewIncident() {
        var mac = Mac()
        mac.run(60, [script])
        mac.run(120)
        mac.run(60, [script])
        #expect(Set(mac.started.map(\.id)).count == 2)
        #expect(mac.updated.isEmpty)
    }
}

@Suite struct BackgroundIncidentTests {
    @Test func oneCoreForSixMinutesGivesOneIncident() throws {
        var mac = Mac()
        let before = mac.now
        mac.run(300, [hog], front: "Safari")
        #expect(mac.changes.isEmpty)
        mac.run(60, [hog], front: "Safari")
        #expect(mac.started.count == 1)
        mac.run(600)
        #expect(mac.changes.count == 2)
        let incident = try #require(mac.ended.first)
        #expect(incident.kind == .background)
        #expect(incident.start == before + 5)
        #expect(incident.end == before + 365)
        #expect(incident.cause.verdict == .main)
        #expect(incident.cause.named.map(\.name) == ["Dropbox"])
        #expect(abs((incident.cause.apps.first?.during ?? 0) - 0.1) < 0.0001)
    }

    @Test func ninetyPercentOfACoreIsEnough() {
        var mac = Mac()
        mac.run(310, [Mac.App("Dropbox", cores: 0.9)])
        #expect(mac.started.count == 1)
        mac = Mac()
        mac.run(600, [Mac.App("Dropbox", cores: 0.89)])
        #expect(mac.changes.isEmpty)
    }

    @Test func aBriefDipDoesNotStartTheFiveMinutesOver() {
        var mac = Mac()
        mac.run(200, [hog])
        mac.run(5, [Mac.App("Dropbox", cores: 0.7)])
        mac.run(100, [hog])
        #expect(mac.started.count == 1)
    }

    @Test func aBurstDoesNotMakeUpForALull() {
        var mac = Mac()
        mac.run(60, [Mac.App("Dropbox", cores: 4)])
        mac.run(235, [Mac.App("Dropbox", cores: 0.6)])
        mac.run(20, [hog])
        #expect(mac.changes.isEmpty)
    }

    @Test func endsAfterAMinuteOfLittleUse() {
        var mac = Mac()
        mac.run(320, [hog])
        let quiet = mac.now
        mac.run(60, [Mac.App("Dropbox", cores: 0.4)])
        #expect(mac.ended.isEmpty)
        mac.run(5, [Mac.App("Dropbox", cores: 0.4)])
        #expect(mac.ended.map(\.end) == [quiet + 5])
    }

    @Test func appInFrontIsNeverReported() {
        var mac = Mac()
        mac.run(600, [hog], front: "Dropbox")
        #expect(mac.changes.isEmpty)
        let command = Mac.App("swift", cores: 1, kind: .command, host: "Terminal")
        mac.run(600, [command, Mac.App("Terminal")], front: "Terminal")
        #expect(mac.changes.isEmpty)
        mac.run(310, [command, Mac.App("Terminal")], front: "Safari")
        #expect(mac.started.count == 1)
    }

    @Test func comingToTheFrontEndsIt() {
        var mac = Mac()
        mac.run(320, [hog])
        mac.run(5, [hog], front: "Dropbox")
        #expect(mac.ended.map(\.end) == [mac.now])
        // Back in the background within two minutes, it's the same incident.
        mac.run(60, [hog], front: "Dropbox")
        mac.run(310, [hog])
        #expect(mac.started.count == 1)
        #expect(mac.updated.map(\.id) == mac.started.map(\.id))
        #expect(mac.updated.first?.isOngoing == true)
    }

    @Test func workDoneOnBehalfOfOthersIsNeverReported() {
        var mac = Mac()
        mac.run(600, [Mac.App("Screen drawing", cores: 2, kind: .system, id: "system:WindowServer")], kernel: 3)
        #expect(mac.changes.isEmpty)
    }

    @Test func ignoredApps() {
        var mac = Mac()
        mac.ignored = ["Dropbox"]
        mac.run(600, [hog])
        #expect(mac.changes.isEmpty)
        mac.ignored = []
        mac.run(310, [hog])
        #expect(mac.started.count == 1)
        mac.ignored = ["Dropbox"]
        mac.run(5, [hog])
        #expect(mac.ended.count == 1)
    }

    @Test func twoAppsAreTwoIncidents() {
        var mac = Mac()
        mac.run(320, [hog, Mac.App("Docker", cores: 1.5)])
        #expect(Set(mac.started.flatMap { $0.cause.named.map(\.name) }) == ["Dropbox", "Docker"])
    }

    @Test func becomesAProcessorIncidentWhenItOverloadsTheMac() throws {
        var mac = Mac()
        let before = mac.now
        mac.run(360, [hog])
        mac.run(60, [Mac.App("Dropbox", cores: 9.5)])
        #expect(mac.started.count == 1)
        let upgraded = try #require(mac.updated.first)
        #expect(mac.updated.count == 1)
        #expect(upgraded.id == mac.started.first?.id)
        #expect(upgraded.kind == .processor)
        #expect(upgraded.start == before + 5)
        #expect(upgraded.cause.apps.first?.before == 0)
        #expect(mac.detector.ongoing.count == 1)
        mac.run(60)
        #expect(mac.ended.map(\.kind) == [.processor])
    }

    @Test func staysSeparateWhenAnotherAppOverloadsTheMac() {
        var mac = Mac()
        mac.run(360, [hog])
        mac.run(60, [hog, script])
        #expect(mac.started.map(\.kind) == [.background, .processor])
        #expect(mac.detector.ongoing.count == 2)
    }

    @Test func overloadingAppIsNotAlsoReportedAsBackground() {
        var mac = Mac()
        mac.run(600, [Mac.App("Dropbox", cores: 9)])
        #expect(mac.started.map(\.kind) == [.processor])
        // Still busy afterwards: only counted from two minutes after the overload, so the two never overlap.
        mac.run(415, [hog])
        #expect(mac.started.count == 1)
        mac.run(30, [hog])
        #expect(mac.started.map(\.kind) == [.processor, .background])
        #expect(mac.started[1].start >= mac.ended[0].end! + 120)
    }
}

@Suite struct MemoryAndHeatIncidentTests {
    @Test func growingAppIsNamed() throws {
        var mac = Mac()
        mac.light.append(Mac.App("Docker", gigabytes: 4))
        mac.run(600)
        for size in stride(from: 1.0, to: 8, by: 1) { mac.run(5, [Mac.App("Chrome", gigabytes: size)]) }
        mac.run(35, [Mac.App("Chrome", gigabytes: 8)], pressure: .warning)
        let incident = try #require(mac.started.first)
        #expect(incident.kind == .memory)
        #expect(incident.cause.verdict == .main)
        #expect(incident.cause.named.map(\.name) == ["Chrome"])
        #expect(incident.cause.apps.first?.during == 8 * gigabyte)
        // It shrinks again, but what counts is the most it used.
        mac.run(60, [Mac.App("Chrome", gigabytes: 1)])
        #expect(mac.ended.isEmpty)
        mac.run(5)
        #expect(mac.ended.first?.cause.apps.first?.during == 8 * gigabyte)
        #expect(mac.changes.count == 2)
    }

    @Test func slowCreepFallsBackToWhoUsesTheMost() {
        var mac = Mac()
        mac.light = [Mac.App("Chrome", gigabytes: 8), Mac.App("Mail", gigabytes: 1), Mac.App("Notes", gigabytes: 0.5)]
        mac.run(600)
        mac.run(35, [Mac.App("Tiny", gigabytes: 0.3)], pressure: .warning)
        #expect(mac.started.first?.cause.verdict == .main)
        #expect(mac.started.first?.cause.named.map(\.name) == ["Chrome"])
    }

    @Test func criticalCountsAfterFiveSeconds() {
        var mac = Mac()
        let before = mac.now
        mac.run(10, pressure: .warning)
        mac.run(5, pressure: .critical)
        #expect(mac.changes.isEmpty)
        mac.run(5, pressure: .critical)
        #expect(mac.started.map(\.start) == [before + 5])
    }

    @Test func criticalOnAndOffWaitsForTheWarning() {
        var mac = Mac()
        for _ in 0..<3 {
            mac.run(5, pressure: .critical)
            mac.run(5, pressure: .warning)
        }
        #expect(mac.changes.isEmpty)
        mac.run(5, pressure: .warning)
        #expect(mac.started.count == 1)
    }

    @Test func recordedHeatGivesOneIncident() throws {
        var mac = Mac()
        let work = [Mac.App("Blender", cores: 6)]
        mac.run(300, work, thermal: .fair, front: "Blender")
        let hot = mac.now
        mac.run(120, work, thermal: .serious, front: "Blender")
        mac.run(60, work, thermal: .critical, front: "Blender")
        mac.run(55, work, thermal: .fair, front: "Blender")
        mac.run(20, work, thermal: .serious, front: "Blender")
        let cool = mac.now
        mac.run(300, thermal: .fair)
        #expect(mac.changes.count == 2)
        let incident = try #require(mac.ended.first)
        #expect(incident.kind == .heat)
        #expect(incident.cause.named.map(\.name) == ["Blender"])
        #expect(incident.start == hot + 5)
        #expect(incident.end == cool + 5)
    }

    @Test func heatWithoutWorkBlamesNobody() {
        var mac = Mac()
        mac.run(60, thermal: .serious)
        #expect(mac.started.first?.cause.verdict == .unclear)
    }
}

@Suite struct DetectorTimingTests {
    @Test func anHourOfNormalUseGivesNothing() {
        var mac = Mac()
        for minute in 0..<60 {
            mac.run(10, [Mac.App("Pages", cores: 9)], front: "Pages") // Opening something
            mac.run(30, [Mac.App("Photos", cores: 2)])
            mac.run(20, minute % 7 == 0 ? [script] : [], pressure: minute % 9 == 0 ? .warning : .normal, thermal: .fair)
        }
        #expect(mac.changes.isEmpty)
    }

    @Test func nothingIsDetectedInTheFirstTwoMinutes() {
        var mac = Mac(settled: false)
        mac.run(145, [script])
        #expect(mac.changes.isEmpty)
        mac.run(5, [script])
        #expect(mac.started.map(\.start) == [Mac.epoch + 120])
        // By then there is something to compare with, and it was just as busy.
        #expect(mac.started.first?.cause.apps.first?.before != nil)
        #expect(mac.started.first?.cause.named.map(\.name) == ["yes"])
    }

    @Test func sleepEndsEverythingAndStartsOver() throws {
        var mac = Mac()
        mac.run(60, [script])
        let asleep = mac.now
        mac.slept += 3600
        mac.run(60, [script])
        #expect(mac.changes.count == 2)
        #expect(mac.ended.first?.end == asleep)
        #expect(mac.ended.first?.id == mac.started.first?.id)

        // One minute after waking plus the usual 30 seconds, and never a continuation.
        mac.run(30, [script])
        #expect(mac.started.count == 1)
        mac.run(5, [script])
        #expect(mac.started.count == 2)
        #expect(mac.updated.isEmpty)
        // Less than a minute was recorded since waking, so there's no comparison.
        let cause = try #require(mac.started.last?.cause)
        #expect(cause.named.map(\.name) == ["yes"])
        #expect(cause.apps.first?.before == nil)
    }

    @Test func sleepInterruptsWaiting() {
        var mac = Mac()
        mac.run(25, [script])
        mac.slept += 45
        mac.run(60, [script])
        #expect(mac.changes.isEmpty)
    }

    @Test func smallClockChangesAreNotSleep() {
        var mac = Mac()
        mac.run(60, [script])
        mac.slept += 20
        mac.run(30, [script])
        mac.slept -= 4000 // The clock was set back.
        mac.run(35)
        #expect(mac.started.count == 1)
        #expect(mac.ended.count == 1)
        #expect(mac.ended[0].end! >= mac.ended[0].start)
    }

    @Test func finishingEndsEverythingForGood() {
        var mac = Mac()
        mac.run(320, [hog], pressure: .warning)
        #expect(mac.detector.ongoing.count == 2)
        let ended = mac.detector.finish(at: mac.now + 1)
        #expect(ended.count == 2)
        #expect(ended.allSatisfy { if case .ended(let incident) = $0 { incident.end == mac.now + 1 } else { false } })
        #expect(mac.detector.ongoing.isEmpty)
        // History may have been deleted, so an old incident must not come back.
        mac.run(60, [hog], pressure: .warning)
        #expect(mac.updated.isEmpty)
        #expect(Set(mac.started.map(\.id)).count == 3)
        #expect(mac.detector.finish(at: mac.now).count == 1)
        #expect(mac.detector.finish(at: mac.now).isEmpty)
    }

    /// Whatever happens, every incident starts once, ends once per start or continuation, and is never lost.
    @Test func changesAlwaysAddUp() {
        var state: UInt64 = 7
        func random(_ range: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % range
        }
        var mac = Mac()
        var open: [UUID: Incident] = [:]
        var known = Set<UUID>()
        for _ in 0..<1500 {
            let apps = ["Dropbox", "Docker", "Xcode"].filter { _ in random(3) > 0 }.map { name in
                Mac.App(name, cores: [0.3, 1, 1, 4, 9][random(5)], gigabytes: Double(random(6)))
            }
            if random(60) == 0 { mac.slept += 100 }
            mac.changes = []
            mac.run(
                [20, 60, 130, 320][random(4)], every: [2, 5, 7.3][random(3)], apps, kernel: Double(random(4)),
                pressure: [.normal, .normal, .warning, .critical][random(4)],
                thermal: [.normal, .fair, .serious][random(3)], front: random(4) == 0 ? "Docker" : nil
            )
            for change in mac.changes {
                switch change {
                case .started(let incident, _):
                    #expect(known.insert(incident.id).inserted)
                    #expect(incident.isOngoing)
                    open[incident.id] = incident
                case .updated(let incident):
                    #expect(known.contains(incident.id) && incident.isOngoing)
                    if let old = open[incident.id] { #expect(old.start == incident.start) }
                    open[incident.id] = incident
                case .ended(let incident):
                    #expect(open.removeValue(forKey: incident.id)?.start == incident.start)
                    #expect(incident.end.map { $0 >= incident.start } == true)
                }
            }
            #expect(Set(open.keys) == Set(mac.detector.ongoing.map(\.id)))
            #expect(open.values.filter { $0.kind == .processor }.count <= 1)
            for incident in open.values {
                #expect(incident.cause.count <= 3 && incident.cause.apps.count <= 5)
                #expect((incident.cause.verdict == .main) == (incident.cause.count == 1) || incident.cause.verdict == .several)
            }
        }
        #expect(known.count > 100)
    }

    /// The whole app must stay under 0.5% of one core, which is 25 ms for each 5 s pass.
    @Test func aPassIsCheap() {
        var mac = Mac(settled: false)
        mac.light = (0..<250).map { Mac.App("App \($0)", cores: 0.035, gigabytes: 0.05) }
        mac.run(700)
        var activity = Activity(system: SystemReading(date: mac.now, cores: 10, cpu: 0.95), apps: mac.light.map { app in
            AppUsage(identity: app.identity, cpu: 0.0035, memory: 50 << 20, members: (0..<4).map {
                .init(id: ProcessKey(pid: $0, started: 1), name: "x", path: "", cores: 0, memory: 0)
            })
        })
        let clock = ContinuousClock()
        let time = clock.measure {
            for _ in 0..<100 {
                mac.uptime += 5
                activity.system.date = mac.now
                _ = mac.detector.update(activity, uptime: UInt64((1000 + mac.uptime) * 1e9), frontmostPID: 99, ignoredApps: [])
            }
        }
        // Generous, because tests are unoptimised and run side by side.
        #expect(time / 100 < .milliseconds(20))
    }
}
