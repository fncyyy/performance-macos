import AppKit
import SwiftUI

/// Draws the README images from demo data: `Performance --render docs/images`.
@MainActor
enum Screenshots {
    static func render(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (suffix, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let appearance = NSAppearance(named: name)
            let model = AppModel(isDemo: true)
            let panel = PanelView(model: model, openWindow: { _ in }).background(Color(nsColor: .windowBackgroundColor))
            save(panel, titled: false, size: nil, appearance, folder.appendingPathComponent("panel-\(suffix).png"))

            model.selection = "swift"
            save(ActivityView(model: model), titled: true, size: NSSize(width: 1000, height: 620), appearance,
                 folder.appendingPathComponent("window-\(suffix).png"))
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
