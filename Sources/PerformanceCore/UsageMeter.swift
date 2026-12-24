import Foundation

/// CPU used by one process since the previous pass.
public struct ProcessUsage: Sendable, Equatable {
    /// Cores in use. 1.0 is one core fully busy.
    public var cores: Double
    /// CPU time added since the previous pass, in nanoseconds.
    public var added: UInt64

    public init(cores: Double, added: UInt64) {
        self.cores = cores
        self.added = added
    }
}

/// Turns running CPU totals into current use.
///
/// Compilers and scripts often start and exit between two passes, so they are never
/// seen directly. macOS adds their CPU time to the parent when they exit, and this
/// type counts that. When the child *was* seen, its time has been counted once
/// already and is subtracted, so nothing is counted twice.
public struct UsageMeter: Sendable {
    private struct Last {
        var reading: ProcessReading
        var usage: ProcessUsage
    }

    private struct Credit {
        var time: UInt64
        var passesLeft: Int
    }

    private var last: [ProcessKey: Last] = [:]
    private var previousPass: [ProcessReading.Source: UInt64] = [:]
    private var credits: [Int32: Credit] = [:]

    public init() {}

    public mutating func update(_ readings: [ProcessReading]) -> [ProcessKey: ProcessUsage] {
        let isFirstPass = last.isEmpty
        let present = Set(readings.map(\.key))
        for (key, old) in last where !present.contains(key) {
            // The parent is about to be, or has just been, handed this time by macOS.
            let counted = old.reading.cpuTime + old.reading.childCPUTime
            credits[old.reading.parent, default: Credit(time: 0, passesLeft: 0)].time += counted
            credits[old.reading.parent]?.passesLeft = 10
        }

        var next: [ProcessKey: Last] = [:]
        next.reserveCapacity(readings.count)
        var newestPass = previousPass
        for reading in readings {
            newestPass[reading.source] = max(newestPass[reading.source] ?? 0, reading.measuredAt)
            next[reading.key] = Last(reading: reading, usage: usage(for: reading, isFirstPass: isFirstPass))
        }

        previousPass = newestPass
        last = next
        credits = credits.compactMapValues { credit in
            guard credit.passesLeft > 1, credit.time > 0 else { return nil }
            return Credit(time: credit.time, passesLeft: credit.passesLeft - 1)
        }
        return next.mapValues(\.usage)
    }

    private mutating func usage(for reading: ProcessReading, isFirstPass: Bool) -> ProcessUsage {
        let none = ProcessUsage(cores: 0, added: 0)
        guard reading.measuredAt > 0 else { return none }

        guard let old = last[reading.key], old.reading.measuredAt > 0, old.reading.source == reading.source else {
            // New since the last pass, so everything it has used is recent.
            guard !isFirstPass, last[reading.key] == nil,
                  let previous = previousPass[reading.source], previous > 0, reading.measuredAt > previous,
                  startedAfterPreviousPass(reading, previous: previous)
            else { return none }
            let added = reading.cpuTime + reading.childCPUTime
            return ProcessUsage(cores: Double(added) / Double(reading.measuredAt - previous), added: added)
        }

        // `ps` runs less often. Between runs, keep the last known rate and add nothing.
        guard reading.measuredAt > old.reading.measuredAt else {
            return ProcessUsage(cores: old.usage.cores, added: 0)
        }

        let own = reading.cpuTime > old.reading.cpuTime ? reading.cpuTime - old.reading.cpuTime : 0
        var children = reading.childCPUTime > old.reading.childCPUTime
            ? reading.childCPUTime - old.reading.childCPUTime : 0
        if children > 0, let credit = credits[reading.key.pid] {
            let alreadyCounted = min(children, credit.time)
            children -= alreadyCounted
            credits[reading.key.pid]?.time -= alreadyCounted
        }
        let added = own + children
        return ProcessUsage(cores: Double(added) / Double(reading.measuredAt - old.reading.measuredAt), added: added)
    }

    /// Guards against a long-running process that only just became readable: its
    /// lifetime total must not appear as a sudden burst.
    private func startedAfterPreviousPass(_ reading: ProcessReading, previous: UInt64) -> Bool {
        guard let age = reading.age else { return true }
        // A second of slack, because start times and uptime come from different clocks.
        return age <= reading.measuredAt - previous + 1_000_000_000
    }
}
