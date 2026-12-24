import AppKit
import PerformanceHistory

@main
enum PerformanceApp {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        let app = NSApplication.shared
        if let index = arguments.firstIndex(of: "--render"), arguments.indices.contains(index + 1) {
            app.setActivationPolicy(.accessory)
            Screenshots.render(to: URL(fileURLWithPath: arguments[index + 1], isDirectory: true))
            return
        }
        // For development: `Performance --history <file>` leaves the real history alone.
        let file = arguments.firstIndex(of: "--history").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        let delegate = AppDelegate(model: AppModel(
            isDemo: arguments.contains("--demo"), historyURL: file.map { URL(fileURLWithPath: $0) } ?? Recorder.defaultURL
        ))
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
