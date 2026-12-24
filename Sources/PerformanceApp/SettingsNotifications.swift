import AppKit
import PerformanceCore
import SwiftUI

struct NotificationSettings: View {
    @Bindable var preferences: Preferences

    var body: some View {
        if preferences.notificationsAreBlocked {
            Section { blocked }
        }
        Section {
            ForEach(Incident.Kind.allCases, id: \.self) { kind in
                Toggle(isOn: Binding($preferences.notifiedKinds, contains: kind)) {
                    // The same words as in the notification.
                    Text(Incident(kind: kind, start: .distantPast).title)
                    Text(kind.trigger)
                }
            }
            .disabled(preferences.notificationsAreBlocked)
        } header: {
            Text("Notify me about")
        } footer: {
            Text("You're not notified when the cause is the app you're using. Slowdowns are in History either way.").settingsFooter()
        }
        Section {
            if ignoredApps.isEmpty {
                Text("None").foregroundStyle(.secondary)
            }
            ForEach(ignoredApps) { app in
                LabeledContent {
                    Button("Stop Ignoring") { preferences.setIgnored(app.id, name: app.name, false) }
                        .accessibilityLabel("Stop ignoring \(app.name)")
                } label: {
                    HStack {
                        AppIcon(identity: app)
                        Text(app.name)
                    }
                }
            }
        } header: {
            Text("Ignored apps")
        } footer: {
            Text(ignoredText).settingsFooter()
        }
    }

    private var blocked: some View {
        LabeledContent {
            Button("Open System Settings") {
                if let url = Self.systemSettings { NSWorkspace.shared.open(url) }
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Notifications are turned off")
                    Text("Allow them for Performance in System Settings.").font(.subheadline).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "bell.slash.fill").foregroundStyle(.orange)
            }
        }
    }

    private var ignoredText: String {
        let meaning = "Ignored apps can be busy in the background without being reported."
        guard ignoredApps.isEmpty else { return meaning }
        return meaning + " To ignore one, click Ignore This App in its notification or in History."
    }

    private var ignoredApps: [AppIdentity] {
        preferences.ignoredApps
            .map { id, name in AppIdentity(id: id, name: name, kind: id.hasSuffix(".app") ? .app : .background, path: id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static var systemSettings: URL? {
        // No bundle id with `swift run`, which opens the list of all apps.
        let app = Bundle.main.bundleIdentifier.map { "?id=\($0)" } ?? ""
        return URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension\(app)")
    }
}

private extension Incident.Kind {
    var trigger: String {
        switch self {
        case .processor: "Your CPU is at 85% or more for 30 seconds."
        case .background: "An app you're not using keeps a CPU core busy for 5 minutes."
        case .memory: "macOS reports that memory is running low."
        case .heat: "macOS slows your Mac down to cool it."
        }
    }
}
