import PerformanceCore
import SwiftUI

/// What opens from the menu bar.
struct PanelView: View {
    @Bindable var model: AppModel
    let openWindow: (AppUsage.ID?) -> Void
    let openHistory: (Incident.ID?) -> Void
    let deleteHistory: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let activity = model.activity, let headline = model.headline {
                header(headline)
                processor(activity.system, color: headline.tone.color)
                readings(activity.system)
                Divider().padding(.horizontal, 16)
                slowdowns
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

    private var slowdowns: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Slowdowns").font(.headline)
                Spacer()
                Button("Show History") { openHistory(nil) }.controlSize(.small)
            }
            .padding(.horizontal, 16)
            if model.recentIncidents.isEmpty {
                Text("None recorded in the past 24 hours").font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.bottom, 6)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.recentIncidents.prefix(2)) { incident in
                        PanelRow(id: incident.id.uuidString, height: 40, model: model) { openHistory(incident.id) } content: {
                            Image(systemName: incident.kind.symbol)
                                .foregroundStyle(incident.isOngoing ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(incident.title)
                                Text(incident.causeText).font(.caption).foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(when(incident))
                                .monospacedDigit().foregroundStyle(.secondary).fixedSize()
                        }
                        .help(incident.causeText)
                    }
                }
                .padding(.horizontal, 8)
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private func when(_ incident: Incident) -> String {
        if incident.isOngoing { return "Now" }
        return Calendar.current.isDate(incident.start, inSameDayAs: model.isDemo ? model.past.now : Date()) ? HistoryFormat.time(incident.start) : "Yesterday"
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
                    PanelRow(id: app.id, height: 28, model: model) { openWindow(app.id) } content: {
                        AppIcon(identity: app.identity)
                        Text(app.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(model.ranking == .processor ? Headline.percent(app.cpu) : Format.memory(app))
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    .help(app.identity.summary ?? app.identity.origin)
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
                if model.notificationsAreBlocked {
                    Button("Turn On Notifications in System Settings…") {
                        let id = Bundle.main.bundleIdentifier ?? ""
                        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")
                            .map { _ = NSWorkspace.shared.open($0) }
                    }
                }
                Menu("Notify Me About") {
                    ForEach(Incident.Kind.allCases, id: \.self) { kind in
                        Toggle(kind.setting, isOn: Binding(
                            get: { !model.mutedKinds.contains(kind.rawValue) },
                            set: { if $0 { model.mutedKinds.remove(kind.rawValue) } else { model.mutedKinds.insert(kind.rawValue) } }
                        ))
                    }
                }
                .disabled(model.notificationsAreBlocked)
                if !model.ignoredApps.isEmpty {
                    Menu("Ignored Apps") {
                        ForEach(model.ignoredApps.sorted { $0.value < $1.value }, id: \.key) { app in
                            Button("Stop Ignoring \(app.value)") { model.setIgnored(app.key, name: app.value, false) }
                        }
                    }
                }
                Button("Delete All History…", action: deleteHistory)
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

private extension Incident.Kind {
    var setting: String {
        switch self {
        case .processor: "An Overloaded Processor"
        case .background: "Apps Busy in the Background"
        case .memory: "Running Short on Memory"
        case .heat: "Slowing Down from Heat"
        }
    }
}

private struct PanelRow<Content: View>: View {
    let id: String
    let height: CGFloat
    let model: AppModel
    let action: () -> Void
    @ViewBuilder let content: Content

    private var isHovered: Bool { model.hoveredRow == id }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { content }
                .padding(.horizontal, 8)
                .frame(height: height)
                .background(isHovered ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { model.hoveredRow = id } else if isHovered { model.hoveredRow = nil }
        }
        .accessibilityElement(children: .combine)
    }
}
