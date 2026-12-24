import Foundation
import PerformanceCore
import Testing
@testable import PerformanceApp

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }

private struct Source: HistorySource {
    var all: [Incident] = []
    func points(from: Date, to: Date, maximum: Int) async -> [HistoryPoint] { [] }
    func apps(from: Date, to: Date, limit: Int) async -> [AppHistory] { [] }
    func incidents(since: Date) async -> [Incident] { all.filter { ($0.end ?? now) > since } }
}

@Suite struct HistoryModelTests {
    @Test func rangeReachesBackFarEnough() {
        #expect(HistoryModel.range(for: ago(3600), now: now, current: .day) == .day)
        #expect(HistoryModel.range(for: ago(3 * 86_400), now: now, current: .day) == .week)
        #expect(HistoryModel.range(for: ago(20 * 86_400), now: now, current: .day) == .month)
        // Never narrower than what the user chose.
        #expect(HistoryModel.range(for: ago(3600), now: now, current: .month) == .month)
    }

    @Test func nothingRecordedLeavesAGap() {
        let minutes = [600, 540, 480, 120, 60].map { HistoryPoint(date: ago($0), cpu: 0.5, cpuPeak: 0.5, memory: 0.5) }
        let samples = HistoryModel.samples(from: minutes, step: 60, until: now)
        #expect(Set(samples.map(\.part)) == [0, 1])
        #expect(HistoryModel.gaps(in: samples, domain: ago(600)...now) == [ago(420)...ago(120)])
        #expect(HistoryModel.gaps(in: samples, domain: ago(900)...now).first == ago(900)...ago(600))
    }

    @Test @MainActor func showingAnOldIncidentWidensTheRange() async throws {
        let incident = Incident(kind: .memory, start: ago(5 * 86_400), end: ago(5 * 86_400 - 300))
        let model = HistoryModel(source: Source(all: [incident]), now: { now })
        await model.reload()
        #expect(model.incidents.isEmpty)
        model.show(incident.id)
        for _ in 0..<200 where model.incident == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(model.range == .week)
        #expect(model.incident == incident)
    }

    @Test @MainActor func selectingAnIncidentAndAPeriodExcludeEachOther() {
        let model = HistoryModel(source: Source(), now: { now })
        model.selectedPeriod = ago(600)...ago(300)
        model.selectedIncident = UUID()
        #expect(model.selectedPeriod == nil)
        model.selectedPeriod = ago(600)...ago(300)
        #expect(model.selectedIncident == nil)
    }

    @Test func shortIncidentsStayVisibleInsideTheGraph() {
        let month = ago(30 * 86_400)...now
        let span = TimelineLayout.span(ago(60), now, in: month, width: 600, minimum: 3)
        #expect(span.width == 3)
        #expect(span.x + span.width <= 600)
    }

    @Test func demoHistoryIsRepeatable() async {
        let a = DemoHistory(now: now), b = DemoHistory(now: now)
        #expect(await a.points(from: ago(86_400), to: now, maximum: 300) == b.points(from: ago(86_400), to: now, maximum: 300))
        #expect(a.recorded(since: ago(86_400)).allSatisfy { !$0.isOngoing })
    }
}
