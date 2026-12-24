import PerformanceCore
import UserNotifications

/// Tells the user about a slowdown, at most once each.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    private static let category = "background", ignoreAction = "ignore"
    /// The same app doing the same thing again isn't news for a while.
    private static let cooldown: TimeInterval = 30 * 60

    private let open: (Incident.ID) -> Void
    private let ignore: (_ id: String, _ name: String) -> Void
    private var lastSent: [String: Date] = [:]
    /// Nil outside an app bundle, such as with `swift run`, where asking for it would crash.
    private let center = Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()

    init(open: @escaping (Incident.ID) -> Void, ignore: @escaping (_ id: String, _ name: String) -> Void) {
        self.open = open
        self.ignore = ignore
        super.init()
        center?.delegate = self
        center?.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.category,
                actions: [UNNotificationAction(identifier: Self.ignoreAction, title: "Ignore This App")], intentIdentifiers: []
            ),
        ])
    }

    /// macOS asks the user for permission the first time, when it's clear what it's for.
    func send(_ incident: Incident) {
        guard let center else { return }
        let app = incident.cause.verdict == .main ? incident.cause.named.first : nil
        let key = "\(incident.kind.rawValue) \(app?.id ?? "")"
        if let last = lastSent[key], abs(incident.start.timeIntervalSince(last)) < Self.cooldown { return }
        lastSent[key] = incident.start

        let content = UNMutableNotificationContent()
        content.title = incident.title
        content.body = [incident.causeText, incident.evidenceText].compactMap { $0 }.joined(separator: "\n")
        content.userInfo = ["incident": incident.id.uuidString]
        if incident.kind == .background, let app {
            content.categoryIdentifier = Self.category
            content.userInfo["app"] = app.id
            content.userInfo["name"] = app.name
        }
        let request = UNNotificationRequest(identifier: incident.id.uuidString, content: content, trigger: nil)
        Task {
            guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
            try? await center.add(request)
        }
    }

    /// Whether the user, or macOS, has turned this app's notifications off.
    func isBlocked() async -> Bool { await center?.notificationSettings().authorizationStatus == .denied }

    func removeAll() { center?.removeAllDeliveredNotifications() }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let action = response.actionIdentifier
        let incident = (info["incident"] as? String).flatMap(UUID.init)
        let app = info["app"] as? String, name = info["name"] as? String
        await MainActor.run {
            if action == Self.ignoreAction {
                if let app { ignore(app, name ?? app) }
            } else if action == UNNotificationDefaultActionIdentifier, let incident {
                open(incident)
            }
        }
    }

    /// Without this, nothing is shown while the app's own window is in front.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .list] }
}
