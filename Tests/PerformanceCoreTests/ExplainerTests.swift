import Testing
@testable import PerformanceCore

@Suite struct ExplainerTests {
    private func share(_ name: String, _ before: Double?, _ during: Double) -> Cause.Share {
        Cause.Share(app: AppIdentity(id: name, name: name, kind: .app), before: before, during: during)
    }

    private func explain(
        _ apps: [Cause.Share], of kind: Incident.Kind = .processor, unknown: (Double?, Double) = (0, 0)
    ) -> Cause {
        Explainer.cause(of: kind, apps: apps, unattributed: .init(before: unknown.0, during: unknown.1), memoryTotal: 100)
    }

    private func names(_ cause: Cause) -> [String] { cause.named.map(\.name) }

    @Test func halfOfTheIncreaseIsTheMainCause() {
        let cause = explain([share("b", 0.1, 0.4), share("a", 0, 0.3)])
        #expect(cause.verdict == .main)
        #expect(cause.count == 1)
        #expect(cause.named.count == 1)
        #expect(cause.apps.count == 2)
    }

    @Test func severalAreNamedMostResponsibleFirst() {
        let cause = explain([share("c", 0, 0.1), share("b", 0, 0.3), share("a", 0, 0.4), share("d", 0, 0.1)])
        #expect(cause.verdict == .several)
        #expect(names(cause) == ["a", "b"])
        #expect(cause.apps.map(\.app.name) == ["a", "b", "c", "d"])
    }

    @Test func threeCanBeNamed() {
        #expect(names(explain([share("a", 0, 0.3), share("b", 0, 0.29), share("c", 0, 0.28)])) == ["a", "b", "c"])
    }

    @Test func fourEqualPartsAreUnclear() {
        let cause = explain(["a", "b", "c", "d"].map { share($0, 0, 0.2) })
        #expect(cause.verdict == .unclear)
        #expect(cause.count == 0)
        #expect(cause.apps.count == 4)
    }

    @Test func oneThatStandsOutBelowHalf() {
        let cause = explain([share("a", 0, 0.3)] + (1...7).map { share("s\($0)", 0, 0.1) })
        #expect(cause.verdict == .several)
        #expect(names(cause) == ["a"])
        #expect(cause.apps.count == 5)
    }

    @Test func nobodyStandsOut() {
        let cause = explain((1...8).map { share("s\($0)", 0, 0.1) })
        #expect(cause.verdict == .unclear)
        #expect(cause.apps.count == 5)
        #expect(explain([]) == Cause(verdict: .unclear))
    }

    @Test func aFifthIsEnoughDespiteRounding() {
        // 0.3 - 0.1 comes out just under 0.2.
        let cause = explain([share("a", 0.1, 0.3), share("b", 0, 0.2), share("c", 0, 0.2)] + (1...8).map { share("s\($0)", 0, 0.05) })
        #expect(names(cause).count == 3)
    }

    @Test func macOSIsCheckedFirst() {
        #expect(explain([share("a", 0, 0.5)], unknown: (0, 0.4)).verdict == .system)
        #expect(names(explain([share("a", 0, 0.6)], unknown: (0, 0.4))) == ["a"])
        // Use that was there all along isn't part of the increase.
        #expect(names(explain([share("a", 0, 0.4)], unknown: (0.45, 0.45))) == ["a"])
    }

    @Test func theKernelIsNeverNamedOrListed() {
        let cause = explain([Cause.Share(app: .kernel, before: 0, during: 0.9), share("a", 0, 0.3)])
        #expect(cause.apps.map(\.app.name) == ["a"])
    }

    @Test func decreasesDoNotCount() {
        // b fell by more than a rose. a is still the whole increase.
        let cause = explain([share("a", 0, 0.3), share("b", 0.5, 0.1), share("c", 0.2, 0.2)])
        #expect(cause.verdict == .main)
        #expect(cause.apps.map(\.app.name) == ["a"])
    }

    @Test func alreadyBusyAppIsNamedWithTheNewcomer() {
        let cause = explain([share("busy", 0.55, 0.55), share("new", 0, 0.35)])
        #expect(cause.verdict == .several)
        #expect(names(cause) == ["busy", "new"])
    }

    @Test func alreadyBusyAppWithNoClearNewcomer() {
        let cause = explain([share("busy", 0.5, 0.5)] + (1...6).map { share("s\($0)", 0, 0.05) })
        #expect(cause.verdict == .main)
        #expect(names(cause) == ["busy"])
    }

    @Test func atMostThreeEvenWithABusyApp() {
        let cause = explain([share("busy", 0.5, 0.5), share("a", 0, 0.1), share("b", 0, 0.1), share("c", 0, 0.1)])
        #expect(cause.count == 3)
        #expect(names(cause).first == "busy")
    }

    @Test func smallIncreaseComparesTotalUse() {
        let cause = explain([share("busy", 0.8, 0.8), share("new", 0.01, 0.06)])
        #expect(cause.verdict == .main)
        #expect(names(cause) == ["busy"])
    }

    @Test func withoutARecordingComparesTotalUse() {
        let cause = explain([share("a", nil, 0.6), share("b", nil, 0.2)], unknown: (nil, 0.1))
        #expect(names(cause) == ["a"])
        #expect(cause.apps.first?.before == nil)
    }

    @Test func memoryComparesGrowthOnlyWhenItGrewEnough() {
        #expect(names(explain([share("old", 50, 50), share("grew", 1, 11)], of: .memory)) == ["old", "grew"])
        #expect(names(explain([share("old", 40, 40), share("rest", 30, 30), share("grew", 1, 21)], of: .memory)) == ["grew"])
        #expect(names(explain([share("old", 50, 50), share("grew", 1, 10)], of: .memory)) == ["old"])
    }

    @Test func heatComparesTotalUse() {
        #expect(names(explain([share("render", 0.6, 0.6), share("new", 0, 0.2)], of: .heat)) == ["render"])
        #expect(explain([share("a", 0, 0.05)], of: .heat).verdict == .unclear)
        #expect(explain([share("a", 0, 0.2)], of: .heat, unknown: (0, 0.3)).verdict == .system)
    }

    @Test func backgroundIncidentsAreAlwaysAboutTheApp() {
        let cause = explain([share("a", 0.1, 0.1)], of: .background, unknown: (0, 0.8))
        #expect(cause.verdict == .main)
        #expect(names(cause) == ["a"])
    }
}
