import AppKit
import PerformanceCore
import SwiftUI

/// Creates the parts of the app and connects them.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model: AppModel
    private var statusItem: StatusItemController?
    private var notifier: Notifier?
    private lazy var mainWindow = AppWindow(
        "Performance", size: NSSize(width: 960, height: 640), minimum: NSSize(width: 720, height: 420), showsTitle: false,
        visibilityChanged: { [model] in model.isWindowVisible = $0 }
    ) { [model] in MainView(model: model) }
    private lazy var settingsWindow = AppWindow("Settings", size: NSSize(width: 680, height: 480)) { [model] in SettingsView(model: model) }
    private lazy var welcomeWindow = AppWindow("Welcome to Performance", size: NSSize(width: 460, height: 520)) { [model] in
        WelcomeView(model: model)
    }

    init(model: AppModel) { self.model = model }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let notifier = Notifier(
            open: { [model] in model.showIncident($0) },
            ignore: { [model] in model.preferences.setIgnored($0, name: $1, true) }
        )
        self.notifier = notifier
        model.commands = AppCommands(
            showWindow: { [weak self] in self?.show(\.mainWindow) },
            showSettings: { [weak self] in
                self?.show(\.settingsWindow)
                self?.checkNotifications()
            },
            closeWelcome: { [weak self] in self?.welcomeWindow.close() },
            openPanel: { [weak self] in self?.statusItem?.togglePanel() },
            notify: { [weak notifier] in notifier?.send($0) },
            removeNotifications: { [weak notifier] in notifier?.removeAll() }
        )
        MainMenu.install(for: model)
        model.start()
        statusItem = StatusItemController(model: model)
        if !model.preferences.hasSeenWelcome {
            model.preferences.hasSeenWelcome = true
            welcomeWindow.show()
        }
        // For development: `Performance --panel` starts with the panel open.
        if CommandLine.arguments.contains("--panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.statusItem?.togglePanel() }
        }
    }

    private func show(_ window: KeyPath<AppDelegate, AppWindow>) {
        statusItem?.close()
        self[keyPath: window].show()
    }

    /// The user may have changed this in System Settings.
    func applicationDidBecomeActive(_ notification: Notification) {
        checkNotifications()
        model.preferences.refreshOpensAtLogin()
    }

    private func checkNotifications() {
        Task { model.preferences.notificationsAreBlocked = await notifier?.isBlocked() ?? false }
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
        show(\.mainWindow)
        return false
    }
}
