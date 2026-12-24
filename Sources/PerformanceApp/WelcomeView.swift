import AppKit
import SwiftUI

/// Shown once, the first time the app opens.
struct WelcomeView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Spacer(minLength: 12)
            points
            Spacer(minLength: 12)
            choices
            Spacer(minLength: 12)
            Button(action: start) { Text("Get Started").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).controlSize(.large).keyboardShortcut(.defaultAction)
            Text(missingIconText)
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        .padding(.horizontal, 32).padding(.top, 10).padding(.bottom, 14)
        .frame(width: 460)
        .frame(minHeight: 480)
    }

    private var header: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60).accessibilityHidden(true)
            Text("See what's slowing your Mac down").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("Performance lives in your menu bar and names the cause.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    private var points: some View {
        VStack(alignment: .leading, spacing: 10) {
            point("menubar.arrow.up.rectangle", "Click the numbers in your menu bar", "They open a panel with the details.")
            point("macwindow", "Open Performance for everything", "Open the app again to see every reading and app.")
            point("clock.arrow.circlepath", "It remembers slowdowns", "So you can see what caused them, even hours later.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.title2).foregroundStyle(Color.brand).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: model.preferences.openAtLogin) {
                Text("Open at login").frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).controlSize(.small)
            Divider()
            Text("Show in the menu bar")
            readouts
        }
        .padding(12)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private var readouts: some View {
        @Bindable var preferences = model.preferences
        let columns = Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(MenuBarChoice.all(model.now, preferences).filter(\.isAvailable)) { choice in
                Toggle(choice.shortName, isOn: $preferences.menuBarItems.contains(choice)).toggleStyle(.checkbox).font(.callout)
                    .disabled(choice.isMerged).help(choice.note)
            }
        }
    }

    private var missingIconText: String {
        if #available(macOS 26, *) {
            return "Not in your menu bar? Turn Performance on in System Settings > Menu Bar."
        }
        return "Not in your menu bar? It may be full. Quit another menu bar app to make room."
    }

    private func start() {
        model.commands.closeWelcome()
        model.commands.openPanel()
    }
}
