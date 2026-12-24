import Foundation

/// Notices when the Mac was slow, from the readings the app takes anyway.
///
/// Conditions must hold for a while before an incident starts or ends, so short spikes
/// and dips change nothing. Durations are measured in uptime, which stands still during sleep.
public struct IncidentDetector: Sendable {
    public enum Change: Sendable, Equatable {
        /// causedByFrontmost: the main cause is the app the user has in front, so no notification is needed.
        case started(Incident, causedByFrontmost: Bool)
        /// The cause was re-evaluated and changed while ongoing.
        case updated(Incident)
        case ended(Incident)
    }

    /// What a condition is about: the whole Mac, or one app running in the background.
    private enum Subject: Hashable {
        case mac(Incident.Kind)
        case app(String)
    }

    private struct Moment {
        var uptime: UInt64
        var date: Date
    }

    /// A condition that is true but hasn't lasted long enough yet.
    private struct Pending {
        var since: Moment
        /// Since when memory pressure has been critical, which counts sooner than a warning.
        var criticalSince: UInt64?
        /// Everything recorded before the condition became true. Shares its storage until something changes.
        var baseline: Baseline
        var totals: Totals
        /// Seconds times cores for background apps, counting at most one core so a burst can't make up for a lull.
        var steadyUse = 0.0
        /// The incident this continues, if one like it only just ended.
        var resumes: Episode?
    }

    /// An incident with the figures needed to explain it.
    private struct Episode {
        var subject: Subject
        var incident: Incident
        var before: Averages?
        var totals: Totals
        /// Since when the condition has no longer been true, and what was used since then.
        var quiet: (since: Moment, totals: Totals)?
        var explainedAt: UInt64

        mutating func explain(at uptime: UInt64) {
            explainedAt = uptime
            let shares = totals.apps.values.map { app in
                Cause.Share(app: app.identity, before: before.map { $0.apps[app.identity.id] ?? 0 }, during: totals.use(app))
            }
            incident.cause = Explainer.cause(
                of: incident.kind, apps: shares,
                unattributed: .init(before: before?.unattributed, during: totals.unattributed), memoryTotal: totals.memoryTotal
            )
        }
    }

    private static let second: UInt64 = 1_000_000_000
    private static let mergeWindow = 120 * second

    private var last: Moment?
    private var ignoreUntil: UInt64 = 0
    private var baseline = Baseline()
    private var pending: [Subject: Pending] = [:]
    private var episodes: [Subject: Episode] = [:]
    /// Ended less than `mergeWindow` ago.
    private var recent: [(episode: Episode, ended: UInt64)] = []

    public init() {}

    public var ongoing: [Incident] {
        episodes.values.map(\.incident).sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
    }

    /// Called on every pass (every 2-5 s). uptime is nanoseconds of uptime that does NOT advance during sleep;
    /// activity.system.date is wall-clock time.
    public mutating func update(
        _ activity: Activity, uptime: UInt64, frontmostPID: Int32?, ignoredApps: Set<String>
    ) -> [Change] {
        let now = Moment(uptime: uptime, date: activity.system.date)
        defer { last = now }
        guard let last else {
            // Logging in is always busy.
            ignoreUntil = uptime + 120 * Self.second
            return []
        }
        let elapsed = Self.seconds(from: last.uptime, to: uptime)
        if now.date.timeIntervalSince(last.date) - elapsed > 30 {
            // The Mac slept. What came before says nothing about now.
            ignoreUntil = max(ignoreUntil, uptime + 60 * Self.second)
            return finish(at: last.date)
        }

        let pass = Pass(activity, now: now, seconds: elapsed)
        defer { baseline.add(pass) }
        guard uptime >= ignoreUntil else { return [] }
        recent.removeAll { uptime >= $0.ended + Self.mergeWindow }

        let front = frontmostPID.flatMap { pid in
            activity.apps.first { $0.members.contains { $0.id.pid == pid } }?.identity
        }
        var changes: [Change] = []
        // The processor goes first, because it can take over a background incident.
        for kind in [Incident.Kind.processor, .memory, .heat] {
            checkMac(kind, pass, front: front, &changes)
        }
        checkApps(pass, front: front, ignored: ignoredApps, &changes)
        return changes
    }

    /// Ends everything ongoing, for quitting or deleting history.
    public mutating func finish(at date: Date) -> [Change] {
        let now = Moment(uptime: last?.uptime ?? 0, date: date)
        var changes: [Change] = []
        for incident in ongoing {
            guard let subject = episodes.first(where: { $0.value.incident.id == incident.id })?.key else { continue }
            end(subject, now, &changes)
        }
        pending = [:]
        recent = []
        baseline = Baseline()
        return changes
    }

    // MARK: - Conditions

    private mutating func checkMac(_ kind: Incident.Kind, _ pass: Pass, front: AppIdentity?, _ changes: inout [Change]) {
        let subject = Subject.mac(kind)
        let system = pass.activity.system
        let isTrue: Bool, isOver: Bool
        switch kind {
        case .processor: (isTrue, isOver) = (system.cpu >= 0.85, system.cpu < 0.7)
        case .memory: (isTrue, isOver) = (system.pressure >= .warning, system.pressure == .normal)
        case .heat: (isTrue, isOver) = (system.thermal >= .serious, system.thermal <= .fair)
        case .background: return
        }

        if episodes[subject] != nil {
            follow(subject, isOver: isOver, endsAfter: kind == .processor ? 30 : 60, pass, nil, &changes)
            return
        }
        guard isTrue else {
            pending[subject] = nil
            return
        }
        if pending[subject] == nil { pending[subject] = makePending(subject, kind, pass) }
        pending[subject]?.totals.add(pass)
        if system.pressure < .critical {
            pending[subject]?.criticalSince = nil
        } else if pending[subject]?.criticalSince == nil {
            pending[subject]?.criticalSince = pass.now.uptime
        }

        guard let waiting = pending[subject] else { return }
        let isCritical = kind == .memory && waiting.criticalSince.map { Self.seconds(from: $0, to: pass.now.uptime) >= 5 } == true
        if isCritical || Self.seconds(from: waiting.since.uptime, to: pass.now.uptime) >= 30 {
            start(subject, kind, waiting, pass, front: front, &changes)
        }
    }

    private mutating func checkApps(_ pass: Pass, front: AppIdentity?, ignored: Set<String>, _ changes: inout [Change]) {
        var tracked = Set<Subject>()
        for case .app(let id) in pending.keys { tracked.insert(.app(id)) }
        for case .app(let id) in episodes.keys { tracked.insert(.app(id)) }

        for app in pass.activity.apps {
            let cores = app.cpu * Double(pass.activity.system.cores)
            // 0.09 of ten cores comes out just under 0.9.
            let isBusy = cores >= 0.9 - 1e-9
            // Nearly every app stops here, so this stays cheap.
            guard isBusy || !tracked.isEmpty else { continue }
            let subject = Subject.app(app.id)
            guard tracked.remove(subject) != nil || isBusy else { continue }

            let canBeReported = app.identity.id != AppIdentity.kernel.id && app.id != "system:WindowServer"
                && !ignored.contains(app.id) && !Self.isInFront(app.identity, front)
            if episodes[subject] != nil {
                if canBeReported {
                    follow(subject, isOver: cores < 0.5 - 1e-9, endsAfter: 60, pass, app, &changes)
                } else {
                    end(subject, pass.now, &changes)
                }
                continue
            }
            guard canBeReported, !isPartOfOverload(app.id) else {
                pending[subject] = nil
                continue
            }

            // Five minutes is long enough for a reading or two to dip, so the average has to stay up instead of each one.
            if pending[subject] != nil {
                add(app, cores: cores, to: subject, pass)
                if let waiting = pending[subject],
                   cores < 0.5 - 1e-9 || waiting.steadyUse < (0.9 - 1e-6) * waiting.totals.seconds {
                    pending[subject] = nil
                }
            }
            guard isBusy else { continue }
            if pending[subject] == nil {
                pending[subject] = makePending(subject, .background, pass)
                add(app, cores: cores, to: subject, pass)
            }
            if let waiting = pending[subject], Self.seconds(from: waiting.since.uptime, to: pass.now.uptime) >= 300 {
                start(subject, .background, waiting, pass, front: front, &changes)
            }
        }

        // Whatever is left has quit.
        for subject in tracked {
            pending[subject] = nil
            end(subject, pass.now, &changes)
        }
    }

    private mutating func add(_ app: AppUsage, cores: Double, to subject: Subject, _ pass: Pass) {
        pending[subject]?.totals.add(pass, only: app)
        pending[subject]?.steadyUse += min(cores, 1) * pass.seconds
    }

    /// True if the app is already named as overloading the processor, now or moments ago.
    private func isPartOfOverload(_ id: String) -> Bool {
        func names(_ episode: Episode) -> Bool { episode.incident.cause.named.contains { $0.id == id } }
        let overload = Subject.mac(.processor)
        return episodes[overload].map(names) == true
            || recent.contains { $0.episode.subject == overload && names($0.episode) }
    }

    /// In front, or a command running inside the app that is.
    private static func isInFront(_ app: AppIdentity, _ front: AppIdentity?) -> Bool {
        guard let front else { return false }
        return app.id == front.id || (app.kind == .command && app.host == front.name)
    }

    // MARK: - Starting, following and ending

    private func makePending(_ subject: Subject, _ kind: Incident.Kind, _ pass: Pass) -> Pending {
        Pending(
            since: pass.now, baseline: baseline, totals: Totals(isMemory: kind == .memory),
            resumes: recent.last { $0.episode.subject == subject }?.episode
        )
    }

    private mutating func start(
        _ subject: Subject, _ kind: Incident.Kind, _ waiting: Pending, _ pass: Pass, front: AppIdentity?, _ changes: inout [Change]
    ) {
        pending[subject] = nil
        if var episode = waiting.resumes {
            recent.removeAll { $0.episode.incident.id == episode.incident.id }
            episode.incident.end = nil
            episode.quiet = nil
            episode.totals.merge(waiting.totals)
            episode.explain(at: pass.now.uptime)
            episodes[subject] = episode
            changes.append(.updated(episode.incident))
            return
        }

        var episode = Episode(
            subject: subject, incident: Incident(kind: kind, start: waiting.since.date),
            before: waiting.baseline.averages(ofMemory: kind == .memory), totals: waiting.totals, explainedAt: pass.now.uptime
        )
        episode.explain(at: pass.now.uptime)
        let cause = episode.incident.cause
        let main = cause.verdict == .main ? cause.named.first : nil

        // A background app that goes on to overload the processor is still one incident.
        if kind == .processor, let main, let background = episodes.removeValue(forKey: .app(main.id)) {
            episode.incident.id = background.incident.id
            episode.incident.start = background.incident.start
            episode.before = background.before
            episode.explain(at: pass.now.uptime)
            episodes[subject] = episode
            changes.append(.updated(episode.incident))
            return
        }
        episodes[subject] = episode
        let isInFront = kind != .background && main.map { Self.isInFront($0, front) } == true
        changes.append(.started(episode.incident, causedByFrontmost: isInFront))
    }

    private mutating func follow(
        _ subject: Subject, isOver: Bool, endsAfter hold: Double, _ pass: Pass, _ app: AppUsage?, _ changes: inout [Change]
    ) {
        if isOver {
            // Kept apart, so winding down doesn't water down the figures.
            if episodes[subject]?.quiet == nil {
                episodes[subject]?.quiet = (pass.now, Totals(isMemory: subject == .mac(.memory)))
            }
            episodes[subject]?.quiet?.totals.add(pass, only: app)
            if let since = episodes[subject]?.quiet?.since, Self.seconds(from: since.uptime, to: pass.now.uptime) >= hold {
                end(subject, pass.now, &changes)
            }
            return
        }
        if let quiet = episodes[subject]?.quiet {
            episodes[subject]?.totals.merge(quiet.totals)
            episodes[subject]?.quiet = nil
        }
        episodes[subject]?.totals.add(pass, only: app)

        guard let episode = episodes[subject], Self.seconds(from: episode.explainedAt, to: pass.now.uptime) >= 10 else { return }
        let old = episode.incident.cause
        episodes[subject]?.explain(at: pass.now.uptime)
        guard let incident = episodes[subject]?.incident else { return }
        // Two apps trading places isn't news.
        if incident.cause.verdict != old.verdict || Set(incident.cause.named.map(\.id)) != Set(old.named.map(\.id)) {
            changes.append(.updated(incident))
        }
    }

    private mutating func end(_ subject: Subject, _ now: Moment, _ changes: inout [Change]) {
        guard var episode = episodes.removeValue(forKey: subject) else { return }
        let ended = episode.quiet?.since ?? now
        episode.explain(at: now.uptime)
        // The clock can be set back in the meantime.
        episode.incident.end = max(episode.incident.start, ended.date)
        changes.append(.ended(episode.incident))
        if now.uptime < ended.uptime + Self.mergeWindow { recent.append((episode, ended.uptime)) }
    }

    private static func seconds(from start: UInt64, to end: UInt64) -> Double {
        end > start ? Double(end - start) / 1e9 : 0
    }

    // MARK: - Figures

    /// One set of readings, with sums that several checks need.
    private struct Pass {
        var activity: Activity
        var now: Moment
        /// How much time the readings cover.
        var seconds: Double
        /// What all apps use together, not counting the kernel.
        var appsCPU = 0.0
        var appsMemory = 0.0

        init(_ activity: Activity, now: Moment, seconds: Double) {
            self.activity = activity
            self.now = now
            self.seconds = seconds
            for app in activity.apps where app.identity.id != AppIdentity.kernel.id {
                appsCPU += app.cpu
                appsMemory += Double(app.memory)
            }
        }
    }

    private struct Averages {
        var apps: [String: Double]
        var unattributed: Double
    }

    /// What apps used since a condition became true: processor time, or the most memory.
    private struct Totals {
        struct App {
            var identity: AppIdentity
            var amount: Double
        }

        let isMemory: Bool
        private(set) var seconds = 0.0
        private(set) var memoryTotal: UInt64 = 0
        /// Seconds times use, for the whole Mac and for the apps together.
        private var system = 0.0
        private var attributed = 0.0
        private(set) var apps: [String: App] = [:]

        init(isMemory: Bool) { self.isMemory = isMemory }

        mutating func add(_ pass: Pass, only: AppUsage? = nil) {
            seconds += pass.seconds
            memoryTotal = pass.activity.system.memoryTotal
            system += pass.seconds * (isMemory ? Double(pass.activity.system.memoryUsed) : pass.activity.system.cpu)
            attributed += pass.seconds * (isMemory ? pass.appsMemory : pass.appsCPU)
            if let only {
                add(only, seconds: pass.seconds)
            } else {
                for app in pass.activity.apps { add(app, seconds: pass.seconds) }
            }
        }

        private mutating func add(_ app: AppUsage, seconds: Double) {
            guard isMemory ? !Baseline.isNegligible(memory: app.memory) : !Baseline.isNegligible(cpu: app.cpu),
                  app.id != AppIdentity.kernel.id else { return }
            add(app.identity, isMemory ? Double(app.memory) : app.cpu * seconds)
        }

        private mutating func add(_ identity: AppIdentity, _ amount: Double) {
            if let index = apps.index(forKey: identity.id) {
                let old = apps.values[index].amount
                apps.values[index].amount = isMemory ? max(old, amount) : old + amount
            } else {
                apps[identity.id] = App(identity: identity, amount: amount)
            }
        }

        mutating func merge(_ other: Totals) {
            memoryTotal = other.memoryTotal
            seconds += other.seconds
            system += other.system
            attributed += other.attributed
            for app in other.apps.values { add(app.identity, app.amount) }
        }

        /// Compared over the whole period rather than per pass, because `ps` figures arrive late and even out.
        var unattributed: Double { seconds > 0 ? max(0, system - attributed) / seconds : 0 }

        func use(_ app: App) -> Double { isMemory ? app.amount : seconds > 0 ? app.amount / seconds : 0 }
    }

    /// The last ten minutes, in half-minute buckets.
    private struct Baseline {
        private struct Bucket {
            var since: UInt64
            var seconds = 0.0
            var unusedByApps = (cpu: 0.0, memory: 0.0)
            var apps: [String: (cpu: Double, memory: Double)] = [:]

            mutating func add(_ app: AppUsage, seconds: Double) {
                let old = apps[app.id] ?? (0, 0)
                apps[app.id] = (old.cpu + app.cpu * seconds, old.memory + Double(app.memory) * seconds)
            }
        }

        private var buckets: [Bucket] = []

        /// Too little to matter in an explanation, and most of what runs.
        static func isNegligible(cpu: Double) -> Bool { cpu < 0.0005 }
        static func isNegligible(memory: UInt64) -> Bool { memory < 10 << 20 }

        mutating func add(_ pass: Pass) {
            let uptime = pass.now.uptime
            if buckets.last.map({ uptime >= $0.since + 30 * second }) ?? true { buckets.append(Bucket(since: uptime)) }
            buckets.removeAll { uptime >= $0.since + 600 * second }
            let index = buckets.count - 1
            
            let system = pass.activity.system
            buckets[index].seconds += pass.seconds
            buckets[index].unusedByApps.cpu += (system.cpu - pass.appsCPU) * pass.seconds
            buckets[index].unusedByApps.memory += (Double(system.memoryUsed) - pass.appsMemory) * pass.seconds
            for app in pass.activity.apps where !Self.isNegligible(cpu: app.cpu) || !Self.isNegligible(memory: app.memory) {
                buckets[index].add(app, seconds: pass.seconds)
            }
        }

        /// Nil with less than a minute to go on.
        func averages(ofMemory isMemory: Bool) -> Averages? {
            let seconds = buckets.reduce(0) { $0 + $1.seconds }
            guard seconds >= 60 - 1e-6 else { return nil }
            var apps: [String: Double] = [:]
            var unattributed = 0.0
            for bucket in buckets {
                unattributed += isMemory ? bucket.unusedByApps.memory : bucket.unusedByApps.cpu
                for (id, use) in bucket.apps { apps[id, default: 0] += (isMemory ? use.memory : use.cpu) / seconds }
            }
            return Averages(apps: apps, unattributed: max(0, unattributed) / seconds)
        }
    }
}
