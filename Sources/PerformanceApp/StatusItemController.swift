import AppKit
import PerformanceCore
import SwiftUI

/// The menu bar item and the panel that opens from it.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var popover: NSPopover?

    init(model: AppModel) {
        self.model = model
        super.init()
        item.autosaveName = "Performance"
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.imagePosition = .imageLeading
        update()
    }

    private func update() {
        withObservationTracking {
            item.button?.image = NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "Performance")
            item.button?.title = model.now.map { " " + Headline.percent($0.cpu) } ?? ""
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }
    }

    @objc func togglePanel() {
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

    /// Drop the views so that nothing is drawn while the panel is closed.
    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
        popover = nil
        model.isPanelOpen = false
    }
}
