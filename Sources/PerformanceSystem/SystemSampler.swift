import Darwin
import Foundation
import IOKit
import PerformanceCore

/// Reads totals for the whole Mac.
struct SystemSampler {
    private struct Totals {
        var at: UInt64
        var busyTicks: UInt64
        var allTicks: UInt64
        var diskRead: UInt64
        var diskWritten: UInt64
        var received: UInt64
        var sent: UInt64
    }

    private let host = mach_host_self() // Each call adds a port reference, so keep one.
    private let cores = ProcessInfo.processInfo.activeProcessorCount
    private let memoryTotal = ProcessInfo.processInfo.physicalMemory
    private var lastTicks: [UInt32]?
    private var busyTicks: UInt64 = 0
    private var allTicks: UInt64 = 0
    private var last: Totals?
    /// Whether each network interface is physical. Looking up names is slow.
    private var isPhysical: [UInt16: Bool] = [:]

    init() {}

    mutating func sample() -> SystemReading {
        addProcessorTicks()
        let disk = Self.diskTotals()
        let network = networkTotals()
        let now = Totals(
            at: uptimeNanoseconds(), busyTicks: busyTicks, allTicks: allTicks,
            diskRead: disk.read, diskWritten: disk.written, received: network.received, sent: network.sent
        )
        defer { last = now }

        var reading = SystemReading(
            cores: cores, memoryUsed: memoryUsed(), memoryTotal: memoryTotal, swapUsed: Self.swapUsed(),
            pressure: Self.pressure(), gpu: Self.gpu(), thermal: Self.thermal()
        )
        if let last, now.at > last.at {
            let seconds = Double(now.at - last.at) / 1e9
            // Totals fall when a disk or network interface goes away. Report nothing rather than a spike.
            func rate(_ new: UInt64, _ old: UInt64) -> Double { new >= old ? Double(new - old) / seconds : 0 }
            if now.allTicks > last.allTicks {
                reading.cpu = Double(now.busyTicks - last.busyTicks) / Double(now.allTicks - last.allTicks)
            }
            reading.diskRead = rate(now.diskRead, last.diskRead)
            reading.diskWrite = rate(now.diskWritten, last.diskWritten)
            reading.networkIn = rate(now.received, last.received)
            reading.networkOut = rate(now.sent, last.sent)
        }
        return reading
    }

    private mutating func addProcessorTicks() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3] // user, system, idle, nice
        if let lastTicks {
            // The counters are 32-bit and wrap around on long uptimes.
            let added = zip(ticks, lastTicks).map { UInt64($0 &- $1) }
            allTicks += added.reduce(0, +)
            busyTicks += added[0] + added[1] + added[3]
        }
        lastTicks = ticks
    }

    /// App, wired and compressed memory: the figure Activity Monitor calls "Memory Used".
    private func memoryUsed() -> UInt64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let app = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
        return (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * UInt64(getpagesize())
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
        var size = 0
        guard sysctl(&mib, 6, nil, &size, nil, 0) == 0, size > 0 else { return (0, 0) }
        size += 4096
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 6, &buffer, &size, nil, 0) == 0 else { return (0, 0) }

        var received: UInt64 = 0
        var sent: UInt64 = 0
        buffer.withUnsafeBytes { raw in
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
