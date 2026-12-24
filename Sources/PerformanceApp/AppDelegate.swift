import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let model: AppModel
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var window: NSWindow?
    private var shownSymbol: String?

    init(model: AppModel) { self.model = model }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "Performance"
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .regular)
        statusItem = item
        model.start()
        updateStatusItem()
        // For development: `Performance --panel` starts with the panel open.
        if CommandLine.arguments.contains("--panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.togglePanel() }
        }
    }

    /// Opening the app again, from Finder for example, shows the window even if the menu bar is full.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    // MARK: - Menu bar

    private func updateStatusItem() {
        withObservationTracking {
            let cpu = model.activity?.system.cpu ?? 0
            let strained = model.headline?.tone == .strained
            let symbol = strained ? "exclamationmark.triangle"
                : cpu >= 0.7 ? "gauge.with.dots.needle.100percent"
                : cpu >= 0.3 ? "gauge.with.dots.needle.50percent" : "gauge.with.dots.needle.0percent"
            if symbol != shownSymbol {
                shownSymbol = symbol
                statusItem?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Performance")
            }
            let title = model.showsPercentInMenuBar ? " \(Int((cpu * 100).rounded()))%" : ""
            if statusItem?.button?.title != title { statusItem?.button?.title = title }
            let tip = model.headline?.title ?? "Performance"
            if statusItem?.button?.toolTip != tip { statusItem?.button?.toolTip = tip }
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateStatusItem() }
        }
    }

    @objc private func togglePanel() {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = statusItem?.button else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let content = NSHostingController(rootView: PanelView(
            model: model, openWindow: { [weak self] in self?.showWindow(selecting: $0) }
        ))
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        self.popover = popover
        model.isPanelOpen = true
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    /// Drop the views so that nothing is drawn while the panel is closed.
    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
        popover = nil
        model.isPanelOpen = false
    }

    // MARK: - Window

    func showWindow(selecting id: String? = nil) {
        popover?.performClose(nil)
        if let id { model.selection = id }
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            window.title = "Performance"
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: ActivityView(model: model))
            window.setContentSize(NSSize(width: 960, height: 600))
            window.contentMinSize = NSSize(width: 720, height: 380)
            window.center()
            window.setFrameAutosaveName("Activity")
            self.window = window
        }
        // Show in the Dock and app switcher only while there is a window to switch to.
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// A window that is minimised or fully covered doesn't need frequent updates.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        model.isWindowVisible = window?.occlusionState.contains(.visible) ?? false
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        model.selection = nil
        model.isWindowVisible = false
        NSApp.setActivationPolicy(.accessory)
    }
}
