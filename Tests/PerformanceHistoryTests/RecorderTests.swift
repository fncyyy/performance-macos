import Foundation
import PerformanceCore
import Testing
@testable import PerformanceHistory

/// The start of a wall-clock minute.
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let busyApp = AppIdentity(id: "app:/Applications/Busy.app", name: "Busy", kind: .app, path: "/Applications/Busy.app")

/// Takes a reading every five seconds from a made-up ten-core Mac.
private actor Mac {
    let recorder: Recorder
    private(set) var now = start

    init(_ recorder: Recorder) { self.recorder = recorder }

    @discardableResult
    func run(_ seconds: Double, cpu: Double) async -> [Recorder.Change] {
        var changes: [Recorder.Change] = []
        for _ in 0..<Int(seconds / 5) {
            let activity = Activity(
                system: SystemReading(date: now, cores: 10, cpu: cpu, memoryUsed: 8 << 30, memoryTotal: 16 << 30),
                apps: [AppUsage(identity: busyApp, cpu: cpu, memory: 1 << 30)]
            )
            changes += await recorder.record(activity, uptime: UInt64((1000 + now.timeIntervalSince(start)) * 1e9), frontmostPID: nil)
            now += 5
        }
        return changes
    }
}

/// A new folder that is removed afterwards.
private func withFile(_ body: (URL) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "RecorderTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(folder.appending(path: "Performance/history.sqlite"))
}

@Suite struct RecorderTests {
    @Test func aSlowdownIsSavedWhileItHappensAndAfterwards() async throws {
        let recorder = Recorder(url: nil)
        let mac = Mac(recorder)
        #expect(await mac.run(600, cpu: 0.02).isEmpty)
        let changes = await mac.run(60, cpu: 0.95)
        guard case .started(let incident, false) = changes.first else { Issue.record("Nothing started"); return }
        #expect(incident.kind == .processor)

        let ongoing = try #require(await recorder.incidents(since: start).first)
        #expect(ongoing.id == incident.id && ongoing.isOngoing)
        #expect(ongoing.cause.named == [busyApp])

        await mac.run(120, cpu: 0.02)
        let ended = await recorder.incidents(since: start)
        #expect(ended.map(\.id) == [incident.id])
        #expect(ended.first?.end == start.addingTimeInterval(660))
    }

    @Test func minutesBecomeHistory() async {
        let recorder = Recorder(url: nil)
        let mac = Mac(recorder)
        await mac.run(300, cpu: 0.3)
        // The fifth minute isn't over yet.
        #expect(await recorder.points(from: start, to: mac.now, maximum: 100).count == 4)
        await recorder.finish(at: mac.now)
        let points = await recorder.points(from: start, to: mac.now, maximum: 100)
        #expect(points.count == 5)
        #expect(points.allSatisfy { abs($0.cpu - 0.3) < 0.001 })
        #expect(await recorder.apps(from: start, to: mac.now, limit: 5).map(\.identity) == [busyApp])
    }

    @Test func quittingEndsWhatIsGoingOn() async throws {
        try await withFile { url in
            let recorder = Recorder(url: url)
            let mac = Mac(recorder)
            await mac.run(300, cpu: 0.02)
            await mac.run(60, cpu: 0.95)
            await recorder.finish(at: mac.now)

            let reopened = Recorder(url: url)
            #expect(await reopened.incidents(since: start).first?.end == mac.now)
            #expect(await reopened.points(from: start, to: mac.now, maximum: 100).count == 6)
        }
    }

    @Test func aCrashLosesAtMostAMinute() async throws {
        try await withFile { url in
            let recorder = Recorder(url: url)
            let mac = Mac(recorder)
            await mac.run(300, cpu: 0.02)
            await mac.run(300, cpu: 0.95)
            // Nothing is told to finish.
            let reopened = Recorder(url: url)
            let end = try #require(await reopened.incidents(since: start).first?.end)
            #expect(await mac.now.timeIntervalSince(end) <= 65)
            #expect(await reopened.points(from: start, to: mac.now, maximum: 100).count >= 9)
        }
    }

    @Test func deletingLeavesNothing() async throws {
        try await withFile { url in
            let recorder = Recorder(url: url)
            let mac = Mac(recorder)
            await mac.run(300, cpu: 0.02)
            await mac.run(60, cpu: 0.95)
            try await recorder.deleteAll()
            #expect(await recorder.incidents(since: .distantPast).isEmpty)
            #expect(await recorder.points(from: start, to: mac.now, maximum: 100).isEmpty)
            // The slowdown is still going on, so it's found again, but nothing from before comes back.
            let changes = await mac.run(60, cpu: 0.95)
            #expect(changes.count == 1)
            #expect(try #require(await recorder.incidents(since: start).first).start >= start.addingTimeInterval(355))
        }
    }

    @Test func slowdownsAreNoticedWithoutAUsableFile() async throws {
        // Nothing can be created inside a file.
        let recorder = Recorder(url: URL(fileURLWithPath: "/dev/null/Performance/history.sqlite"))
        let mac = Mac(recorder)
        await mac.run(300, cpu: 0.02)
        #expect(await mac.run(60, cpu: 0.95).count == 1)
        #expect(await recorder.incidents(since: start).count == 1)
        #expect(await recorder.problem != nil)
        await #expect(throws: (any Error).self) { try await recorder.deleteAll() }
    }
}
