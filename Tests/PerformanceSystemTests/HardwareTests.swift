import Darwin
import Foundation
import PerformanceCore
import Testing
@testable import PerformanceSystem

/// The live tests also run on virtual Macs without sensors, a battery or a GPU, so they only check what is there.
@Suite(.serialized) struct HardwareTests {
    // MARK: - Decoding

    @Test func packsAndUnpacksNames() {
        #expect(SMC.code("PSTR") == 0x5053_5452)
        #expect(SMC.name(0x5053_5452) == "PSTR")
    }

    @Test func decodesNumbers() {
        #expect(SMC.number(type: SMC.code("flt "), bits: Float(3.5).bitPattern) == 3.5)
        #expect(SMC.number(type: SMC.code("flt "), bits: Float.nan.bitPattern) == nil)
        #expect(SMC.number(type: SMC.code("ui8 "), bits: 0xAABB_CC02) == 2)
        #expect(SMC.number(type: SMC.code("ch8*"), bits: 1) == nil)
    }

    private func battery(_ values: [String: Int]) -> SensorReading.Battery? {
        BatterySampler.battery({ values[$0] }, maximumCapacity: 0.9)
    }

    @Test func readsBatteryInUse() {
        let expected = SensorReading.Battery(level: 0.65, isPluggedIn: false, isCharging: false, minutesLeft: 312, cycles: 211, health: 0.9)
        #expect(battery([
            "CurrentCapacity": 65, "MaxCapacity": 100, "ExternalConnected": 0, "IsCharging": 0,
            "AvgTimeToEmpty": 312, "AvgTimeToFull": 65535, "CycleCount": 211,
        ]) == expected)
    }

    @Test func batteryTimeIsUntilFullWhileCharging() {
        var values = ["CurrentCapacity": 65, "ExternalConnected": 1, "IsCharging": 1, "AvgTimeToEmpty": 65535, "AvgTimeToFull": 48]
        #expect(battery(values)?.minutesLeft == 48)
        values["AvgTimeToFull"] = 65535
        #expect(battery(values)?.minutesLeft == nil)
        values["IsCharging"] = 0
        values["AvgTimeToEmpty"] = 100
        #expect(battery(values)?.minutesLeft == nil)
        #expect(battery([:]) == nil)
    }

    @Test func readsMaximumCapacityFromSystemProfiler() {
        let json = """
        {"SPPowerDataType": [{"_name": "other"}, {"sppower_battery_health_info": {"sppower_battery_health_maximum_capacity": "98 %"}}]}
        """
        #expect(BatterySampler.maximumCapacity(fromProfile: json) == 0.98)
        #expect(BatterySampler.maximumCapacity(fromProfile: #"{"SPPowerDataType": []}"#) == nil)
        #expect(BatterySampler.maximumCapacity(fromProfile: "") == nil)
    }

    @Test func coreUseListsEfficiencyCoresFirst() {
        let old = [SystemSampler.CoreTicks(busy: 100, idle: 100), .init(busy: .max - 9, idle: 0), .init(busy: 5, idle: 5)]
        let new = [SystemSampler.CoreTicks(busy: 125, idle: 175), .init(busy: 40, idle: 50), .init(busy: 5, idle: 5)]
        let use = SystemSampler.use(from: old, to: new, isEfficiencyCore: [0: false, 1: true])
        #expect(use.cores == [
            CoreUse(isPerformance: false, use: 0.5), // Its counter wrapped around.
            CoreUse(isPerformance: true, use: 0.25), CoreUse(isPerformance: true, use: 0),
        ])
        #expect(use.total == 75.0 / 200)
        #expect(SystemSampler.use(from: [], to: new, isEfficiencyCore: [:]).total == 0)
    }

    @Test func splitsMemoryLikeActivityMonitor() {
        var stats = vm_statistics64()
        stats.internal_page_count = 50
        stats.purgeable_count = 5
        stats.external_page_count = 30
        stats.wire_count = 20
        stats.compressor_page_count = 10
        #expect(SystemSampler.breakdown(stats, pageSize: 2) == MemoryBreakdown(app: 90, wired: 40, compressed: 20, cached: 70))
    }

    // MARK: - Live

    @Test func liveReadingIsPlausible() async throws {
        let monitor = ActivityMonitor()
        let first = await monitor.live()
        #expect(first.coreUse.allSatisfy { $0.use == 0 })
        try await Task.sleep(for: .milliseconds(300))
        let reading = await monitor.live()

        #expect(reading.coreUse.count == ProcessInfo.processInfo.processorCount)
        #expect(reading.coreUse.allSatisfy { (0...1).contains($0.use) })
        let firstFast = reading.coreUse.firstIndex(where: \.isPerformance) ?? 0
        #expect(reading.coreUse[firstFast...].allSatisfy { $0.isPerformance })

        let memory = reading.memory
        #expect(memory.app > 0 && memory.wired > 0)
        #expect(reading.memoryUsed == memory.app + memory.wired + memory.compressed)
        #expect(reading.memoryUsed <= reading.memoryTotal)

        let sensors = reading.sensors
        if let power = sensors.systemPower { #expect((0..<2000).contains(power)) }
        if let power = sensors.adapterPower { #expect((0..<2000).contains(power)) }
        #expect(sensors.temperatures.allSatisfy { $0.celsius > 10 && $0.celsius < 130 })
        #expect(Set(sensors.temperatures.map(\.id)).count == sensors.temperatures.count)
        #expect(sensors.fans.allSatisfy { $0.rpm >= 0 && $0.rpm < 20_000 })
        if let battery = sensors.battery {
            #expect((0...1).contains(battery.level))
            #expect((battery.cycles ?? 0) >= 0)
            if let health = battery.health { #expect(health > 0 && health <= 1) }
        }
    }

    /// The numbering of cores comes from the device tree, so compare it with what the kernel says.
    @Test func findsAsManyEfficiencyCoresAsTheKernel() {
        var name = [CChar](repeating: 0, count: 64)
        var size = name.count - 1
        guard sysctlbyname("hw.perflevel1.name", &name, &size, nil, 0) == 0,
              String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) == "Efficiency" else { return }
        var count: Int32 = 0
        size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel1.logicalcpu", &count, &size, nil, 0) == 0 else { return }
        let found = SystemSampler.efficiencyCores()
        if !found.isEmpty { #expect(found.values.filter { $0 }.count == Int(count)) }
    }
}
