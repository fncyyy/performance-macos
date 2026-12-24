import Foundation
import PerformanceCore

/// Made-up activity for screenshots, so nobody's real apps end up in the README.
@MainActor
enum DemoData {
    static let history: [AppModel.Point] = (0..<61).map { index in
        let x = Double(index)
        let build = index > 34 ? min(1, Double(index - 34) / 6) * 0.44 : 0
        let value = 0.13 + 0.035 * sin(x / 3.1) + 0.03 * sin(x / 1.3) + build + (index > 40 ? 0.05 * sin(x / 0.9) : 0)
        return .init(date: Date(timeIntervalSinceReferenceDate: x * 2), value: value)
    }

    static let activity: Activity = {
        let gigabyte = 1_073_741_824.0
        var pid: Int32 = 400
        func app(
            _ identity: AppIdentity, _ cpu: Double, _ hour: Double, _ gigabytes: Double, _ members: [String]
        ) -> AppUsage {
            let share = 1 / Double(max(1, members.count))
            return AppUsage(
                identity: identity, cpu: cpu, cpuPastHour: hour, memory: UInt64(gigabytes * gigabyte),
                members: members.map { name in
                    pid += 7
                    return .init(
                        id: ProcessKey(pid: pid, started: UInt64(Date().addingTimeInterval(-5400).timeIntervalSince1970 * 1e6)),
                        name: name, path: identity.path + (identity.kind == .app ? "/Contents/MacOS/\(name)" : ""), cores: cpu * 10 * share, memory: UInt64(gigabytes * gigabyte * share)
                    )
                }
            )
        }
        func bundle(_ name: String, _ path: String) -> AppIdentity { AppIdentity(id: path, name: name, kind: .app, path: path) }
        func system(_ process: String, _ path: String = "/usr/libexec/") -> AppIdentity {
            let entry = SystemCatalog.entry(for: process)
            return AppIdentity(id: process, name: entry?.name ?? process, kind: .system, path: path + process, summary: entry?.summary)
        }
        let apps = [
            app(AppIdentity(id: "swift", name: "swift-build", kind: .command, path: "/usr/bin/swift-build", host: "Terminal"), 0.42, 0.031, 1.9, ["swift-build", "swift-frontend", "swift-frontend", "swift-frontend"]),
            app(bundle("Safari", "/System/Cryptexes/App/System/Applications/Safari.app"), 0.046, 0.028, 2.6, ["Safari", "com.apple.WebKit.WebContent", "com.apple.WebKit.WebContent", "com.apple.WebKit.GPU"]),
            app(system("mds_stores"), 0.034, 0.012, 0.31, ["mds_stores"]),
            app(system("WindowServer"), 0.031, 0.026, 0.52, ["WindowServer"]),
            app(bundle("Music", "/System/Applications/Music.app"), 0.012, 0.011, 0.38, ["Music"]),
            app(.kernel, 0.011, 0, 0, []),
            app(bundle("Photos", "/System/Applications/Photos.app"), 0.008, 0.004, 0.74, ["Photos"]),
            app(system("coreaudiod", "/usr/sbin/"), 0.006, 0.005, 0.03, ["coreaudiod"]),
            app(bundle("Mail", "/System/Applications/Mail.app"), 0.002, 0.003, 0.41, ["Mail", "com.apple.WebKit.WebContent"]),
            app(AppIdentity(id: "ollama", name: "ollama", kind: .background, path: "/opt/homebrew/bin/ollama"), 0.0004, 0.006, 0.09, ["ollama"]),
            app(bundle("Terminal", "/System/Applications/Utilities/Terminal.app"), 0.002, 0.001, 0.12, ["Terminal"]),
            app(system("cloudd"), 0.001, 0.003, 0.06, ["cloudd"]),
            app(system("bluetoothd"), 0.001, 0.001, 0.02, ["bluetoothd"]),
            app(bundle("Notes", "/System/Applications/Notes.app"), 0, 0.0004, 0.19, ["Notes"]),
            app(bundle("Calendar", "/System/Applications/Calendar.app"), 0, 0.0002, 0.15, ["Calendar"]),
        ]
        return Activity(
            system: SystemReading(
                cores: 10, cpu: history.last?.value ?? 0.6, memoryUsed: UInt64(11.4 * gigabyte), memoryTotal: UInt64(16 * gigabyte),
                gpu: 0.08, diskRead: 4_200_000, diskWrite: 38_600_000, networkIn: 312_000, networkOut: 24_000
            ),
            apps: apps, recordedSeconds: 3600
        )
    }()
}
