import Darwin
import Foundation
import IOKit
import PerformanceCore

/// Reads totals for the whole Mac.
struct SystemSampler {
    private struct Totals {
        var at: UInt64
        var diskRead: UInt64
        var diskWritten: UInt64
        var received: UInt64
        var sent: UInt64
    }

    private let host = mach_host_self() // Each call adds a port reference, so keep one.
    private let cores = ProcessInfo.processInfo.activeProcessorCount
    private let memoryTotal = ProcessInfo.processInfo.physicalMemory
    private let isEfficiencyCore = Self.efficiencyCores()
    private var lastTicks: [CoreTicks] = []
    private var last: Totals?
    private var networkBuffer = [UInt8](repeating: 0, count: 16384)
    /// Whether each network interface is physical. Looking up names is slow.
    private var isPhysical: [UInt16: Bool] = [:]

    init() {}

    mutating func sample() -> SystemReading {
        let coreUse = sampleCores()
        let memory = memoryBreakdown()
        let disk = Self.diskTotals()
        let network = networkTotals()
        let now = Totals(
            at: uptimeNanoseconds(), diskRead: disk.read, diskWritten: disk.written, received: network.received, sent: network.sent
        )
        defer { last = now }

        var reading = SystemReading(
            cores: cores, cpu: coreUse.total,
            // The figure Activity Monitor calls "Memory Used".
            memoryUsed: memory.app + memory.wired + memory.compressed, memoryTotal: memoryTotal, swapUsed: Self.swapUsed(),
            pressure: Self.pressure(), gpu: Self.gpu(), thermal: Self.thermal(), coreUse: coreUse.cores, memory: memory
        )
        if let last, now.at > last.at {
            let seconds = Double(now.at - last.at) / 1e9
            // Totals fall when a disk or network interface goes away. Report nothing rather than a spike.
            func rate(_ new: UInt64, _ old: UInt64) -> Double { new >= old ? Double(new - old) / seconds : 0 }
            reading.diskRead = rate(now.diskRead, last.diskRead)
            reading.diskWrite = rate(now.diskWritten, last.diskWritten)
            reading.networkIn = rate(now.received, last.received)
            reading.networkOut = rate(now.sent, last.sent)
        }
        return reading
    }

    // MARK: - Processor

    /// How long a core has been busy and idle, in ticks. The counters wrap around on long uptimes.
    struct CoreTicks: Equatable {
        var busy: UInt32
        var idle: UInt32
    }

    /// Use since the previous call, or none on the first one.
    private mutating func sampleCores() -> (total: Double, cores: [CoreUse]) {
        let ticks = coreTicks()
        guard !ticks.isEmpty else { return (0, []) }
        defer { lastTicks = ticks }
        return Self.use(from: lastTicks, to: ticks, isEfficiencyCore: isEfficiencyCore)
    }

    static func use(from old: [CoreTicks], to new: [CoreTicks], isEfficiencyCore: [Int: Bool]) -> (total: Double, cores: [CoreUse]) {
        var busyTotal: UInt64 = 0
        var allTotal: UInt64 = 0
        var efficiency: [CoreUse] = []
        var performance: [CoreUse] = []
        for (index, ticks) in new.enumerated() {
            let before = old.count == new.count ? old[index] : ticks
            let busy = UInt64(ticks.busy &- before.busy)
            let all = busy + UInt64(ticks.idle &- before.idle)
            busyTotal += busy
            allTotal += all
            let use = all > 0 ? Double(busy) / Double(all) : 0
            if isEfficiencyCore[index] == true {
                efficiency.append(CoreUse(isPerformance: false, use: use))
            } else {
                performance.append(CoreUse(isPerformance: true, use: use))
            }
        }
        return (allTotal > 0 ? Double(busyTotal) / Double(allTotal) : 0, efficiency + performance)
    }

    private func coreTicks() -> [CoreTicks] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var size: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS, let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(size) * MemoryLayout<integer_t>.stride))
        }
        return (0..<Int(count)).map { core in
            func ticks(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(state)]) }
            return CoreTicks(
                busy: ticks(CPU_STATE_USER) &+ ticks(CPU_STATE_SYSTEM) &+ ticks(CPU_STATE_NICE), idle: ticks(CPU_STATE_IDLE)
            )
        }
    }

    /// Which cores save power, by number. They came first on the M4 this was checked on, but nothing promises that.
    /// Empty if macOS doesn't say, as in a virtual Mac. All cores then count as performance cores.
    static func efficiencyCores() -> [Int: Bool] {
        let parent = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard parent != 0 else { return [:] }
        defer { IOObjectRelease(parent) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(parent, kIODeviceTreePlane, &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var found: [Int: Bool] = [:]
        while case let core = IOIteratorNext(iterator), core != 0 {
            defer { IOObjectRelease(core) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(core, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            if let id = property("logical-cpu-id") as? NSNumber, let type = property("cluster-type") as? Data {
                found[id.intValue] = type.first == UInt8(ascii: "E")
            }
        }
        return found
    }

    // MARK: - Memory

    private func memoryBreakdown() -> MemoryBreakdown {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return MemoryBreakdown() }
        return Self.breakdown(stats, pageSize: UInt64(getpagesize()))
    }

    /// Splits memory up as Activity Monitor does. Purgeable memory belongs to apps, but counts as cached because it can be dropped.
    static func breakdown(_ stats: vm_statistics64, pageSize: UInt64) -> MemoryBreakdown {
        let anonymous = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        return MemoryBreakdown(
            app: (anonymous - min(anonymous, purgeable)) * pageSize,
            wired: UInt64(stats.wire_count) * pageSize,
            compressed: UInt64(stats.compressor_page_count) * pageSize,
            cached: (UInt64(stats.external_page_count) + purgeable) * pageSize
        )
    }

    private static func swapUsed() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? usage.xsu_used : 0
    }

    private static func pressure() -> MemoryPressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        return MemoryPressure(rawValue: Int(level)) ?? .normal
    }

    private static func thermal() -> ThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        default: .normal
        }
    }

    // MARK: - IOKit

    private static func properties(of service: String, key: String) -> [[String: Any]] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(service), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [[String: Any]] = []
        while case let object = IOIteratorNext(iterator), object != 0 {
            defer { IOObjectRelease(object) }
            if let value = IORegistryEntryCreateCFProperty(object, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] {
                found.append(value)
            }
        }
        return found
    }

    private static func gpu() -> Double? {
        // These field names are undocumented, so treat a missing one as "unknown".
        properties(of: "IOAccelerator", key: "PerformanceStatistics")
            .compactMap { ($0["Device Utilization %"] as? NSNumber)?.doubleValue }
            .max().map { min(1, $0 / 100) }
    }

    private static func diskTotals() -> (read: UInt64, written: UInt64) {
        properties(of: "IOBlockStorageDriver", key: "Statistics").reduce(into: (0, 0)) { total, disk in
            total.0 += (disk["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            total.1 += (disk["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
    }

    // MARK: - Network

    private static func isPhysical(_ index: UInt16) -> Bool {
        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        return if_indextoname(UInt32(index), &name) != nil && name[0] == 101 && name[1] == 110 // "en"
    }

    /// Adds up physical interfaces only. VPN traffic also passes through one of these.
    private mutating func networkTotals() -> (received: UInt64, sent: UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        // Asking for the size first doubles the cost, so only do it when the buffer turns out to be too small.
        var size = networkBuffer.count
        if sysctl(&mib, 6, &networkBuffer, &size, nil, 0) != 0 {
            guard errno == ENOMEM, sysctl(&mib, 6, nil, &size, nil, 0) == 0 else { return (0, 0) }
            size += 4096
            networkBuffer = [UInt8](repeating: 0, count: size)
            guard sysctl(&mib, 6, &networkBuffer, &size, nil, 0) == 0 else { return (0, 0) }
        }

        var received: UInt64 = 0
        var sent: UInt64 = 0
        networkBuffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= size {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    let physical = isPhysical[message.ifm_index] ?? Self.isPhysical(message.ifm_index)
                    isPhysical[message.ifm_index] = physical
                    if physical {
                        received += message.ifm_data.ifi_ibytes
                        sent += message.ifm_data.ifi_obytes
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (received, sent)
    }
}
