import Foundation
import PerformanceCore
import SQLite3
import Testing
@testable import PerformanceHistory

/// The start of a wall-clock minute.
private let start = Date(timeIntervalSince1970: 1_800_000_000)
private let gigabyte: UInt64 = 1 << 30

private func minutes(_ count: Double) -> Date { start.addingTimeInterval(count * 60) }

private func app(_ name: String) -> AppIdentity {
    AppIdentity(id: "app:/Applications/\(name).app", name: name, kind: .app, path: "/Applications/\(name).app")
}

private func record(
    _ minute: Double, cpu: Double = 0.5, peak: Double = 0.5, memory: UInt64 = 8 * gigabyte,
    apps: [(name: String, cpu: Double, memory: UInt64)] = []
) -> MinuteRecord {
    MinuteRecord(
        date: minutes(minute), cpu: cpu, cpuPeak: peak, memoryUsed: memory, memoryTotal: 16 * gigabyte,
        apps: apps.map { .init(identity: app($0.name), cpu: $0.cpu, memory: $0.memory) }
    )
}

private func close(_ a: Double?, _ b: Double) -> Bool { abs((a ?? .infinity) - b) < 0.0001 }

/// A new folder that is removed afterwards.
private func withFile(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "PerformanceHistoryTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder.appending(path: "Performance/history.sqlite"))
}

private func execute(_ sql: String, at url: URL) {
    var database: OpaquePointer?
    #expect(sqlite3_open(url.path(percentEncoded: false), &database) == SQLITE_OK)
    #expect(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    sqlite3_close(database)
}

/// The names of the apps saved in the file, whether or not they're used.
private func savedApps(in url: URL) -> [String] {
    var database: OpaquePointer?, statement: OpaquePointer?
    sqlite3_open(url.path(percentEncoded: false), &database)
    sqlite3_prepare_v2(database, "SELECT name FROM app", -1, &statement, nil)
    var names: [String] = []
    while sqlite3_step(statement) == SQLITE_ROW { names.append(String(cString: sqlite3_column_text(statement, 0))) }
    sqlite3_finalize(statement)
    sqlite3_close(database)
    return names
}

private func files(beside url: URL) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)
}

private func size(_ url: URL) throws -> Int {
    try #require(FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.size] as? Int)
}

@Suite struct HistoryPointTests {
    @Test func comesBackAsSaved() throws {
        let store = try HistoryStore(url: nil)
        try store.add(record(0, cpu: 0.1234, peak: 0.9876))
        let points = try store.points(from: start, to: minutes(1), maximum: 10)
        #expect(points == [HistoryPoint(date: start, cpu: 0.1234, cpuPeak: 0.9876, memory: 0.5)])
    }

    @Test func averagesIntoPointsAndLeavesGaps() throws {
        let store = try HistoryStore(url: nil)
        for minute in [0, 1, 6, 7] {
            try store.add(record(Double(minute), cpu: Double(minute) / 10, peak: 0.2 + Double(minute) / 10, memory: UInt64(minute) * gigabyte))
        }
        let points = try store.points(from: start, to: minutes(8), maximum: 4)
        #expect(points.map(\.date) == [start, minutes(6)])
        #expect(close(points[0].cpu, 0.05) && close(points[1].cpu, 0.65))
        #expect(close(points[0].cpuPeak, 0.3) && close(points[1].cpuPeak, 0.9))
        #expect(close(points[1].memory, 6.5 / 16))
    }

    @Test(arguments: 1...12) func neverMoreThanAsked(maximum: Int) throws {
        let store = try HistoryStore(url: nil)
        for minute in 0..<10 { try store.add(record(Double(minute))) }
        let points = try store.points(from: start, to: minutes(10), maximum: maximum)
        #expect(points.count <= maximum)
        #expect(points.first?.date == start)
        let gaps = zip(points, points.dropFirst()).map { $1.date.timeIntervalSince($0.date) }
        #expect(Set(gaps).count <= 1)
    }

    @Test func includesEveryMinuteThePeriodOverlaps() throws {
        let store = try HistoryStore(url: nil)
        for minute in 0..<4 { try store.add(record(Double(minute))) }
        func dates(_ from: Double, _ to: Double) throws -> [Date] {
            try store.points(from: minutes(from), to: minutes(to), maximum: 100).map(\.date)
        }
        #expect(try dates(1, 2) == [minutes(1)])
        #expect(try dates(1.5, 2.5) == [minutes(1), minutes(2)])
        #expect(try dates(1.5, 1.5) == [minutes(1)])
        #expect(try dates(2, 2) == [minutes(2)])
        #expect(try dates(2, 1).isEmpty)
        #expect(try dates(10, 20).isEmpty)
        #expect(try store.points(from: start, to: minutes(4), maximum: 0).isEmpty)
        #expect(try store.points(from: .distantPast, to: .distantFuture, maximum: 100).count == 1)
    }

    @Test func theSameMinuteTwiceIsAveraged() throws {
        let store = try HistoryStore(url: nil)
        try store.add(record(0, cpu: 0.2, peak: 0.9, apps: [("A", 0.2, gigabyte), ("B", 0.1, gigabyte)]))
        try store.add(record(0, cpu: 0.4, peak: 0.5, apps: [("A", 0.4, 2 * gigabyte), ("C", 0.1, gigabyte)]))
        let points = try store.points(from: start, to: minutes(1), maximum: 10)
        #expect(points.count == 1)
        #expect(close(points[0].cpu, 0.3) && close(points[0].cpuPeak, 0.9))
        let apps = try store.apps(from: start, to: minutes(1), limit: 10)
        #expect(apps.map(\.cpu).elementsEqual([0.3, 0.05, 0.05], by: { close($0, $1) }))
        #expect(apps.first?.memory == 2 * gigabyte)
    }
}

@Suite struct AppHistoryTests {
    @Test func averagesOverRecordedMinutes() throws {
        let store = try HistoryStore(url: nil)
        try store.add(record(0, apps: [("A", 0.6, gigabyte), ("B", 0.1, 3 * gigabyte)]))
        try store.add(record(1, apps: [("B", 0.1, 2 * gigabyte)]))
        // Nothing was recorded for the rest of the hour.
        let apps = try store.apps(from: start, to: minutes(60), limit: 10)
        #expect(apps.map(\.identity) == [app("A"), app("B")])
        #expect(close(apps[0].cpu, 0.3) && close(apps[1].cpu, 0.1))
        #expect(apps.map(\.memory) == [gigabyte, 3 * gigabyte])
    }

    @Test func sortsByProcessorThenMemory() throws {
        let store = try HistoryStore(url: nil)
        try store.add(record(0, apps: [("A", 0, 1 << 20), ("B", 0, 2 << 20), ("C", 0.1, 0), ("D", 0.2, 0)]))
        #expect(try store.apps(from: start, to: minutes(1), limit: 3).map(\.identity.name) == ["D", "C", "B"])
        #expect(try store.apps(from: start, to: minutes(1), limit: 0).isEmpty)
        #expect(try store.apps(from: minutes(5), to: minutes(6), limit: 3).isEmpty)
    }

    @Test func keepsEveryDetailAndUpdatesIt() throws {
        let store = try HistoryStore(url: nil)
        var identity = AppIdentity(id: "command:x", name: "it's; DROP TABLE app", kind: .command, path: "/x", host: "Terminal", summary: "Zażółć 🐢")
        func save(_ minute: Double) throws -> AppIdentity? {
            var minute = record(minute)
            minute.apps = [.init(identity: identity, cpu: 0.1, memory: 1024)]
            try store.add(minute)
            return try store.apps(from: start, to: minutes(9), limit: 9).first?.identity
        }
        #expect(try save(0) == identity)
        identity.name = "y"
        identity.host = nil
        #expect(try save(1) == identity)
        #expect(try store.apps(from: start, to: minutes(9), limit: 9).count == 1)
    }

    @Test func oddFiguresAreNotACrash() throws {
        let store = try HistoryStore(url: nil)
        try store.add(record(0, cpu: .nan, peak: .infinity, memory: .max, apps: [("A", -1, .max)]))
        #expect(try store.points(from: start, to: minutes(1), maximum: 1).first?.cpu == 0)
    }
}

@Suite struct SavedIncidentTests {
    private let cause = Cause(verdict: .several, count: 2, apps: [
        .init(app: app("A"), before: 0.1, during: 1.0 / 3), .init(app: app("B"), before: nil, during: 7),
    ])

    @Test func comeBackEqualAndNewestFirst() throws {
        let store = try HistoryStore(url: nil)
        let old = Incident(kind: .heat, start: Date(timeIntervalSinceReferenceDate: 800_000_000.123457), end: minutes(1), cause: cause)
        let new = Incident(kind: .memory, start: minutes(5), cause: cause)
        try store.save(old, seen: minutes(1))
        try store.save(new, seen: minutes(6))
        #expect(try store.incidents(since: .distantPast) == [new, old])
        #expect(try store.incidents(since: minutes(1)) == [new])
        #expect(try store.incidents(since: minutes(500)) == [new])
    }

    @Test func savingAgainReplaces() throws {
        let store = try HistoryStore(url: nil)
        var incident = Incident(kind: .processor, start: start)
        try store.save(incident, seen: start)
        incident.end = minutes(3)
        incident.cause = cause
        try store.save(incident, seen: minutes(3))
        #expect(try store.incidents(since: start) == [incident])
    }

    @Test func abandonedOnesEndWhenLastSeen() throws {
        try withFile { url in
            let open = Incident(kind: .background, start: start), done = Incident(kind: .heat, start: minutes(-9), end: minutes(-5))
            do {
                let store = try HistoryStore(url: url)
                try store.save(open, seen: minutes(4))
                try store.save(done, seen: minutes(-5))
            }
            let store = try HistoryStore(url: url)
            try store.closeAbandonedIncidents()
            #expect(try store.incidents(since: .distantPast).map(\.end) == [minutes(4), minutes(-5)])
        }
    }
}

@Suite struct PruningTests {
    private let day = 1440.0

    @Test func removesWhatIsOlderThanThirtyDays() throws {
        try withFile { url in
            let store = try HistoryStore(url: url)
            let now = minutes(31 * day)
            try store.add(record(0, apps: [("Old", 0.1, 1)]))
            try store.add(record(day - 1, apps: [("Old", 0.1, 1)]))
            try store.add(record(day, apps: [("New", 0.1, 1)]))
            let ended = Incident(kind: .heat, start: start, end: minutes(1)), recent = Incident(kind: .heat, start: start, end: minutes(day + 1))
            let ongoing = Incident(kind: .memory, start: minutes(-1))
            for incident in [ended, recent] { try store.save(incident, seen: minutes(1)) }
            try store.save(ongoing, seen: now)

            try store.prune(now: now)
            #expect(try store.points(from: start, to: now, maximum: 100_000).map(\.date) == [minutes(day)])
            #expect(try store.apps(from: start, to: now, limit: 9).map(\.identity.name) == ["New"])
            #expect(try store.incidents(since: .distantPast) == [recent, ongoing])
            // The details of apps with nothing left are removed too.
            #expect(savedApps(in: url) == ["New"])
        }
    }

    @Test func removesTheOldestDaysBeyondTheSizeCapAndShrinks() throws {
        try withFile { url in
            let store = try HistoryStore(url: url)
            let names = (0..<15).map { "App \($0)" }
            // An hour a day for ten days.
            for day in 0..<10 {
                for minute in 0..<60 {
                    try store.add(record(Double(day) * self.day + Double(minute), apps: names.map { ($0, 0.1, gigabyte) }))
                }
            }
            let now = minutes(10 * day)
            try store.prune(now: now, sizeLimit: .max)
            func days() throws -> Set<Int> {
                Set(try store.points(from: start, to: now, maximum: 100_000).map { Int($0.date.timeIntervalSince(start) / 86400) })
            }
            #expect(try days().count == 10)

            let limit = 150_000
            try store.prune(now: now, sizeLimit: Int64(limit))
            let left = try days()
            #expect(!left.isEmpty && left.count < 10)
            #expect(left == Set((10 - left.count)..<10))
            #expect(try size(url) <= limit)

            // Impossible to reach, but it must still finish.
            try store.prune(now: now, sizeLimit: 0)
            #expect(try days().isEmpty)
        }
    }
}

@Suite struct HistoryFileTests {
    private let secret = "Unmistakable"

    private func mentions(_ text: String, in folder: URL) throws -> Bool {
        try files(beside: folder).contains { try Data(contentsOf: $0).range(of: Data(text.utf8)) != nil }
    }

    @Test func survivesReopening() throws {
        try withFile { url in
            do { try HistoryStore(url: url).add(record(0, apps: [("A", 0.1, gigabyte)])) }
            let store = try HistoryStore(url: url)
            try store.add(record(1, apps: [("A", 0.3, gigabyte)]))
            #expect(try store.points(from: start, to: minutes(2), maximum: 9).count == 2)
            #expect(close(try store.apps(from: start, to: minutes(2), limit: 9).first?.cpu, 0.2))
        }
    }

    @Test func isPrivate() throws {
        try withFile { url in
            // An existing file with loose permissions is tightened.
            do { _ = try HistoryStore(url: url) }
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path(percentEncoded: false))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.deletingLastPathComponent().path(percentEncoded: false))

            let store = try HistoryStore(url: url)
            try store.add(record(0))
            func permissions(_ url: URL) throws -> Int? {
                try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.posixPermissions] as? Int
            }
            #expect(try permissions(url.deletingLastPathComponent()) == 0o700)
            let files = try files(beside: url)
            #expect(files.count == 3)
            for file in files { #expect(try permissions(file) == 0o600, "\(file.lastPathComponent)") }
        }
    }

    @Test func deletingEverythingLeavesNothingBehind() throws {
        try withFile { url in
            let store = try HistoryStore(url: url)
            try Data(secret.utf8).write(to: url.appendingPathExtension("unreadable"))
            for minute in 0..<300 { try store.add(record(Double(minute), apps: [(secret, 0.1, gigabyte)])) }
            try store.save(Incident(kind: .heat, start: start, cause: Cause(verdict: .main, count: 1, apps: [.init(app: app(secret), before: nil, during: 1)])), seen: start)
            #expect(try mentions(secret, in: url))

            try store.deleteAll()
            #expect(try !mentions(secret, in: url))
            #expect(try store.points(from: start, to: minutes(300), maximum: 9).isEmpty)
            #expect(try store.incidents(since: .distantPast).isEmpty)

            try store.add(record(0, apps: [("A", 0.1, gigabyte)]))
            #expect(try store.apps(from: start, to: minutes(1), limit: 9).count == 1)
        }
    }

    @Test func deletingWorksInMemory() throws {
        let store = try HistoryStore(url: nil)
        try store.add(record(0))
        try store.deleteAll()
        #expect(try store.points(from: start, to: minutes(1), maximum: 9).isEmpty)
        try store.add(record(0))
    }

    @Test func aDamagedFileIsMovedAside() throws {
        try withFile { url in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let aside = url.appendingPathExtension("unreadable")
            for text in ["not a database", String(repeating: "still not a database", count: 1000)] {
                try Data(text.utf8).write(to: url)
                let store = try HistoryStore(url: url)
                try store.add(record(0))
                #expect(try store.points(from: start, to: minutes(1), maximum: 9).count == 1)
                #expect(try Data(contentsOf: aside) == Data(text.utf8))
            }
        }
    }

    @Test func damageInTheMiddleIsNoticed() throws {
        try withFile { url in
            do {
                let store = try HistoryStore(url: url)
                for minute in 0..<500 { try store.add(record(Double(minute), apps: (0..<9).map { ("App \($0)", 0.1, gigabyte) })) }
            }
            var data = try Data(contentsOf: url)
            data.replaceSubrange(40960..<49152, with: Data(repeating: 0xa5, count: 8192))
            try data.write(to: url)
            let store = try HistoryStore(url: url)
            #expect(try store.points(from: start, to: minutes(500), maximum: 9).isEmpty)
            #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("unreadable").path(percentEncoded: false)))
        }
    }

    @Test func aNewerVersionsFileIsKeptIntact() throws {
        try withFile { url in
            do { try HistoryStore(url: url).add(record(0, apps: [(secret, 0.1, gigabyte)])) }
            execute("PRAGMA user_version = 99", at: url)
            let store = try HistoryStore(url: url)
            #expect(try store.points(from: start, to: minutes(1), maximum: 9).isEmpty)
            #expect(try Data(contentsOf: url.appendingPathExtension("unreadable")).range(of: Data(secret.utf8)) != nil)
        }
    }

    @Test func aFolderThatCannotBeMadeIsAnError() {
        #expect(throws: (any Error).self) { try HistoryStore(url: URL(filePath: "/dev/null/history.sqlite")) }
    }

    /// Thirty full days: 43,200 minutes with 15 apps each. The limits are loose because tests aren't optimized
    /// and run in parallel. An optimized build takes about 7 ms for the points and 33 ms for the apps on an M4.
    @Test func staysSmallAndQuickWithThirtyDays() throws {
        try withFile { url in
            let store = try HistoryStore(url: url)
            let count = 43_200
            for minute in 0..<count {
                try store.add(record(Double(minute), apps: (0..<15).map { index in
                    // Some apps are always there and others come and go.
                    let name = "App \(index < 8 ? index : 8 + (minute / 7 + index * 6) % 92)"
                    return (name, Double((index * 131 + minute) % 2000) / 10_000, UInt64(minute % 4000 + 10) << 20)
                }))
            }
            let clock = ContinuousClock(), end = minutes(Double(count))
            let points = try clock.measure { _ = try store.points(from: start, to: end, maximum: 300) }
            let apps = try clock.measure { _ = try store.apps(from: start, to: end, limit: 10) }
            #expect(points < .milliseconds(500) && apps < .seconds(2), "\(points), \(apps)")
            #expect(try size(url) < 25_000_000)
        }
    }
}
