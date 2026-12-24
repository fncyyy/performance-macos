import AppKit
import PerformanceCore
import SwiftUI

enum Format {
    static func memory(_ bytes: UInt64) -> String {
        let megabytes = Double(bytes) / 1_048_576
        if megabytes < 1 { return bytes == 0 ? "–" : "<1 MB" }
        return megabytes < 1000 ? String(format: "%.0f MB", megabytes)
            : String(format: "%.1f GB", megabytes / 1024).replacing(".0 GB", with: " GB")
    }

    static func memory(_ app: AppUsage) -> String {
        (app.memoryIsEstimate ? "~" : "") + memory(app.memory)
    }

    /// "71%" or "11.4/16.0 GB", as the user prefers.
    static func memoryUse(_ system: SystemReading, _ format: Preferences.MemoryFormat) -> String {
        let text = PanelText.gigabytes(system)
        return format == .percent ? percent(system.memoryUse) : "\(text.used)/\(text.total) GB"
    }

    /// Whole percent, for numbers that change all the time. "–" if unknown.
    static func percent(_ share: Double?) -> String { share.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }

    static func watts(_ watts: Double?) -> String { watts.map { String(format: $0 < 99.95 ? "%.1f W" : "%.0f W", $0) } ?? "–" }

    static func temperature(_ celsius: Double?, _ unit: Preferences.TemperatureUnit) -> String {
        guard let celsius else { return "–" }
        return unit == .celsius ? "\(Int(celsius.rounded()))°C" : "\(Int((celsius * 1.8 + 32).rounded()))°F"
    }

    static func rate(_ bytesPerSecond: Double) -> String {
        switch bytesPerSecond {
        case ..<1000: "0 KB/s"
        case ..<1_000_000: String(format: "%.0f KB/s", bytesPerSecond / 1000)
        case ..<100_000_000: String(format: "%.1f MB/s", bytesPerSecond / 1_000_000)
        case ..<1_000_000_000: String(format: "%.0f MB/s", bytesPerSecond / 1_000_000)
        default: String(format: "%.1f GB/s", bytesPerSecond / 1_000_000_000)
        }
    }

    /// "Past hour", or how much has been recorded so far.
    static func recorded(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 59 ? "Past hour" : minutes < 1 ? "Past minute" : "Past \(minutes) min"
    }
}

extension Color {
    static let brand = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.18, green: 0.74, blue: 0.85, alpha: 1)
            : NSColor(srgbRed: 0.03, green: 0.50, blue: 0.62, alpha: 1)
    })
}

extension SystemReading {
    /// Share of memory in use, 0 to 1.
    var memoryUse: Double { memoryTotal > 0 ? Double(memoryUsed) / Double(memoryTotal) : 0 }
    var cpuLevel: Level { cpu >= 0.85 ? .high : .normal }
    /// Full memory is fine. What matters is whether macOS is struggling with it.
    var memoryLevel: Level { pressure == .critical ? .critical : pressure == .warning ? .high : .normal }
    /// Apple silicon is made to run hot, so this goes by whether macOS is slowing down.
    var heatLevel: Level { thermal == .critical ? .critical : thermal == .serious ? .high : .normal }
}

extension Headline.Tone {
    var color: Color {
        switch self {
        case .calm, .busy: .brand
        case .strained: .orange
        }
    }
}

extension AppIdentity {
    /// Short text saying where this came from.
    var origin: String {
        switch kind {
        case .app: "App"
        case .command: host.map { "Running in \($0)" } ?? "Command"
        case .background: "Background process"
        case .system: "Part of macOS"
        }
    }
}

struct AppIcon: View {
    let identity: AppIdentity
    var size: CGFloat = 20

    @MainActor private static var cache: [String: NSImage] = [:]

    var body: some View {
        if identity.path.hasSuffix(".app"), let image = Self.icon(identity.path) {
            Image(nsImage: image).resizable().frame(width: size, height: size).accessibilityHidden(true)
        } else {
            Image(systemName: symbol)
                .font(.system(size: size * 0.6))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    private var symbol: String {
        switch identity.kind {
        case .app: "app"
        case .command: "terminal"
        case .background: "gearshape.2"
        case .system: "apple.logo"
        }
    }

    @MainActor private static func icon(_ path: String) -> NSImage? {
        if let image = cache[path] { return image }
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = image
        return image
    }
}
