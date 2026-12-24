import Foundation
import PerformanceCore

/// Writes down what the Mac is doing, notices slowdowns, and answers questions about the past.
///
/// Slowdowns are still noticed if the history file can't be used. Then history lasts until the app quits,
/// and `problem` says why.
public actor Recorder: HistorySource {
    public typealias Change = IncidentDetector.Change

    /// Where the app keeps its history.
    public static let defaultURL = URL.applicationSupportDirectory.appending(path: "Performance/history.sqlite")

    /// Why history isn't being saved, or nil if it is.
    public private(set) var problem: String?

    private let url: URL?
    private var openStore: HistoryStore?
    /// Set if the file couldn't be opened, which means `openStore` is in memory.
    private var openingError: Error?
    private var minutes = MinuteRecorder()
    private var detector = IncidentDetector()
    private var lastSaved = Date.distantPast
    private var lastPruned = Date.distantPast

    /// nil url = in memory. The file is opened at first use, so this returns at once.
    public init(url: URL?) { self.url = url }

    /// Call on every pass. Returns what changed about slowdowns, which is already saved by then.
    ///
    /// - Parameter uptime: nanoseconds, not advancing during sleep.
    public func record(
        _ activity: Activity, uptime: UInt64, frontmostPID: Int32?, ignoredApps: Set<String> = []
    ) -> [Change] {
        let now = activity.system.date
        if let minute = minutes.add(activity) { write { try $0.add(minute) } }

        let changes = detector.update(activity, uptime: uptime, frontmostPID: frontmostPID, ignoredApps: ignoredApps)
        save(changes, seen: now)
        // Keeps the figures current, and says how far an incident got if the app crashes.
        if abs(now.timeIntervalSince(lastSaved)) >= 60 {
            lastSaved = now
            for incident in detector.ongoing { write { try $0.save(incident, seen: now) } }
        }
        if abs(now.timeIntervalSince(lastPruned)) >= 86400 {
            lastPruned = now
            write { try $0.prune(now: now) }
        }
        return changes
    }

    /// Saves everything unfinished. Call before quitting.
    public func finish(at date: Date = Date()) {
        if let minute = minutes.flush() { write { try $0.add(minute) } }
        save(detector.finish(at: date), seen: date)
    }

    /// Something still going on is noticed again later, as if it had just started.
    public func deleteAll() throws {
        _ = minutes.flush()
        _ = detector.finish(at: Date())
        // The file may still be there even though it couldn't be opened before.
        if isTemporary { openStore = nil }
        let store = try store()
        if let openingError { throw openingError }
        try store.deleteAll()
        problem = nil
    }

    // MARK: - HistorySource

    public func points(from: Date, to: Date, maximum: Int) -> [HistoryPoint] {
        (try? store().points(from: from, to: to, maximum: maximum)) ?? []
    }

    public func apps(from: Date, to: Date, limit: Int) -> [AppHistory] {
        (try? store().apps(from: from, to: to, limit: limit)) ?? []
    }

    public func incidents(since: Date) -> [Incident] {
        (try? store().incidents(since: since)) ?? []
    }

    // MARK: - The store

    private func save(_ changes: [Change], seen: Date) {
        for change in changes {
            switch change {
            case .started(let incident, _), .updated(let incident), .ended(let incident):
                write { try $0.save(incident, seen: seen) }
            }
        }
    }

    private func write(_ body: (HistoryStore) throws -> Void) {
        do {
            try body(try store())
            // A disk that was full can have room again.
            if !isTemporary { problem = nil }
        } catch {
            problem = error.localizedDescription
        }
    }

    private var isTemporary: Bool { openingError != nil }

    private func store() throws -> HistoryStore {
        if let openStore { return openStore }
        do {
            let store = try HistoryStore(url: url)
            // Whatever was going on when the app last crashed is over.
            try store.closeAbandonedIncidents()
            openingError = nil
            openStore = store
            return store
        } catch {
            openingError = error
            problem = error.localizedDescription
            let store = try HistoryStore(url: nil)
            openStore = store
            return store
        }
    }
}
