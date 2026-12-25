import Testing
@testable import PerformanceCore

@Suite struct SensorTests {
    private func names(_ part: SensorReading.Temperature.Part, from names: [String], chip: String) -> [String] {
        SensorCatalog.choose(from: names, chip: chip).filter { $0.part == part }.map(\.name)
    }

    @Test func aNappingSensorKeepsItsLastReadingForAMinute() {
        let second: UInt64 = 1_000_000_000
        var recent = RecentTemperatures()
        #expect(recent.value("Tg0G", 0, at: 0) == nil)
        #expect(recent.value("Tg0G", 41, at: 10 * second) == 41)
        #expect(recent.value("Tg0G", 0, at: 20 * second) == 41)
        #expect(recent.value("Tg0G", nil, at: 70 * second) == 41)
        #expect(recent.value("Tg0H", 0, at: 70 * second) == nil)
        #expect(recent.value("Tg0G", 0, at: 71 * second) == nil)
        #expect(recent.value("Tg0G", 35, at: 80 * second) == 35)
    }

    @Test func m4UsesTheMiddleSensorOfEachCore() {
        let all = ["Te04", "Te05", "Te06", "Tg0C", "Tg0G", "Tg0H", "Tp00", "Tp01", "Tp02", "Tp3X"]
        #expect(names(.cpu, from: all, chip: "Apple M4") == ["Te05", "Tp01"])
        #expect(names(.gpu, from: all, chip: "Apple M4 Pro") == ["Tg0G", "Tg0H"])
    }

    @Test func m3KeepsProcessorAndGraphicsApart() {
        let all = ["Te05", "Tf04", "Tf14", "Tf24", "Tp01"]
        #expect(names(.cpu, from: all, chip: "Apple M3 Max") == ["Te05", "Tf04"])
        #expect(names(.gpu, from: all, chip: "Apple M3 Max") == ["Tf14", "Tf24"])
    }

    @Test func unknownChipUsesEverySensorOfAPart() {
        let all = ["Te77", "Tg88", "Tp99", "Ts00"]
        for chip in ["Apple M9 Ultra", "Apple A18 Pro", "", "Apple M4"] { // The last one has none of the usual names.
            #expect(names(.cpu, from: all, chip: chip) == ["Te77", "Tp99"])
            #expect(names(.gpu, from: all, chip: chip) == ["Tg88"])
        }
    }

    @Test func sortsOutTheOtherParts() {
        let all = ["PSTR", "TB0T", "TBxx", "TH0T", "TH0x", "TPD0", "TRD0", "TVA0", "TW0P", "Ta00", "Tm0B", "Ts00", "Tz11"]
        let chosen = SensorCatalog.choose(from: all, chip: "Apple M4")
        #expect(chosen.map(\.name) == ["Tm0B", "TH0x", "TB0T", "TW0P"])
        #expect(chosen.map(\.part) == [.memory, .storage, .battery, .wifi])
        #expect(names(.storage, from: ["TH0T"], chip: "Apple M4") == ["TH0T"])
        #expect(SensorCatalog.choose(from: [], chip: "Apple M4").isEmpty)
    }

    @Test func readsTheChipsGeneration() {
        #expect(SensorCatalog.generation(of: "Apple M4") == "M4")
        #expect(SensorCatalog.generation(of: "Apple M12 Ultra") == "M12")
        #expect(SensorCatalog.generation(of: "Apple A18 Pro") == nil)
        #expect(SensorCatalog.generation(of: "Apple processor") == nil)
    }

    @Test func dropsSleepingAndBrokenSensors() {
        for celsius in [-40, 0, 10, 130, 6000, Double.nan] { #expect(!SensorCatalog.isPlausible(celsius: celsius)) }
        for celsius in [15, 45.5, 110] { #expect(SensorCatalog.isPlausible(celsius: celsius)) }
    }
}
