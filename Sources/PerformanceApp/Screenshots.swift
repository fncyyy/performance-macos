import AppKit
import SwiftUI

/// Draws the README images from demo data: `Performance --render docs/images`.
@MainActor
enum Screenshots {
    static func render(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (suffix, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let appearance = NSAppearance(named: name)
            // A fixed moment, so that the images don't depend on when they were made.
            let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 16, minute: 20)) ?? Date()
            let model = AppModel(isDemo: true, demoDate: now)
            let panel = PanelView(model: model)
            save(panel.background(Color(nsColor: .windowBackgroundColor)), titled: false, size: nil, appearance,
                 folder.appendingPathComponent("panel-\(suffix).png"))

            let size = NSSize(width: 1000, height: 660)
            save(MainView(model: model), titled: true, size: size, appearance, folder.appendingPathComponent("overview-\(suffix).png"))
            save(SettingsView(model: model), titled: true, size: NSSize(width: 680, height: 480), appearance,
                 folder.appendingPathComponent("settings-\(suffix).png"))
            save(WelcomeView(model: model), titled: true, size: NSSize(width: 460, height: 520), appearance,
                 folder.appendingPathComponent("welcome-\(suffix).png"))

            model.screen = .apps
            model.selection = "swift"
            save(MainView(model: model), titled: true, size: size, appearance, folder.appendingPathComponent("apps-\(suffix).png"))

            model.screen = .history
            if let incident = model.recentIncidents.first { model.past.show(incident.id) }
            save(MainView(model: model), titled: true, size: size, appearance, folder.appendingPathComponent("history-\(suffix).png"))
        }
    }

    private static func save(_ view: some View, titled: Bool, size: NSSize?, _ appearance: NSAppearance?, _ url: URL) {
        let window = NSWindow(
            contentRect: .zero, styleMask: titled ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.toolbarStyle = .unified
        window.title = "Performance"
        window.titleVisibility = .hidden
        let controller = NSHostingController(rootView: view)
        window.contentViewController = controller
        window.setContentSize(size ?? controller.sizeThatFits(in: NSSize(width: 340, height: 2000)))
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000)) // Off every display.
        window.orderFrontRegardless()
        // Tables and toolbars fill in over a few turns of the run loop.
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        defer { window.close() }
        guard let frame = titled ? window.contentView?.superview : window.contentView,
              let image = frame.bitmapImageRepForCachingDisplay(in: frame.bounds)
        else { return }
        frame.cacheDisplay(in: frame.bounds, to: image)
        try? image.representation(using: .png, properties: [:])?.write(to: url)
    }
}
