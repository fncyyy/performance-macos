import PerformanceCore
import SwiftUI

/// The window that lists everything running.
struct ActivityView: View {
    @Bindable var model: AppModel

    var body: some View {
        let rows = rows
        Table(rows, selection: $model.selection, sortOrder: $model.order) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { app in NameCell(app: app) }
                .width(min: 130, ideal: 140)
            TableColumn("CPU now", value: \.cpu) { app in
                Number(Headline.percent(app.cpu), isZero: app.cpu < 0.0005)
                    .help(String(format: "%.1f%% in Activity Monitor, which counts each core as 100%%", app.cpu * 100 * cores))
            }
            .width(min: 66, ideal: 72, max: 110)
            .alignment(.trailing)
            TableColumn("CPU " + Format.recorded(model.activity?.recordedSeconds ?? 0).lowercased(), value: \.cpuPastHour) { app in
                Number(app.identity == .kernel ? "–" : Headline.percent(app.cpuPastHour), isZero: app.cpuPastHour < 0.0005)
            }
            .width(min: 100, ideal: 104, max: 130)
            .alignment(.trailing)
            TableColumn("RAM", value: \.memory) { app in
                Number(Format.memory(app), isZero: app.memory == 0)
                    .help(app.memoryIsEstimate ? "At least this much. An exact figure is on its way" : "")
            }
            .width(min: 66, ideal: 72, max: 110)
            .alignment(.trailing)
        }
        .overlay {
            if model.activity == nil {
                ProgressView("Taking a first look…")
            } else if rows.isEmpty {
                if model.search.isEmpty {
                    ContentUnavailableView("Nothing here right now", systemImage: "moon.zzz")
                } else {
                    ContentUnavailableView.search(text: model.search)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            // Kept out of the toolbar, where it would be hidden in a narrow window.
            Picker("Show", selection: $model.filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { summary(rows) }
        .inspector(isPresented: isShowingDetail) {
            if let selected {
                AppDetail(app: selected, cores: cores, isDemo: model.isDemo) { model.selection = nil }
                    .inspectorColumnWidth(min: 240, ideal: 250, max: 360)
            }
        }
        .searchable(text: $model.search, prompt: "Name or description")
        .navigationTitle("Performance")
    }

    private var cores: Double { Double(model.activity?.system.cores ?? 1) }

    private var rows: [AppUsage] {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        return (model.activity?.apps ?? [])
            .filter { model.filter.includes($0) && (query.isEmpty || $0.matches(query)) }
            .sorted(by: AppUsage.order(sortKey, ascending: model.order.first?.order == .forward))
    }

    private var sortKey: AppUsage.SortKey {
        switch model.order.first?.keyPath {
        case \AppUsage.name: .name
        case \AppUsage.cpuPastHour: .cpuPastHour
        case \AppUsage.memory: .memory
        default: .cpu
        }
    }

    private var selected: AppUsage? { model.activity?.apps.first { $0.id == model.selection } }

    private var isShowingDetail: Binding<Bool> {
        Binding(get: { selected != nil }, set: { if !$0 { model.selection = nil } })
    }

    private func summary(_ rows: [AppUsage]) -> some View {
        HStack {
            if selected == nil {
                Label("Click an app for details or to quit it", systemImage: "cursorarrow.click").foregroundStyle(.primary)
            }
            Spacer()
            let processes = rows.reduce(0) { $0 + $1.members.count }
            Text("\(rows.count) items, \(processes) processes").monospacedDigit()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

private extension AppUsage {
    var subtitle: String {
        if let summary = identity.summary { return summary }
        guard identity.kind == .app else { return identity.origin }
        if isOnlyHelpers { return "Not open, but a widget or helper is running" }
        return members.count == 1 ? "1 process" : "\(members.count) processes"
    }

    func matches(_ query: String) -> Bool {
        ([name, identity.summary, identity.host].compactMap { $0 } + members.map(\.name))
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

private struct NameCell: View {
    let app: AppUsage

    var body: some View {
        HStack(spacing: 8) {
            AppIcon(identity: app.identity, size: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(app.name).lineLimit(1)
                Text(app.subtitle)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct Number: View {
    let text: String
    let isZero: Bool

    init(_ text: String, isZero: Bool) {
        self.text = text
        self.isZero = isZero
    }

    var body: some View {
        Text(text).monospacedDigit()
            .foregroundStyle(isZero ? .secondary : .primary)
    }
}
