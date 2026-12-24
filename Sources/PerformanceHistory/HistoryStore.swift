import Foundation
import PerformanceCore
import SQLite3

/// What went wrong with the history file, in SQLite's words.
public struct HistoryError: LocalizedError {
    public var code: Int32
    public var message: String

    public var errorDescription: String? { message }

    /// The file itself is the problem, so trying again won't help. A full disk or a locked file isn't.
    fileprivate var isUnreadable: Bool { code == SQLITE_NOTADB || code == SQLITE_CORRUPT }
}

/// Thirty days of history in a small SQLite file.
///
/// Not thread-safe; used from inside one actor. The file holds only what's in `MinuteRecord` and `Incident`.
public final class HistoryStore {
    private enum Value {
        case int(Int64), real(Double), text(String), null

        init(_ text: String?) { self = text.map(Value.text) ?? .null }
    }

    private static let version: Int64 = 1
    private static let keptDays = 30.0
    private static let sizeLimit: Int64 = 100_000_000

    /// Shares are whole numbers of 1/10000 and memory is in KiB, because SQLite stores small integers in fewer bytes.
    /// Incident dates count from 2001, as `Date` does, so they come back exactly equal.
    private static let schema = """
        CREATE TABLE app (
            id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, name TEXT NOT NULL, kind TEXT NOT NULL,
            path TEXT NOT NULL, host TEXT, summary TEXT
        );
        CREATE TABLE minute (
            minute INTEGER PRIMARY KEY, cpu INTEGER NOT NULL, peak INTEGER NOT NULL,
            memory INTEGER NOT NULL, memory_total INTEGER NOT NULL, pressure INTEGER NOT NULL, thermal INTEGER NOT NULL
        );
        CREATE TABLE minute_app (
            minute INTEGER NOT NULL, app INTEGER NOT NULL, cpu INTEGER NOT NULL, memory INTEGER NOT NULL,
            PRIMARY KEY (minute, app)
        ) WITHOUT ROWID;
        CREATE TABLE incident (
            id TEXT PRIMARY KEY, kind TEXT NOT NULL, started REAL NOT NULL, ended REAL, seen REAL NOT NULL,
            cause TEXT NOT NULL
        );
        """

    private let url: URL?
    private var database: OpaquePointer?
    /// Prepared once and reused, by their SQL. There are only a handful.
    private var statements: [String: OpaquePointer] = [:]

    /// nil url = in memory, for tests and demos. Creates the folder, which should be the app's own.
    /// A file that is damaged, or made by a newer version, is moved aside to `<name>.unreadable`.
    public init(url: URL?) throws {
        self.url = url
        do {
            try open()
        } catch let error as HistoryError where error.isUnreadable && url != nil {
            close()
            try moveAside()
            try open()
        }
    }

    deinit { close() }

    // MARK: - Saving

    /// Adding a minute that's already there, because the app was reopened within it or the clock was set back,
    /// averages the two. The higher peak, memory per app and warning levels are kept.
    public func add(_ record: MinuteRecord) throws {
        let minute = Self.minute(of: record.date)
        try transaction {
            let exists = try !rows("SELECT 1 FROM minute WHERE minute = ?", [.int(minute)]) { _ in true }.isEmpty
            try run("""
                INSERT INTO minute VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (minute) DO UPDATE SET
                    cpu = (cpu + excluded.cpu) / 2, peak = max(peak, excluded.peak),
                    memory = (memory + excluded.memory) / 2, memory_total = excluded.memory_total,
                    pressure = max(pressure, excluded.pressure), thermal = max(thermal, excluded.thermal)
                """, [
                    .int(minute), .int(Self.stored(record.cpu)), .int(Self.stored(record.cpuPeak)),
                    .int(Int64(record.memoryUsed >> 10)), .int(Int64(record.memoryTotal >> 10)),
                    .int(Int64(record.pressure.rawValue)), .int(Int64(record.thermal.rawValue)),
                ])
            if exists { try run("UPDATE minute_app SET cpu = cpu / 2 WHERE minute = ?", [.int(minute)]) }

            // In key order, each row goes at the end of the table and fills its pages.
            let apps = try record.apps.map { (id: try id(for: $0.identity), app: $0) }.sorted { $0.id < $1.id }
            for (id, app) in apps {
                try run("""
                    INSERT INTO minute_app VALUES (?, ?, ?, ?)
                    ON CONFLICT (minute, app) DO UPDATE SET cpu = cpu + excluded.cpu, memory = max(memory, excluded.memory)
                    """, [
                        .int(minute), .int(id), .int(Self.stored(exists ? app.cpu / 2 : app.cpu)), .int(Int64(app.memory >> 10)),
                    ])
            }
        }
    }

    /// Inserts or replaces. `seen` is when it was last known to be going on.
    public func save(_ incident: Incident, seen: Date) throws {
        let cause = String(decoding: try JSONEncoder().encode(incident.cause), as: UTF8.self)
        try run("INSERT OR REPLACE INTO incident VALUES (?, ?, ?, ?, ?, ?)", [
            .text(incident.id.uuidString), .text(incident.kind.rawValue),
            .real(incident.start.timeIntervalSinceReferenceDate),
            incident.end.map { .real($0.timeIntervalSinceReferenceDate) } ?? .null,
            .real(seen.timeIntervalSinceReferenceDate), .text(cause),
        ])
    }

    /// After a crash: ends every open incident at the time it was last seen.
    public func closeAbandonedIncidents() throws {
        try run("UPDATE incident SET ended = max(started, seen) WHERE ended IS NULL")
    }

    /// The app's number, adding it or updating its details if needed.
    private func id(for app: AppIdentity) throws -> Int64 {
        let details: [Value] = [
            .text(app.name), .text(app.kind.rawValue), .text(app.path), Value(app.host), Value(app.summary), .text(app.id),
        ]
        let known = try rows("SELECT id, key, name, kind, path, host, summary FROM app WHERE key = ?", [.text(app.id)]) {
            (id: sqlite3_column_int64($0, 0), identity: Self.identity($0, from: 1))
        }.first
        if let known {
            if known.identity != app {
                try run("UPDATE app SET name = ?, kind = ?, path = ?, host = ?, summary = ? WHERE key = ?", details)
            }
            return known.id
        }
        try run("INSERT INTO app (name, kind, path, host, summary, key) VALUES (?, ?, ?, ?, ?, ?)", details)
        return sqlite3_last_insert_rowid(database)
    }

    // MARK: - Reading

    /// Newest first; incidents still ongoing or ending after `since`.
    public func incidents(since: Date) throws -> [Incident] {
        try rows(
            "SELECT id, kind, started, ended, cause FROM incident WHERE ended IS NULL OR ended > ? ORDER BY started DESC",
            [.real(since.timeIntervalSinceReferenceDate)]
        ) { row -> Incident? in
            // One bad row shouldn't hide the others.
            guard let id = UUID(uuidString: Self.text(row, 0) ?? ""),
                  let kind = Incident.Kind(rawValue: Self.text(row, 1) ?? ""),
                  let cause = try? JSONDecoder().decode(Cause.self, from: Data((Self.text(row, 4) ?? "").utf8))
            else { return nil }
            let ended = sqlite3_column_type(row, 3) == SQLITE_NULL
                ? nil : Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 3))
            return Incident(
                id: id, kind: kind, start: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(row, 2)),
                end: ended, cause: cause
            )
        }.compactMap { $0 }
    }

    /// At most `maximum` evenly sized points, oldest first, covering every minute that overlaps the period.
    /// Points with nothing recorded are left out, so gaps stay gaps.
    public func points(from: Date, to: Date, maximum: Int) throws -> [HistoryPoint] {
        guard maximum > 0, let minutes = Self.minutes(from: from, to: to) else { return [] }
        let size = (Int64(minutes.count) - 1) / Int64(maximum) + 1
        return try rows("""
            SELECT (minute - ?1) / ?2 AS point, avg(cpu), max(peak), avg(memory * 1.0 / nullif(memory_total, 0))
            FROM minute WHERE minute BETWEEN ?1 AND ?3 GROUP BY point ORDER BY point
            """, [.int(minutes.lowerBound), .int(size), .int(minutes.upperBound)]) {
                HistoryPoint(
                    date: Date(timeIntervalSince1970: Double(minutes.lowerBound + sqlite3_column_int64($0, 0) * size) * 60),
                    cpu: sqlite3_column_double($0, 1) / 10_000, cpuPeak: sqlite3_column_double($0, 2) / 10_000,
                    memory: sqlite3_column_double($0, 3)
                )
            }
    }

    /// The apps that used the most, by processor and then memory. A minute that doesn't list an app counts as
    /// zero for it, and minutes that weren't recorded don't count at all.
    public func apps(from: Date, to: Date, limit: Int) throws -> [AppHistory] {
        guard limit > 0, let minutes = Self.minutes(from: from, to: to) else { return [] }
        let period: [Value] = [.int(minutes.lowerBound), .int(minutes.upperBound)]
        let recorded = try rows("SELECT count(*) FROM minute WHERE minute BETWEEN ? AND ?", period) { sqlite3_column_double($0, 0) }[0]
        guard recorded > 0 else { return [] }

        // Adding up here takes about a seventh of the time of GROUP BY, which would sort every row first.
        // App numbers are small and dense, so they can be positions in an array.
        var totals = [(cpu: Int64, memory: Int64)](repeating: (0, 0), count: Int(try number("SELECT max(id) FROM app")) + 1)
        try each("SELECT app, cpu, memory FROM minute_app WHERE minute BETWEEN ? AND ?", period) {
            let app = Int(sqlite3_column_int64($0, 0))
            guard totals.indices.contains(app) else { return }
            totals[app].cpu += sqlite3_column_int64($0, 1)
            totals[app].memory = max(totals[app].memory, sqlite3_column_int64($0, 2))
        }
        let top = totals.indices.filter { totals[$0] != (0, 0) }.sorted { totals[$0] > totals[$1] }.prefix(limit)
        return try top.flatMap { app in
            try rows("SELECT key, name, kind, path, host, summary FROM app WHERE id = ?", [.int(Int64(app))]) {
                AppHistory(
                    identity: Self.identity($0, from: 0), cpu: Double(totals[app].cpu) / 10_000 / recorded,
                    memory: UInt64(totals[app].memory) << 10
                )
            }
        }
    }

    // MARK: - Removing

    /// Removes data older than 30 days, and the oldest data beyond the size cap.
    public func prune(now: Date) throws { try prune(now: now, sizeLimit: Self.sizeLimit) }

    func prune(now: Date, sizeLimit: Int64) throws {
        var removed = try remove(before: now.addingTimeInterval(-Self.keptDays * 86400))
        while try usedBytes() > sizeLimit, let oldest = try oldest() {
            removed += try remove(before: oldest.addingTimeInterval(86400))
        }
        guard removed > 0 else { return }
        try run("DELETE FROM app WHERE id NOT IN (SELECT app FROM minute_app)")
        // Hands the freed space back to the disk.
        try execute("PRAGMA incremental_vacuum")
        try execute("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    /// Closes and deletes the file rather than emptying it, so nothing can be recovered from unused parts of it.
    /// The store can be used again straight away.
    public func deleteAll() throws {
        close()
        // Reopen even if a file couldn't be deleted, then say so.
        let deletion = Result { try removeFiles() }
        try open()
        try deletion.get()
    }

    /// Returns how many rows were removed.
    private func remove(before date: Date) throws -> Int32 {
        let start = sqlite3_total_changes(database)
        try transaction {
            let minute = Self.minute(of: date)
            try run("DELETE FROM minute WHERE minute < ?", [.int(minute)])
            try run("DELETE FROM minute_app WHERE minute < ?", [.int(minute)])
            try run("DELETE FROM incident WHERE coalesce(ended, seen) < ?", [.real(date.timeIntervalSinceReferenceDate)])
        }
        return sqlite3_total_changes(database) - start
    }

    private func oldest() throws -> Date? {
        let minute = try rows("SELECT min(minute) FROM minute HAVING count(*) > 0") {
            Date(timeIntervalSince1970: sqlite3_column_double($0, 0) * 60)
        }
        let incident = try rows("SELECT min(coalesce(ended, seen)) FROM incident HAVING count(*) > 0") {
            Date(timeIntervalSinceReferenceDate: sqlite3_column_double($0, 0))
        }
        return (minute + incident).min()
    }

    private func usedBytes() throws -> Int64 {
        try (number("PRAGMA page_count") - number("PRAGMA freelist_count")) * number("PRAGMA page_size")
    }

    // MARK: - The file

    private func open() throws {
        if let url { try prepareFiles(at: url) }
        // One actor uses this at a time, so SQLite's own locking between threads isn't needed.
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        try check(sqlite3_open_v2(url?.path(percentEncoded: false) ?? ":memory:", &database, flags, nil))
        sqlite3_busy_timeout(database, 2000)

        let version = try number("PRAGMA user_version")
        let isEmpty = try number("SELECT count(*) FROM sqlite_schema") == 0
        guard version == Self.version || (version == 0 && isEmpty) else {
            throw HistoryError(code: SQLITE_NOTADB, message: "The history file was made by another version of the app")
        }
        if isEmpty {
            // Both only work before the first table exists. Every minute rewrites a few pages, so small ones
            // save about 11 MB of disk writes a day compared with SQLite's usual 4 KB.
            try execute("PRAGMA page_size = 1024")
            try execute("PRAGMA auto_vacuum = INCREMENTAL")
        }
        try execute("PRAGMA journal_mode = WAL")
        // Safe against crashes. A power cut can lose the last few minutes, but not damage the file.
        try execute("PRAGMA synchronous = NORMAL")
        try execute("PRAGMA temp_store = MEMORY")
        // Empties the log whenever it reaches about 1 MB. Adding to a file writes less than going over an old one.
        try execute("PRAGMA wal_autocheckpoint = 1000")
        try execute("PRAGMA journal_size_limit = 0")
        if isEmpty {
            try transaction {
                try execute(Self.schema)
                try execute("PRAGMA user_version = \(Self.version)")
            }
        } else if let problem = try rows("PRAGMA quick_check(1)", row: { Self.text($0, 0) ?? "" }).first, problem != "ok" {
            // Damage further in would otherwise make saving fail from now on.
            throw HistoryError(code: SQLITE_CORRUPT, message: problem)
        }
    }

    private func close() {
        for statement in statements.values { sqlite3_finalize(statement) }
        statements = [:]
        sqlite3_close(database)
        database = nil
    }

    /// Keeps other users of the Mac out. SQLite gives the files beside the database the same permissions.
    private func prepareFiles(at url: URL) throws {
        let files = FileManager.default
        let folder = url.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder.path(percentEncoded: false), 0o700)

        let path = url.path(percentEncoded: false)
        if !files.fileExists(atPath: path) {
            files.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        for part in Self.parts { chmod(path + part, 0o600) }
    }

    /// The database, its log and the log's index.
    private static let parts = ["", "-wal", "-shm"]
    private static let unreadable = ".unreadable"

    private func moveAside() throws {
        guard let path = url?.path(percentEncoded: false) else { return }
        for part in Self.parts {
            try Self.removeFile(path + Self.unreadable + part)
            if FileManager.default.fileExists(atPath: path + part) {
                try FileManager.default.moveItem(atPath: path + part, toPath: path + Self.unreadable + part)
            }
        }
    }

    /// Includes a file that was moved aside, because it's history too.
    private func removeFiles() throws {
        guard let path = url?.path(percentEncoded: false) else { return }
        for part in Self.parts + Self.parts.map({ Self.unreadable + $0 }) { try Self.removeFile(path + part) }
    }

    private static func removeFile(_ path: String) throws {
        if FileManager.default.fileExists(atPath: path) { try FileManager.default.removeItem(atPath: path) }
    }

    // MARK: - SQLite

    private func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN IMMEDIATE")
        do {
            try body()
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }

    private func run(_ sql: String, _ values: [Value] = []) throws { try each(sql, values) { _ in } }

    private func number(_ sql: String) throws -> Int64 { try rows(sql) { sqlite3_column_int64($0, 0) }.first ?? 0 }

    private func rows<Row>(_ sql: String, _ values: [Value] = [], row: (OpaquePointer) -> Row) throws -> [Row] {
        var result: [Row] = []
        try each(sql, values) { result.append(row($0)) }
        return result
    }

    private func each(_ sql: String, _ values: [Value], row: (OpaquePointer) -> Void) throws {
        let statement = try prepared(sql)
        // A statement left unfinished would stop the log from being cleared.
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (index, value) in values.enumerated() {
            let index = Int32(index + 1)
            let code = switch value {
            case .int(let number): sqlite3_bind_int64(statement, index, number)
            case .real(let number): sqlite3_bind_double(statement, index, number)
            case .text(let text): sqlite3_bind_text(statement, index, text, -1, Self.copied)
            case .null: sqlite3_bind_null(statement, index)
            }
            try check(code)
        }
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { return }
            guard code == SQLITE_ROW else { throw failure(code) }
            row(statement)
        }
    }

    private func prepared(_ sql: String) throws -> OpaquePointer {
        if let statement = statements[sql] { return statement }
        guard database != nil else { throw HistoryError(code: SQLITE_MISUSE, message: "The history file isn't open") }
        var statement: OpaquePointer?
        try check(sqlite3_prepare_v3(database, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil))
        guard let statement else { throw failure(SQLITE_MISUSE) }
        statements[sql] = statement
        return statement
    }

    /// For statements without values, run rarely or several at once.
    private func execute(_ sql: String) throws {
        guard database != nil else { throw HistoryError(code: SQLITE_MISUSE, message: "The history file isn't open") }
        try check(sqlite3_exec(database, sql, nil, nil, nil))
    }

    private func check(_ code: Int32) throws { if code != SQLITE_OK { throw failure(code) } }

    private func failure(_ code: Int32) -> HistoryError {
        HistoryError(code: code & 0xff, message: String(cString: database == nil ? sqlite3_errstr(code) : sqlite3_errmsg(database)))
    }

    /// Tells SQLite to copy a string, because Swift's may be gone by the time it's used.
    private static let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(row, column).map { String(cString: $0) }
    }

    /// Reads key, name, kind, path, host and summary, in that order.
    private static func identity(_ row: OpaquePointer, from first: Int32) -> AppIdentity {
        AppIdentity(
            id: text(row, first) ?? "", name: text(row, first + 1) ?? "",
            kind: AppIdentity.Kind(rawValue: text(row, first + 2) ?? "") ?? .background,
            path: text(row, first + 3) ?? "", host: text(row, first + 4), summary: text(row, first + 5)
        )
    }

    // MARK: - Units

    private static func stored(_ share: Double) -> Int64 {
        share.isFinite ? Int64((min(max(share, 0), 100) * 10_000).rounded()) : 0
    }

    private static func minute(of date: Date) -> Int64 { Int64((date.timeIntervalSince1970 / 60).rounded(.down)) }

    /// Every minute that overlaps the period. A single moment gives the minute it's in.
    private static func minutes(from: Date, to: Date) -> ClosedRange<Int64>? {
        guard from <= to else { return nil }
        let first = minute(of: from)
        return first...max(first, Int64((to.timeIntervalSince1970 / 60).rounded(.up)) - 1)
    }
}
