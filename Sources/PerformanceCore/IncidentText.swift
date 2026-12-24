import Foundation

/// Incidents in plain words. Everything here has to read right both during an incident and afterwards.
extension Incident {
    public var title: String {
        switch kind {
        case .processor: "Processor overloaded"
        case .background: "Busy in the background"
        case .memory: "Short on memory"
        case .heat: "Slowed by heat"
        }
    }

    /// One plain sentence naming the cause, or saying that there wasn't a single one.
    public var causeText: String {
        let names = cause.named.map(Self.name)
        switch cause.verdict {
        case .system:
            return "Mostly macOS itself. We can't see further detail."
        case .main where !names.isEmpty:
            return "Main cause: \(names[0])"
        case .several where names.count == 1:
            // A fifth to a half of the total. "Mostly" would claim too much.
            return "Partly \(names[0]). The rest \(isOngoing ? "is" : "was") spread over many apps."
        case .several where !names.isEmpty:
            return "Mostly \(names.dropLast().joined(separator: ", ")) and \(names[names.count - 1])"
        case .main, .several, .unclear:
            return "No single cause. \(unclearDetail)"
        }
    }

    private var unclearDetail: String {
        switch kind {
        case .memory:
            return "Many apps \(isOngoing ? "are" : "were") using memory at once."
        case .heat where cause.apps.reduce(0, { $0 + $1.during }) < 0.1:
            return "No app \(isOngoing ? "is" : "was") working hard."
        case .processor, .background, .heat:
            return "Many apps \(isOngoing ? "are" : "were") busy at once."
        }
    }

    /// The figures behind the named apps, or nil if none are named.
    public var evidenceText: String? {
        let sentences = cause.apps.prefix(cause.count).map(evidence)
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }

    private func evidence(_ share: Cause.Share) -> String {
        let name = Self.name(share.app)
        if kind == .memory {
            let most = Self.memory(share.during)
            guard let before = share.before else {
                return "\(name) \(isOngoing ? "has used" : "used") up to \(most)."
            }
            if share.during < before * 1.1 { return "\(name) was already using \(Self.memory(before))." }
            return "\(name) grew from \(before < 50 * 1_048_576 ? "almost nothing" : Self.memory(before)) to \(most)."
        }
        let during = Self.percent(share.during)
        // Heat builds up slowly, so what came just before isn't a useful comparison.
        guard kind != .heat, let before = share.before else {
            return "\(name) \(isOngoing ? "is using" : "used") \(during) of the processor on average."
        }
        if share.during < before * 1.25 { return "\(name) was already using \(Self.percent(before)) of the processor." }
        return "\(name) went from \(Self.percent(before)) to \(during) of the processor."
    }

    /// Plain text for the clipboard: title, when, how long, cause, evidence lines.
    public func report(now: Date = Date()) -> String {
        var lines = [title]
        let from = start.formatted(date: .abbreviated, time: .shortened)
        let length = Self.duration(duration(until: now))
        if let end {
            let isSameDay = Calendar.current.isDate(start, inSameDayAs: end)
            lines.append("\(from) to \(end.formatted(date: isSameDay ? .omitted : .abbreviated, time: .shortened)) (\(length))")
        } else {
            lines.append("Since \(from) (\(length) so far)")
        }
        lines.append(causeText)
        if let evidenceText { lines.append(evidenceText) }
        if !cause.apps.isEmpty {
            lines += ["", kind == .memory ? "Memory used by app:" : "Processor use by app:"]
            lines += cause.apps.map { share in
                let format = kind == .memory ? Self.memory : Self.percent
                let before = share.before.map { "\(format($0)) before, " } ?? ""
                return "- \(Self.name(share.app)): \(before)\(format(share.during)) \(kind == .memory ? "at most" : "on average")"
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Formatting

    /// Commands are only recognisable together with where they run.
    private static func name(_ app: AppIdentity) -> String {
        guard app.kind == .command, let host = app.host else { return app.name }
        return "\(app.name) (in \(host))"
    }

    private static func percent(_ share: Double) -> String {
        share < 0.01 ? "under 1%" : "\(Int((share * 100).rounded()))%"
    }

    private static func memory(_ bytes: Double) -> String {
        let megabytes = bytes / 1_048_576
        if megabytes < 1 { return "under 1 MB" }
        return megabytes < 1000 ? String(format: "%.0f MB", megabytes)
            : String(format: "%.1f GB", megabytes / 1024).replacing(".0 GB", with: " GB")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        func count(_ number: Int, _ unit: String) -> String { "\(number) \(unit)\(number == 1 ? "" : "s")" }
        if seconds < 59.5 { return count(Int(seconds.rounded()), "second") }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return count(minutes, "minute") }
        let rest = minutes % 60
        return count(minutes / 60, "hour") + (rest == 0 ? "" : " " + count(rest, "minute"))
    }
}
