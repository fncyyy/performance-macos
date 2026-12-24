import PerformanceCore
import SwiftUI

/// What opens from the menu bar.
struct PanelView: View {
    @Bindable var model: AppModel
    let openWindow: (AppUsage.ID?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let activity = model.activity, let headline = model.headline {
                header(headline)
                processor(activity.system, color: headline.tone.color)
                readings(activity.system)
                Divider().padding(.horizontal, 16)
                ranked(activity)
            } else {
                ProgressView("Taking a first look…").controlSize(.small)
                    .frame(maxWidth: .infinity).padding(.vertical, 80)
            }
            Divider()
            footer
        }
        .frame(width: 340)
    }

    private func header(_ headline: Headline) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(headline.title).font(.title3.weight(.semibold))
            Text(headline.detail).font(.callout).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding([.horizontal, .top], 16)
        .accessibilityElement(children: .combine)
    }

    private func processor(_ system: SystemReading, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HistoryGraph(history: model.history, color: color).frame(height: 44)
            HStack {
                Text("Processor").foregroundStyle(.secondary)
                Spacer()
                Text(Headline.percent(system.cpu)).monospacedDigit()
            }
            .font(.callout)
            .accessibilityElement(children: .combine)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    private func readings(_ system: SystemReading) -> some View {
        VStack(spacing: 6) {
            if let gpu = system.gpu { row("Graphics", Headline.percent(gpu)) }
            row("Memory", "\(Format.memory(system.memoryUsed)) of \(Format.memory(system.memoryTotal))", note: pressure(system.pressure))
            row("Disk", "\(Format.rate(system.diskRead)) read, \(Format.rate(system.diskWrite)) written")
            row("Network", "\(Format.rate(system.networkIn)) in, \(Format.rate(system.networkOut)) out")
            row("Heat", heat(system.thermal), warns: system.thermal >= .serious)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }

    private func row(_ label: String, _ value: String, note: String? = nil, warns: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let note { Text(note).foregroundStyle(.orange) }
            Text(value).monospacedDigit().foregroundStyle(warns ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func pressure(_ pressure: MemoryPressure) -> String? {
        switch pressure {
        case .normal: nil
        case .warning: "Low"
        case .critical: "Very low"
        }
    }

    private func heat(_ level: ThermalLevel) -> String {
        switch level {
        case .normal: "Normal"
        case .fair: "A little warm"
        case .serious: "Hot, slowing down"
        case .critical: "Very hot, slowing down"
        }
    }

    private func ranked(_ activity: Activity) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Using the most").font(.headline)
                Spacer()
                Picker("Rank by", selection: $model.ranking) {
                    ForEach(Ranking.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
            }
            .padding(.horizontal, 16)

            VStack(spacing: 0) {
                ForEach(model.ranking == .processor ? activity.busiest(5) : activity.largest(5)) { app in
                    PanelRow(
                        app: app, model: model, value: model.ranking == .processor ? Headline.percent(app.cpu) : Format.memory(app)
                    ) { openWindow(app.id) }
                }
            }
            .padding(.horizontal, 8)
        }
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var footer: some View {
        HStack {
            Button("See Everything Running") { openWindow(nil) }
            Spacer()
            Menu {
                Toggle("Show Percentage in Menu Bar", isOn: $model.showsPercentInMenuBar)
                Toggle("Open at Login", isOn: Binding(get: { model.opensAtLogin }, set: { model.setOpensAtLogin($0) }))
                Divider()
                Button("Quit Performance") { NSApp.terminate(nil) }
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .labelStyle(.iconOnly).menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct PanelRow: View {
    let app: AppUsage
    let model: AppModel
    let value: String
    let action: () -> Void

    private var isHovered: Bool { model.hoveredApp == app.id }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                AppIcon(identity: app.identity)
                Text(app.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(value).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { model.hoveredApp = app.id } else if isHovered { model.hoveredApp = nil }
        }
        .help(app.identity.summary ?? app.identity.origin)
        .accessibilityElement(children: .combine)
    }
}
