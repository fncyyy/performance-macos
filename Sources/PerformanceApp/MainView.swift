import SwiftUI

/// What the window shows: every reading, everything running, or what happened before.
struct MainView: View {
    @Bindable var model: AppModel

    var body: some View {
        Group {
            switch model.screen {
            case .overview: OverviewView(model: model)
            case .apps: ActivityView(model: model)
            case .history:
                HistoryView(model: model.past, actions: model.historyActions)
                    .safeAreaInset(edge: .top, spacing: 0) { problem }
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Show", selection: $model.screen) {
                    ForEach(Screen.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .help("Overview: live readings. Apps: everything running. History: past slowdowns")
            }
            // Next to the picker, so it stays put when a screen adds a search field or a side panel.
            ToolbarItem(placement: .navigation) {
                Button("Settings", systemImage: "gearshape") { model.showSettings() }
                    .help("Choose what the menu bar shows, units, notifications and more")
            }
        }
    }

    @ViewBuilder private var problem: some View {
        if let problem = model.historyProblem {
            VStack(spacing: 0) {
                Label("History isn't being saved, so it will be gone after you quit. \(problem)", systemImage: "exclamationmark.triangle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                Divider()
            }
            .background(.bar)
        }
    }
}
