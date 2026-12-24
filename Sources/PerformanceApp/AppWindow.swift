import AppKit
import SwiftUI

/// A window that is only made when needed and thrown away when closed.
///
/// The app shows in the Dock and app switcher only while there is a window to switch to.
@MainActor
final class AppWindow: NSObject, NSWindowDelegate {
    private static var open = Set<ObjectIdentifier>()

    private let name: String
    private let size: NSSize
    private let minimum: NSSize?
    private let showsTitle: Bool
    private let content: () -> AnyView
    /// Called when it appears, and when it's closed, minimised or fully covered.
    private let visibilityChanged: (Bool) -> Void
    private var window: NSWindow?

    /// - Parameters:
    ///   - minimum: nil for a window that can't be resized.
    ///   - showsTitle: false leaves the room to the toolbar.
    init(
        _ name: String, size: NSSize, minimum: NSSize? = nil, showsTitle: Bool = true, visibilityChanged: @escaping (Bool) -> Void = { _ in },
        content: @escaping () -> some View
    ) {
        self.name = name
        self.size = size
        self.minimum = minimum
        self.showsTitle = showsTitle
        self.visibilityChanged = visibilityChanged
        self.content = { AnyView(content()) }
    }

    func show() {
        if window == nil {
            var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            if minimum != nil { style.insert(.resizable) }
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
            window.title = name
            window.titleVisibility = showsTitle ? .visible : .hidden
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: content())
            window.setContentSize(size)
            if let minimum { window.contentMinSize = minimum }
            window.center()
            window.setFrameAutosaveName(name)
            self.window = window
            Self.open.insert(ObjectIdentifier(self))
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func close() { window?.close() }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        visibilityChanged(window?.occlusionState.contains(.visible) ?? false)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        visibilityChanged(false)
        Self.open.remove(ObjectIdentifier(self))
        if Self.open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}
