import PerformanceCore
import Testing
@testable import PerformanceApp

@MainActor @Suite struct OverviewTests {
    private func reading(gpu: Double? = 0.1, _ sensors: SensorReading) -> SystemReading { SystemReading(gpu: gpu, sensors: sensors) }

    @Test func cardsFillEveryRow() {
        let all = reading(SensorReading(systemPower: 12, temperatures: [.init(id: "Tp01", part: .cpu, celsius: 50)]))
        for columns in [2, 3] {
            let rows = OverviewLayout.rows(OverviewLayout.cards(all, columns: columns), columns: columns)
            #expect(rows.allSatisfy { $0.count == columns })
        }
    }

    @Test func missingHardwareLeavesNoCard() {
        #expect(OverviewLayout.cards(reading(gpu: nil, SensorReading()), columns: 2) == [.cpu, .memory, .network, .disk])
        #expect(OverviewLayout.cards(reading(gpu: nil, SensorReading()), columns: 3) == [.cpu, .memory, .networkAndDisk])
        // The battery only gets its own card if there's no power card to put it in.
        let battery = SensorReading(battery: .init(level: 0.5, isPluggedIn: false, isCharging: false))
        #expect(OverviewLayout.cards(reading(gpu: nil, battery), columns: 3) == [.cpu, .memory, .battery, .networkAndDisk])
    }

    @Test func rowsKeepEveryCardInOrder() {
        let cards: [OverviewLayout.Card] = [.cpu, .memory, .power, .gpu, .networkAndDisk]
        #expect(OverviewLayout.rows(cards, columns: 3) == [[.cpu, .memory, .power], [.gpu, .networkAndDisk]])
    }

    @Test func scaleIsARoundNumberAboveTheHighestValue() {
        #expect(CardGraph.roundScale(above: 3, atLeast: 10) == 10)
        #expect(CardGraph.roundScale(above: 21, atLeast: 10) == 50)
        #expect(CardGraph.roundScale(above: 60, atLeast: 10) == 100)
        #expect(CardGraph.roundScale(above: 0, atLeast: 100_000) == 100_000)
    }
}
