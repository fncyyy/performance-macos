import AppKit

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
        let delegate = AppDelegate(model: AppModel(isDemo: arguments.contains("--demo")))
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
