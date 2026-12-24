import AppKit

/// The menus at the top of the screen while a window is open. Their shortcuts, such as ⌘C, don't work without them.
@MainActor
enum MainMenu {
    static func install(for model: AppModel) {
        // Leaves out "Show Tab Bar" and so on, which macOS would add to the View menu.
        NSWindow.allowsAutomaticWindowTabbing = false
        let window = windowMenu, help = helpMenu
        let main = NSMenu()
        for menu in [appMenu(model), editMenu, viewMenu(model), window, help] {
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
        }
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
    }

    private static func appMenu(_ model: AppModel) -> NSMenu {
        let hideOthers = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        return menu("Performance", [
            ActionItem("About Performance") { [weak model] in model?.showSettings(.about) },
            .separator(),
            ActionItem("Settings…", key: ",") { [weak model] in model?.showSettings() },
            .separator(),
            NSMenuItem(title: "Hide Performance", action: #selector(NSApplication.hide), keyEquivalent: "h"),
            hideOthers,
            NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications), keyEquivalent: ""),
            .separator(),
            NSMenuItem(title: "Quit Performance", action: #selector(NSApplication.terminate), keyEquivalent: "q"),
        ])
    }

    private static var editMenu: NSMenu {
        menu("Edit", [
            // Handled by whichever text field is being edited, so there is no method to point at.
            NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"),
            NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "Z"),
            .separator(),
            NSMenuItem(title: "Cut", action: #selector(NSText.cut), keyEquivalent: "x"),
            NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "Paste", action: #selector(NSText.paste), keyEquivalent: "v"),
            NSMenuItem(title: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a"),
        ])
    }

    private static func viewMenu(_ model: AppModel) -> NSMenu {
        menu("View", Screen.allCases.enumerated().map { index, screen in
            ActionItem(screen.rawValue, key: "\(index + 1)") { [weak model] in model?.show(screen) }
        })
    }

    private static var windowMenu: NSMenu {
        menu("Window", [
            NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m"),
            NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom), keyEquivalent: ""),
            NSMenuItem(title: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w"),
            .separator(),
            NSMenuItem(title: "Bring All to Front", action: #selector(NSApplication.arrangeInFront), keyEquivalent: ""),
        ])
    }

    private static var helpMenu: NSMenu {
        menu("Help", [
            ActionItem("Performance Website") { NSWorkspace.shared.open(ProjectLink.website) },
            ActionItem("Report a Problem…") { NSWorkspace.shared.open(ProjectLink.issues) },
        ])
    }

    private static func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.items = items
        return menu
    }
}

/// A menu item that runs a closure.
private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, key: String = "", run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError() }

    @objc private func choose() { run() }
}
