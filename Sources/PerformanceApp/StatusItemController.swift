import AppKit
import PerformanceCore
import SwiftUI

/// The menu bar item and the panel that opens from it.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var shown: MenuBarReadout?
    private var popover: NSPopover?
    /// When the click that last closed the panel happened.
    private var closingClick: TimeInterval?

    init(model: AppModel) {
        self.model = model
        super.init()
        item.autosaveName = "Performance"
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.imagePosition = .imageOnly
        update()
    }

    private func update() {
        let readout = withObservationTracking {
            MenuBarReadout(model)
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
        // This runs every second or two, all day.
        guard readout != shown, let button = item.button else { return }
        shown = readout
        button.image = MenuBarImage.make(readout)
        button.toolTip = readout.tooltip
        button.setAccessibilityLabel("Performance")
        button.setAccessibilityValue(readout.tooltip)
    }

    // MARK: - Clicks

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.modifierFlags.contains(.control) == true { return showMenu() }
        // Clicking anywhere closes the panel, so by now this click may already have done what it's for.
        if let event, event.timestamp == closingClick { return }
        togglePanel()
    }

    private func showMenu() {
        close()
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Performance", action: #selector(openWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Performance", action: #selector(NSApplication.terminate), keyEquivalent: "q").target = NSApp
        // With a menu set, every click opens it, so it's only there for this one.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func openWindow() { model.show(.overview) }
    @objc private func openSettings() { model.showSettings() }

    // MARK: - Panel

    func togglePanel() {
        if let popover, popover.isShown { return close() }
        guard let button = item.button else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let content = NSHostingController(rootView: PanelView(model: model))
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        self.popover = popover
        model.isPanelOpen = true
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func close() { popover?.performClose(nil) }

    func popoverWillClose(_ notification: Notification) { closingClick = NSApp.currentEvent?.timestamp }

    /// Drop the views so that nothing is drawn while the panel is closed.
    func popoverDidClose(_ notification: Notification) {
        guard notification.object as? NSPopover === popover else { return }
        popover?.contentViewController = nil
        popover = nil
        model.hoveredRow = nil
        model.isPanelOpen = false
    }
}
