import AppKit
import PerformanceCore
import SwiftUI

/// What History can do with an app. The window supplies these.
struct HistoryActions {
    var canQuit: (AppIdentity) -> Bool
    var quit: (AppIdentity) -> Void
    /// Jumps to the live list.
    var showInList: (AppIdentity) -> Void
    var isIgnored: (AppIdentity) -> Bool
    var setIgnored: (AppIdentity, Bool) -> Void
}

/// Everything known about one incident, and what to do about it.
struct IncidentDetail: View {
    let incident: Incident
    let model: HistoryModel
    let actions: HistoryActions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(incident.title, systemImage: incident.kind.symbol)
                        .font(.headline)
                    Text(HistoryFormat.when(incident, now: model.now)).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(incident.causeText).font(.title2.weight(.semibold))
                    if let evidence = incident.evidenceText { Text(evidence).foregroundStyle(.secondary) }
                }
                if !incident.cause.apps.isEmpty { Evidence(incident: incident) }
                ViewThatFits(in: .horizontal) {
                    HStack { quit; others }
                    VStack(alignment: .leading) {
                        quit
                        HStack { others }
                    }
                    VStack(alignment: .leading) { quit; others }
                }
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 620, alignment: .leading)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("Details")
    }

    @ViewBuilder private var quit: some View {
        let apps = incident.cause.named.filter(actions.canQuit)
        if apps.count == 1 {
            Button("Quit \(HistoryFormat.shortened(apps[0].name))") { actions.quit(apps[0]) }.help("Quit \(apps[0].name)")
        } else if !apps.isEmpty {
            Menu("Quit") { ForEach(apps) { app in Button(app.name) { actions.quit(app) } } }.fixedSize()
        }
    }

    @ViewBuilder private var others: some View {
        let apps = incident.cause.named
        if apps.count == 1 {
            Button("See It Running Now") { actions.showInList(apps[0]) }
        } else if !apps.isEmpty {
            Menu("See Running Now") { ForEach(apps) { app in Button(app.name) { actions.showInList(app) } } }.fixedSize()
        }
        if incident.kind == .background, let app = apps.first {
            let isIgnored = actions.isIgnored(app)
            Button(isIgnored ? "Stop Ignoring" : "Ignore This App") { actions.setIgnored(app, !isIgnored) }
                .help(isIgnored ? "Report \(app.name) again when it's busy in the background"
                    : "Don't report \(app.name) when it's busy in the background")
        }
        Button(model.copiedIncident == incident.id ? "Copied" : "Copy Report") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(incident.report(now: model.now), forType: .string)
            model.copiedIncident = incident.id
        }
    }
}

/// Each app's use before and during the incident.
private struct Evidence: View {
    let incident: Incident

    var body: some View {
        let shares = incident.cause.apps
        let largest = shares.flatMap { [$0.before ?? 0, $0.during] }.max() ?? 0
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            GridRow {
                Text(incident.kind == .memory ? "Memory" : "Processor").gridCellColumns(2)
                key("Before", .secondary)
                key("During", .brand)
            }
            .font(.callout).foregroundStyle(.secondary)
            Divider().gridCellUnsizedAxes(.horizontal)
            ForEach(Array(shares.enumerated()), id: \.element.id) { index, share in
                GridRow {
                    HStack(spacing: 8) {
                        AppIcon(identity: share.app)
                        Text(share.app.name).lineLimit(1)
                            .fontWeight(index < incident.cause.count ? .semibold : .regular)
                    }
                    .frame(minWidth: 150, maxWidth: 220, alignment: .leading)
                    .help(share.app.name)
                    bars(share, largest: largest)
                    number(share.before)
                        .foregroundStyle(.secondary)
                        .help(share.before == nil ? "Nothing was recorded to compare with" : "")
                    number(share.during)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(share.app.name)
                .accessibilityValue("\(share.before.map { "\(text($0)) before, " } ?? "")\(text(share.during)) during")
            }
        }
    }

    private func key(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 10, height: 4)
            Text(label)
        }
        .fixedSize()
        .gridColumnAlignment(.trailing)
    }

    private func bars(_ share: Cause.Share, largest: Double) -> some View {
        GeometryReader { area in
            VStack(alignment: .leading, spacing: 2) {
                bar(share.before ?? 0, of: largest, in: area.size.width, .secondary)
                bar(share.during, of: largest, in: area.size.width, .brand)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(minWidth: 40, maxWidth: .infinity)
        .frame(height: 20)
        .accessibilityHidden(true)
    }

    private func bar(_ value: Double, of largest: Double, in width: CGFloat, _ color: Color) -> some View {
        Capsule().fill(color)
            .frame(width: largest > 0 && value > 0 ? max(2, width * value / largest) : 0, height: 4)
    }

    private func number(_ value: Double?) -> some View {
        Text(value.map(text) ?? "–").monospacedDigit().fixedSize()
    }

    private func text(_ value: Double) -> String {
        incident.kind == .memory ? Format.memory(UInt64(max(0, value))) : Headline.percent(value)
    }
}

extension Incident.Kind {
    var symbol: String {
        switch self {
        case .processor: "cpu"
        case .background: "gearshape.2"
        case .memory: "memorychip"
        case .heat: "thermometer.high"
        }
    }
}

/// Dates and lengths in words.
enum HistoryFormat {
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "\(Int(seconds.rounded())) sec" }
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
    }

    /// "Today", "Yesterday" or "Monday, December 21".
    static func day(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day
        return switch days {
        case 0: "Today"
        case 1: "Yesterday"
        default: date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        }
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "Today, 2:02 PM to 2:09 PM", naming the second day only if it differs.
    static func period(_ start: Date, _ end: Date, now: Date, calendar: Calendar = .current) -> String {
        let last = calendar.isDate(start, inSameDayAs: end) ? time(end) : "\(day(end, now: now, calendar: calendar)), \(time(end))"
        return "\(day(start, now: now, calendar: calendar)), \(time(start)) to \(last)"
    }

    static func when(_ incident: Incident, now: Date, calendar: Calendar = .current) -> String {
        let length = duration(incident.duration(until: now))
        guard let end = incident.end else {
            let isToday = calendar.isDate(incident.start, inSameDayAs: now)
            let start = isToday ? time(incident.start) : "\(day(incident.start, now: now, calendar: calendar)), \(time(incident.start))"
            return "Happening now, since \(start) (\(length) so far)"
        }
        return "\(period(incident.start, end, now: now, calendar: calendar)) (\(length))"
    }

    /// Keeps button titles a sensible length.
    static func shortened(_ name: String) -> String { name.count > 28 ? name.prefix(26).trimmingCharacters(in: .whitespaces) + "…" : name }
}
