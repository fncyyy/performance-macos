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

    static func rate(_ bytesPerSecond: Double) -> String {
        switch bytesPerSecond {
        case ..<1000: "0 KB/s"
        case ..<1_000_000: String(format: "%.0f KB/s", bytesPerSecond / 1000)
        case ..<100_000_000: String(format: "%.1f MB/s", bytesPerSecond / 1_000_000)
        default: String(format: "%.0f MB/s", bytesPerSecond / 1_000_000)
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

/// Processor use over the last two minutes.
struct HistoryGraph: View {
    let history: [AppModel.Point]
    let color: Color

    var body: some View {
        GeometryReader { area in
            let points = points(in: area.size)
            if points.count > 1, let first = points.first, let last = points.last {
                Path { path in
                    path.move(to: CGPoint(x: first.x, y: area.size.height))
                    points.forEach { path.addLine(to: $0) }
                    path.addLine(to: CGPoint(x: last.x, y: area.size.height))
                }
                .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.04)], startPoint: .top, endPoint: .bottom))
                Path { $0.addLines(points) }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard let end = history.last?.date else { return [] }
        return history.map { point in
            let age = end.timeIntervalSince(point.date) / AppModel.historySeconds
            // Half the line's width stays inside at both 0% and 100%.
            return CGPoint(x: size.width * (1 - age), y: 0.75 + (size.height - 1.5) * (1 - min(1, max(0, point.value))))
        }
    }
}
