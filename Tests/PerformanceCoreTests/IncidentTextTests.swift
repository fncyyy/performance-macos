import Foundation
import Testing
@testable import PerformanceCore

@Suite struct IncidentTextTests {
    private let gigabyte = 1_073_741_824.0
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func share(_ name: String, _ before: Double?, _ during: Double, host: String? = nil) -> Cause.Share {
        Cause.Share(app: AppIdentity(id: name, name: name, kind: host == nil ? .app : .command, host: host), before: before, during: during)
    }

    private func incident(
        _ verdict: Cause.Verdict, _ count: Int = 0, _ apps: [Cause.Share] = [], kind: Incident.Kind = .processor, ongoing: Bool = false
    ) -> Incident {
        Incident(kind: kind, start: start, end: ongoing ? nil : start + 420, cause: Cause(verdict: verdict, count: count, apps: apps))
    }

    @Test func titles() {
        #expect(Incident.Kind.allCases.map { incident(.unclear, kind: $0).title } == [
            "Processor overloaded", "Busy in the background", "Short on memory", "Slowed by heat",
        ])
    }

    @Test func causes() {
        let apps = [share("Docker", 0, 0.4), share("Google Chrome", 0, 0.3), share("Xcode", 0, 0.2)]
        #expect(incident(.main, 1, apps).causeText == "Main cause: Docker")
        #expect(incident(.several, 2, apps).causeText == "Mostly Docker and Google Chrome")
        #expect(incident(.several, 3, apps).causeText == "Mostly Docker, Google Chrome and Xcode")
        #expect(incident(.several, 1, apps).causeText == "Partly Docker. The rest was spread over many apps.")
        #expect(incident(.system).causeText == "Mostly macOS itself. We can't see further detail.")
        #expect(incident(.main, 1, [share("swift", 0, 1, host: "Terminal")]).causeText == "Main cause: swift (in Terminal)")
    }

    @Test func unclearFollowsKindAndTense() {
        #expect(incident(.unclear).causeText == "No single cause. Many apps were busy at once.")
        #expect(incident(.unclear, ongoing: true).causeText == "No single cause. Many apps are busy at once.")
        #expect(incident(.unclear, kind: .memory).causeText == "No single cause. Many apps were using memory at once.")
        #expect(incident(.unclear, 0, [share("a", 0, 0.02)], kind: .heat).causeText == "No single cause. No app was working hard.")
        #expect(incident(.unclear, 0, [share("a", 0, 0.12)], kind: .heat).causeText == "No single cause. Many apps were busy at once.")
        // Damaged history shouldn't crash.
        #expect(incident(.main, 1).causeText == "No single cause. Many apps were busy at once.")
    }

    @Test func processorEvidence() {
        #expect(incident(.main, 1, [share("Xcode", 0.04, 0.62)]).evidenceText == "Xcode went from 4% to 62% of the processor.")
        #expect(incident(.main, 1, [share("Xcode", 0, 0.62)]).evidenceText == "Xcode went from under 1% to 62% of the processor.")
        #expect(incident(.main, 1, [share("Xcode", nil, 0.62)]).evidenceText == "Xcode used 62% of the processor on average.")
        #expect(incident(.main, 1, [share("Xcode", nil, 0.62)], ongoing: true).evidenceText == "Xcode is using 62% of the processor on average.")
        #expect(incident(.main, 1, [share("Xcode", 0.1, 0.62)], kind: .heat).evidenceText == "Xcode used 62% of the processor on average.")
        #expect(incident(.several, 2, [share("HandBrake", 0.55, 0.54), share("Xcode", 0, 0.35), share("Mail", 0, 0.01)]).evidenceText
            == "HandBrake was already using 55% of the processor. Xcode went from under 1% to 35% of the processor.")
        #expect(incident(.unclear, 0, [share("Xcode", 0, 0.1)]).evidenceText == nil)
        #expect(incident(.system).evidenceText == nil)
    }

    @Test func memoryEvidence() {
        func text(_ before: Double?, _ during: Double, ongoing: Bool = false) -> String? {
            incident(.main, 1, [share("Google Chrome", before.map { $0 * gigabyte }, during * gigabyte)], kind: .memory, ongoing: ongoing).evidenceText
        }
        #expect(text(3.1, 7.8) == "Google Chrome grew from 3.1 GB to 7.8 GB.")
        #expect(text(0, 0.5) == "Google Chrome grew from almost nothing to 512 MB.")
        #expect(text(7.5, 7.8) == "Google Chrome was already using 7.5 GB.")
        #expect(text(nil, 4) == "Google Chrome used up to 4 GB.")
        #expect(text(nil, 4, ongoing: true) == "Google Chrome has used up to 4 GB.")
    }

    @Test func reportHasEverything() {
        let apps = [share("Google Chrome", 3.1 * gigabyte, 7.8 * gigabyte), share("Docker", 2 * gigabyte, 2.5 * gigabyte)]
        let lines = incident(.main, 1, apps, kind: .memory).report().components(separatedBy: "\n")
        #expect(lines.first == "Short on memory")
        #expect(lines[1].hasSuffix("(7 minutes)"))
        #expect(Array(lines[2...]) == [
            "Main cause: Google Chrome", "Google Chrome grew from 3.1 GB to 7.8 GB.", "",
            "Memory used by app:", "- Google Chrome: 3.1 GB before, 7.8 GB at most", "- Docker: 2 GB before, 2.5 GB at most",
        ])
    }

    @Test func reportWhileOngoing() {
        let report = incident(.main, 1, [share("Xcode", nil, 0.62)], ongoing: true).report(now: start + 45)
        #expect(report.contains("\nSince "))
        #expect(report.contains("(45 seconds so far)"))
        #expect(report.hasSuffix("- Xcode: 62% on average"))
    }

    @Test func durations() {
        #expect([1, 59, 59.7, 90, 3599, 3660, 7200].map(Incident.duration) == [
            "1 second", "59 seconds", "1 minute", "2 minutes", "1 hour", "1 hour 1 minute", "2 hours",
        ])
    }
}
