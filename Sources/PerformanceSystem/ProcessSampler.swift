import Darwin
import Foundation
import PerformanceCore

/// Lists running processes and what they have used so far.
struct ProcessSampler {
    private struct Known {
        var comm: String
        var path: String
        var responsible: Int32
        var parent: Int32
    }

    private struct Measured {
        var at: UInt64
        var cpuTime: UInt64
        var memory: UInt64
    }

    private var known: [ProcessKey: Known] = [:]
    private var fromPS: [ProcessKey: Measured] = [:]
    private var exactMemory: [ProcessKey: UInt64] = [:]
    private let ticksToNanoseconds: Double
    private let responsiblePID: (@convention(c) (pid_t) -> pid_t)?

    init() {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        ticksToNanoseconds = Double(timebase.numer) / Double(timebase.denom)
        // Private but long-standing, and optional: without it, macOS services are listed on their own.
        let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        responsiblePID = symbol.map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }
    }

    /// - Parameter includingOthers: also run `ps` for processes this user can't read directly.
    mutating func sample(includingOthers: Bool) -> [ProcessReading] {
        let table = Self.processTable()
        let now = Date().timeIntervalSince1970

        var psRows: [Int32: PSOutput.Row] = [:]
        var psTime: UInt64 = 0
        if includingOthers, let output = Self.runPS() {
            psRows = Dictionary(PSOutput.parse(output).map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
            psTime = uptimeNanoseconds()
        }

        var nextKnown: [ProcessKey: Known] = [:]
        var nextFromPS: [ProcessKey: Measured] = [:]
        nextKnown.reserveCapacity(table.count)
        var readings: [ProcessReading] = []
        readings.reserveCapacity(table.count)

        for entry in table {
            let pid = entry.kp_proc.p_pid
            guard pid > 0 else { continue } // The kernel. Its time isn't available.
            let start = entry.kp_proc.p_un.__p_starttime
            let key = ProcessKey(pid: pid, started: UInt64(start.tv_sec) * 1_000_000 + UInt64(start.tv_usec))
            let parent = entry.kp_eproc.e_ppid
            let comm = Self.string(entry.kp_proc.p_comm)

            let info: Known
            if let old = known[key], old.comm == comm, old.parent == parent {
                info = old
            } else {
                info = Known(comm: comm, path: Self.path(pid), responsible: responsiblePID?(pid) ?? pid, parent: parent)
            }
            nextKnown[key] = info

            var reading = ProcessReading(
                key: key, parent: parent, responsible: info.responsible > 0 ? info.responsible : pid,
                userID: entry.kp_eproc.e_ucred.cr_uid, name: comm, path: info.path,
                age: UInt64(max(0, now - Double(key.started) / 1e6) * 1e9)
            )
            if let usage = Self.usage(pid) {
                reading.measuredAt = uptimeNanoseconds()
                reading.cpuTime = nanoseconds(usage.ri_user_time + usage.ri_system_time)
                reading.childCPUTime = nanoseconds(usage.ri_child_user_time + usage.ri_child_system_time)
                reading.memory = usage.ri_phys_footprint
            } else {
                reading.source = .ps
                if let row = psRows[pid] {
                    nextFromPS[key] = Measured(at: psTime, cpuTime: row.cpuTime, memory: row.memory)
                } else {
                    nextFromPS[key] = fromPS[key]
                }
                if let measured = nextFromPS[key] {
                    reading.measuredAt = measured.at
                    reading.cpuTime = measured.cpuTime
                    reading.memory = exactMemory[key] ?? measured.memory
                    reading.memoryIsExact = exactMemory[key] != nil
                }
            }
            readings.append(reading)
        }

        known = nextKnown
        fromPS = nextFromPS
        exactMemory = exactMemory.filter { nextKnown[$0.key] != nil }
        return readings
    }

    /// Fills in memory that `ps` understates, using figures from `readMemoryFromTop`.
    mutating func setExactMemory(_ rows: [Int32: UInt64]) {
        exactMemory = Dictionary(
            known.keys.compactMap { key in rows[key.pid].map { (key, $0) } }, uniquingKeysWith: { a, _ in a }
        )
    }

    private func nanoseconds(_ ticks: UInt64) -> UInt64 { UInt64(Double(ticks) * ticksToNanoseconds) }

    // MARK: - System calls

    private static func processTable() -> [kinfo_proc] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        let stride = MemoryLayout<kinfo_proc>.stride
        // Processes can appear between the two calls, so ask for extra room and retry if it still doesn't fit.
        for _ in 0..<3 {
            var size = 0
            guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return [] }
            size += 64 * stride
            var table = [kinfo_proc](repeating: kinfo_proc(), count: size / stride)
            size = table.count * stride
            if sysctl(&mib, 3, &table, &size, nil, 0) == 0 {
                return Array(table.prefix(size / stride))
            }
            guard errno == ENOMEM else { return [] }
        }
        return []
    }

    private static func usage(_ pid: pid_t) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? info : nil
    }

    private static func path(_ pid: pid_t) -> String {
        withUnsafeTemporaryAllocation(of: CChar.self, capacity: 4096) { buffer in
            guard proc_pidpath(pid, buffer.baseAddress, 4096) > 0 else { return "" }
            return String(cString: buffer.baseAddress!)
        }
    }

    private static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// `ps` ships with macOS and may read every process. Command arguments are never requested.
    private static func runPS() -> String? { run("/bin/ps", ["-axo", "pid=,time=,rss="]) }

    /// `top` reports the same memory figure as Activity Monitor for every process, but costs
    /// about 25 times as much as `ps`. Only call it now and then, while someone is looking.
    static func readMemoryFromTop() -> [Int32: UInt64] {
        guard let output = run("/usr/bin/top", ["-l", "1", "-stats", "pid,mem"]) else { return [:] }
        return TopOutput.memory(output)
    }

    /// Runs a tool that ships with macOS and returns what it printed.
    static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ["LC_ALL": "C"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        // A stuck tool must not stop the app from updating.
        let pid = process.processIdentifier
        let timeout = DispatchWorkItem { kill(pid, SIGKILL) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: timeout)
        let data = try? pipe.fileHandleForReading.readToEnd()
        process.waitUntilExit()
        timeout.cancel()
        guard process.terminationStatus == 0, let data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// Time since startup, not counting sleep.
public func uptimeNanoseconds() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }
