import AppKit
import PerformanceCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let model: AppModel
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var window: NSWindow?
    private var shownSymbol: String?
    private var notifier: Notifier?

    init(model: AppModel) { self.model = model }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "Performance"
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .small), weight: .regular)
        statusItem = item
        let notifier = Notifier(
            open: { [weak self] in self?.showHistory(selecting: $0) },
            ignore: { [weak self] in self?.model.setIgnored($0, name: $1, true) }
        )
        self.notifier = notifier
        model.notify = { [weak notifier] in notifier?.send($0) }
        model.start()
        updateStatusItem()
        // For development: `Performance --panel` starts with the panel open.
        if CommandLine.arguments.contains("--panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.togglePanel() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await model.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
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
            let ongoing = model.ongoingIncident, unseen = model.unseenIncident
            let symbol = ongoing != nil || model.headline?.tone == .strained ? "exclamationmark.triangle"
                : unseen != nil ? "clock.badge.exclamationmark"
                : cpu >= 0.7 ? "gauge.with.dots.needle.100percent"
                : cpu >= 0.3 ? "gauge.with.dots.needle.50percent" : "gauge.with.dots.needle.0percent"
            if symbol != shownSymbol {
                shownSymbol = symbol
                statusItem?.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Performance")
            }
            let title = model.showsPercentInMenuBar ? " \(Int((cpu * 100).rounded()))%" : ""
            if statusItem?.button?.title != title { statusItem?.button?.title = title }
            let tip = (ongoing ?? unseen).map { "\($0.title)\n\($0.causeText)" } ?? model.headline?.title ?? "Performance"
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
            model: model, openWindow: { [weak self] in self?.showRunning(selecting: $0) },
            openHistory: { [weak self] in self?.showHistory(selecting: $0) },
            deleteHistory: { [weak self] in self?.confirmDeletingHistory() }
        ))
        content.sizingOptions = .preferredContentSize
        popover.contentViewController = content
        self.popover = popover
        model.isPanelOpen = true
        Task { model.notificationsAreBlocked = await notifier?.isBlocked() ?? false }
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

    private func showRunning(selecting id: AppUsage.ID?) {
        if let id {
            model.filter = .all
            model.search = ""
            model.selection = id
        }
        model.screen = .running
        showWindow()
    }

    private func showHistory(selecting id: Incident.ID?) {
        model.screen = .history
        showWindow()
        if let id { model.past.show(id) }
    }

    private func confirmDeletingHistory() {
        popover?.performClose(nil)
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "Delete all history?"
        alert.informativeText = "This removes everything Performance has recorded, including past slowdowns. You can't undo this."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        notifier?.removeAll()
        Task { await model.deleteHistory() }
    }

    private func showWindow() {
        popover?.performClose(nil)
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            window.title = "Performance"
            window.titleVisibility = .hidden // Leaves room for the switch between the two screens.
            window.toolbarStyle = .unified
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentViewController = NSHostingController(rootView: MainView(model: model))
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
        model.past.clearSelection()
        model.isWindowVisible = false
        NSApp.setActivationPolicy(.accessory)
    }
}
