import Foundation
import Observation
import PerformanceCore

/// What the History screen shows. Loads only when asked to, or when the range or selection changes.
@MainActor @Observable
final class HistoryModel {
    enum Range: String, CaseIterable {
        case day = "24 Hours", week = "7 Days", month = "30 Days"

        var seconds: TimeInterval {
            switch self {
            case .day: 86_400
            case .week: 7 * 86_400
            case .month: 30 * 86_400
            }
        }
    }

    /// One corner of the line on the graph. Samples with the same `part` are joined.
    struct Sample: Identifiable, Equatable {
        var id: Int
        var part: Int
        var date: Date
        var cpu: Double
    }

    static let maximumPoints = 300

    var range = Range.day {
        didSet {
            guard range != oldValue else { return }
            selectedPeriod = nil
            Task { await reload() }
        }
    }

    var selectedIncident: Incident.ID? {
        didSet {
            guard selectedIncident != oldValue else { return }
            copiedIncident = nil
            if selectedIncident != nil { selectedPeriod = nil }
        }
    }

    /// Dragged on the graph.
    var selectedPeriod: ClosedRange<Date>? {
        didSet {
            guard selectedPeriod != oldValue else { return }
            if selectedPeriod != nil { selectedIncident = nil }
            // A drag changes this many times a second, so wait for it to settle.
            loadApps(after: .milliseconds(selectedPeriod == nil ? 0 : 150))
        }
    }

    private(set) var incidents: [Incident] = []
    private(set) var points: [HistoryPoint] = []
    /// For the selected period, or the whole range if there is none.
    private(set) var apps: [AppHistory] = []

    /// `points`, ready to draw.
    private(set) var samples: [Sample] = []
    /// What the graph spans. It ends at the time of the last load.
    private(set) var domain: ClosedRange<Date>
    /// The range that `domain` belongs to. Behind `range` for a moment after that changes.
    private(set) var loadedRange = Range.day
    private(set) var hasLoaded = false
    /// The incident whose report was just copied, so the button can say so.
    var copiedIncident: Incident.ID?

    @ObservationIgnored private let source: any HistorySource
    @ObservationIgnored private let currentDate: () -> Date
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var loadingApps: Task<Void, Never>?
    @ObservationIgnored private var showing: Task<Void, Never>?

    init(source: any HistorySource, now: @escaping () -> Date = Date.init) {
        self.source = source
        currentDate = now
        let date = now()
        domain = date.addingTimeInterval(-Range.day.seconds)...date
    }

    /// The time of the last load, which everything on screen is relative to.
    var now: Date { domain.upperBound }
    var incident: Incident? { incidents.first { $0.id == selectedIncident } }
    var isEmpty: Bool { points.isEmpty && incidents.isEmpty }

    func reload() async {
        loading?.cancel()
        let task = Task { await load() }
        loading = task
        await task.value
    }

    /// Selects an incident, changing the range if it's too long ago for the current one.
    func show(_ id: Incident.ID) {
        showing?.cancel()
        showing = Task {
            let now = currentDate()
            let recent = await source.incidents(since: now.addingTimeInterval(-Range.month.seconds))
            guard !Task.isCancelled, let incident = recent.first(where: { $0.id == id }) else { return }
            let range = Self.range(for: incident.start, now: now, current: range)
            if range == self.range { await reload() } else { self.range = range }
            guard !Task.isCancelled else { return }
            selectedIncident = id
        }
    }

    func clearSelection() {
        selectedIncident = nil
        selectedPeriod = nil
    }

    private func load() async {
        let range = range
        let end = currentDate()
        let start = end.addingTimeInterval(-range.seconds)
        async let newPoints = source.points(from: start, to: end, maximum: Self.maximumPoints)
        async let newIncidents = source.incidents(since: start)
        let (points, incidents) = await (newPoints, newIncidents)
        guard !Task.isCancelled else { return }

        domain = start...end
        loadedRange = range
        if points != self.points { self.points = points }
        samples = Self.samples(from: points, step: range.seconds / Double(Self.maximumPoints), until: end)
        if incidents != self.incidents { self.incidents = incidents }
        if let selectedIncident, !incidents.contains(where: { $0.id == selectedIncident }) { self.selectedIncident = nil }
        if let selectedPeriod, !selectedPeriod.overlaps(domain) { self.selectedPeriod = nil }
        loadApps()
        await loadingApps?.value
        guard !Task.isCancelled else { return }
        hasLoaded = true
    }

    private func loadApps(after delay: Duration = .zero) {
        loadingApps?.cancel()
        let period = selectedPeriod ?? domain
        loadingApps = Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            let apps = await source.apps(from: period.lowerBound, to: period.upperBound, limit: 10)
            guard !Task.isCancelled, apps != self.apps else { return }
            self.apps = apps
        }
    }

    // MARK: - Logic

    /// The current range if it reaches back far enough, otherwise the shortest that does.
    nonisolated static func range(for date: Date, now: Date, current: Range) -> Range {
        let age = now.timeIntervalSince(date)
        return age <= current.seconds ? current : Range.allCases.first { age <= $0.seconds } ?? .month
    }

    /// Splits points wherever nothing was recorded, so the line stops instead of bridging the gap.
    ///
    /// Each point stands for a period, so it's drawn in the middle of it, and every part gets an extra
    /// corner where its first period starts and where its last one ends.
    nonisolated static func samples(from points: [HistoryPoint], step: TimeInterval, until end: Date) -> [Sample] {
        guard let first = points.first else { return [] }
        // The source may round its periods up, to whole minutes for example.
        let distances = zip(points.dropFirst(), points).map { $0.date.timeIntervalSince($1.date) }.sorted()
        let typical = distances.isEmpty ? step : distances[distances.count / 2]
        let length = typical > step && typical < step * 3 ? typical : step

        var samples: [Sample] = []
        func add(_ date: Date, _ cpu: Double, part: Int) {
            samples.append(Sample(id: samples.count, part: part, date: date, cpu: min(1, max(0, cpu))))
        }
        var part = 0
        var last = first
        add(first.date, first.cpu, part: part)
        for point in points {
            if point.date.timeIntervalSince(last.date) > length * 1.9 {
                add(last.date.addingTimeInterval(length), last.cpu, part: part)
                part += 1
                add(point.date, point.cpu, part: part)
            }
            add(min(end, point.date.addingTimeInterval(length / 2)), point.cpu, part: part)
            last = point
        }
        add(min(end, last.date.addingTimeInterval(length)), last.cpu, part: part)
        return samples
    }

    /// The stretches with nothing recorded, including before the first and after the last sample.
    nonisolated static func gaps(in samples: [Sample], domain: ClosedRange<Date>) -> [ClosedRange<Date>] {
        guard let first = samples.first, let last = samples.last else { return [] }
        var gaps: [ClosedRange<Date>] = []
        if first.date > domain.lowerBound { gaps.append(domain.lowerBound...first.date) }
        for (next, previous) in zip(samples.dropFirst(), samples) where next.part != previous.part && next.date > previous.date {
            gaps.append(previous.date...next.date)
        }
        if last.date < domain.upperBound { gaps.append(last.date...domain.upperBound) }
        return gaps
    }

    /// Newest day first, keeping the order within each day.
    nonisolated static func days(_ incidents: [Incident], calendar: Calendar = .current) -> [(day: Date, incidents: [Incident])] {
        Dictionary(grouping: incidents) { calendar.startOfDay(for: $0.start) }
            .sorted { $0.key > $1.key }
            .map { (day: $0.key, incidents: $0.value) }
    }
}
