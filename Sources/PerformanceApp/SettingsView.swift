import SwiftUI

/// The settings window: panes on the left, the chosen one on the right. Every change applies at once.
struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: $model.settingsPane) { pane in
                Label { Text(pane.rawValue) } icon: { PaneIcon(pane: pane) }
            }
            .navigationSplitViewColumnWidth(180)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            Form { content }
                .formStyle(.grouped)
                .safeAreaInset(edge: .top, spacing: 0) { preview }
                .navigationTitle(model.settingsPane.rawValue)
        }
        .frame(width: 680)
        .frame(minHeight: 440)
    }

    /// Stays in place, so that it's in sight of every toggle.
    @ViewBuilder private var preview: some View {
        if model.settingsPane == .menuBar {
            VStack(alignment: .leading, spacing: 6) {
                Text("Preview").font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
                MenuBarPreview(readout: MenuBarReadout(model, showsSlowdowns: false))
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 14)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.settingsPane {
        case .general: GeneralSettings(preferences: model.preferences, now: model.now)
        case .menuBar: MenuBarSettings(preferences: model.preferences, now: model.now)
        case .notifications: NotificationSettings(preferences: model.preferences)
        case .history: HistorySettings(problem: model.historyProblem, delete: model.deleteHistory)
        case .about: AboutSettings()
        }
    }
}

private struct PaneIcon: View {
    let pane: SettingsPane

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 5))
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch pane {
        case .general: "gearshape.fill"
        case .menuBar: "menubar.rectangle"
        case .notifications: "bell.fill"
        case .history: "clock.fill"
        case .about: "info"
        }
    }

    private var color: Color {
        switch pane {
        case .general, .about: .gray
        case .menuBar: .blue
        case .notifications: .red
        case .history: .brand
        }
    }
}

extension Preferences {
    var openAtLogin: Binding<Bool> { Binding(get: { self.opensAtLogin }, set: { self.setOpensAtLogin($0) }) }
}

extension Binding where Value == Bool {
    /// Whether a set contains something, for a toggle.
    @MainActor init<Element: Sendable>(_ set: Binding<Set<Element>>, contains element: Element) {
        self.init(
            get: { set.wrappedValue.contains(element) },
            set: { if $0 { set.wrappedValue.insert(element) } else { set.wrappedValue.remove(element) } }
        )
    }
}
