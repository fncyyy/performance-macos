import Foundation

/// Reads the output of `ps -axo pid=,time=,rss=`.
public enum PSOutput {
    public struct Row: Equatable, Sendable {
        public var pid: Int32
        /// Nanoseconds.
        public var cpuTime: UInt64
        /// Bytes.
        public var memory: UInt64

        public init(pid: Int32, cpuTime: UInt64, memory: UInt64) {
            self.pid = pid
            self.cpuTime = cpuTime
            self.memory = memory
        }
    }

    public static func parse(_ text: String) -> [Row] {
        text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ")
            guard fields.count == 3, let pid = Int32(fields[0]), let time = nanoseconds(fields[1]),
                  let kilobytes = UInt64(fields[2])
            else { return nil }
            return Row(pid: pid, cpuTime: time, memory: kilobytes * 1024)
        }
    }

    /// Accepts `m:ss.cc`, `h:mm:ss` and `d-hh:mm:ss`.
    static func nanoseconds(_ text: Substring) -> UInt64? {
        var rest = text
        var days = 0.0
        if let dash = rest.firstIndex(of: "-") {
            guard let value = Double(rest[..<dash]) else { return nil }
            days = value
            rest = rest[rest.index(after: dash)...]
        }
        let parts = rest.split(separator: ":").map { Double($0.replacing(",", with: ".")) }
        guard (2...3).contains(parts.count) else { return nil }
        var seconds = 0.0
        for part in parts {
            guard let part, part >= 0 else { return nil }
            seconds = seconds * 60 + part
        }
        return UInt64(((days * 86_400 + seconds) * 1e9).rounded())
    }
}

/// Reads the output of `top -l 1 -stats pid,mem`.
public enum TopOutput {
    /// Memory in bytes by pid.
    public static func memory(_ text: String) -> [Int32: UInt64] {
        // A summary comes first. The table starts after its heading.
        let lines = text.split(separator: "\n")
        guard let heading = lines.lastIndex(where: { $0.hasPrefix("PID") }) else { return [:] }
        var result: [Int32: UInt64] = [:]
        for line in lines[(heading + 1)...] {
            let fields = line.split(separator: " ")
            guard fields.count == 2, let pid = Int32(fields[0]), let bytes = bytes(fields[1]) else { continue }
            result[pid] = bytes
        }
        return result
    }

    private static func bytes(_ text: Substring) -> UInt64? {
        let trimmed = text.trimmingSuffix { $0 == "+" || $0 == "-" }
        let shifts: [Character: UInt64] = ["B": 0, "K": 10, "M": 20, "G": 30]
        guard let unit = trimmed.last, let shift = shifts[unit], let value = UInt64(trimmed.dropLast()) else { return nil }
        return value << shift
    }
}

private extension Substring {
    func trimmingSuffix(while matches: (Character) -> Bool) -> Substring {
        var result = self
        while let last = result.last, matches(last) { result.removeLast() }
        return result
    }
}
