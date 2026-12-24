/// Works out which app, if any, was behind an incident.
///
/// Never guesses: when the figures don't point at anyone, the answer is that there's no single cause.
public enum Explainer {
    /// Use that no process accounts for, in the same unit as the apps' shares.
    public struct Unattributed: Sendable, Equatable {
        /// Nil if there was no recording to compare with.
        public var before: Double?
        public var during: Double

        public init(before: Double?, during: Double) {
            self.before = before
            self.during = during
        }
    }

    /// Shares come from adding up many readings, so an exact half can land a hair below 0.5.
    private static let rounding = 1e-9

    /// - Parameters:
    ///   - apps: what each app used. For background incidents, the app in question comes first.
    ///   - memoryTotal: the Mac's memory in bytes. Only matters for memory incidents.
    public static func cause(
        of kind: Incident.Kind, apps: [Cause.Share], unattributed: Unattributed, memoryTotal: UInt64
    ) -> Cause {
        if kind == .background {
            return apps.isEmpty ? Cause(verdict: .unclear) : Cause(verdict: .main, count: 1, apps: Array(apps.prefix(5)))
        }
        let apps = apps.filter { $0.app.id != AppIdentity.kernel.id }
        let use = apps.reduce(unattributed.during) { $0 + $1.during }

        // Normally the cause is whoever added the most.
        var ranked: [(share: Cause.Share, part: Double)] = []
        var total = 0.0
        var unknown = 0.0
        var comparesIncrease = false
        if kind != .heat, let before = unattributed.before, apps.allSatisfy({ $0.before != nil }) {
            ranked = apps.map { ($0, max(0, $0.during - ($0.before ?? 0))) }
            unknown = max(0, unattributed.during - before)
            total = ranked.reduce(unknown) { $0 + $1.part }
            // When little was added, the small changes in it are noise and what matters is who uses the most.
            comparesIncrease = total + rounding >= 0.1 * (kind == .memory ? Double(memoryTotal) : 1) && total > 0
        }
        if !comparesIncrease {
            ranked = apps.map { ($0, $0.during) }
            unknown = unattributed.during
            total = use
        }
        ranked.sort { ($0.part, $0.share.during, $1.share.app.id) > ($1.part, $1.share.during, $0.share.app.id) }
        let evidence = evidence(ranked, of: total)

        // A Mac can also get hot from the sun or a charger. Naming the app that used 2% would be a guess.
        if total <= 0 || (kind == .heat && use < 0.1) { return Cause(verdict: .unclear, apps: evidence) }
        if unknown / total > 0.4 + rounding { return Cause(verdict: .system, apps: evidence) }

        var named: [Cause.Share]
        if let first = ranked.first, first.part / total >= 0.5 - rounding {
            named = [first.share]
        } else {
            named = ranked.prefix { $0.part / total >= 0.2 - rounding }.map(\.share)
            // Four or more equal parts is many apps at once. Naming three would hide the others.
            if named.count > 3 { named = [] }
        }
        // An app that was already using half of everything counts, even if it added little.
        if comparesIncrease, let busy = apps.first(where: { $0.during / use >= 0.5 - rounding }),
           !named.contains(where: { $0.app.id == busy.app.id }) {
            named = [busy] + named.prefix(2)
        }

        guard !named.isEmpty else { return Cause(verdict: .unclear, apps: evidence) }
        let rest = evidence.filter { share in !named.contains { $0.app.id == share.app.id } }
        return Cause(
            verdict: named.count == 1 && isMain(named[0], ranked: ranked, total: total, use: use) ? .main : .several,
            count: named.count, apps: Array((named + rest).prefix(5))
        )
    }

    private static func isMain(
        _ share: Cause.Share, ranked: [(share: Cause.Share, part: Double)], total: Double, use: Double
    ) -> Bool {
        let part = ranked.first { $0.share.app.id == share.app.id }?.part ?? 0
        return part / total >= 0.5 - rounding || share.during / use >= 0.5 - rounding
    }

    /// The five most responsible, leaving out those that hardly took part.
    private static func evidence(_ ranked: [(share: Cause.Share, part: Double)], of total: Double) -> [Cause.Share] {
        guard total > 0 else { return [] }
        return ranked.filter { $0.part / total >= 0.01 }.prefix(5).map(\.share)
    }
}
