import PerformanceCore
import SwiftUI

/// Every reading at a glance: the window's first screen.
struct OverviewView: View {
    let model: AppModel

    var body: some View {
        if let now = model.now {
            GeometryReader { area in
                ScrollView {
                    VStack(alignment: .leading, spacing: OverviewLayout.gap) {
                        OverviewStatus(model: model)
                        cards(OverviewLayout(size: area.size, now: now))
                    }
                    .frame(maxWidth: OverviewLayout.maximumWidth)
                    .padding(16)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Performance")
        } else {
            ProgressView("Taking the first readings…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("Performance")
        }
    }

    private func cards(_ layout: OverviewLayout) -> some View {
        ForEach(layout.rows, id: \.self) { row in
            HStack(alignment: .top, spacing: OverviewLayout.gap) {
                ForEach(row, id: \.self) { OverviewCard(kind: $0, model: model, graphHeight: layout.graphHeight) }
            }
            // As tall as the tallest card. The graphs in the others take up the difference.
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Which cards there are, and how they're divided into rows.
struct OverviewLayout {
    enum Card: Hashable { case cpu, memory, power, gpu, temperatures, battery, network, disk, networkAndDisk }

    static let gap: CGFloat = 12
    /// Wider cards would only stretch their graphs.
    static let maximumWidth: CGFloat = 1680

    let rows: [[Card]]
    let graphHeight: CGFloat

    init(size: CGSize, now: SystemReading) {
        let columns = size.width < 920 ? 2 : 3
        rows = Self.rows(Self.cards(now, columns: columns), columns: columns)
        // Taller in a tall window. Everything else needs about 740 points.
        graphHeight = min(260, max(56, (size.height - 740) / CGFloat(rows.count)))
    }

    /// Only what this Mac can report.
    static func cards(_ now: SystemReading, columns: Int) -> [Card] {
        var cards = [Card.cpu, .memory]
        if now.sensors.systemPower != nil { cards.append(.power) }
        if now.gpu != nil { cards.append(.gpu) }
        if !now.sensors.temperatures.isEmpty { cards.append(.temperatures) }
        // Usually part of the power card.
        if now.sensors.systemPower == nil, now.sensors.battery != nil { cards.append(.battery) }
        // These two are short, so they can share a place if that fills the last row.
        return cards + ((cards.count + 2).isMultiple(of: columns) ? [.network, .disk] : [.networkAndDisk])
    }

    /// Rows that all reach both edges, with the wider cards at the end.
    static func rows(_ cards: [Card], columns: Int) -> [[Card]] {
        let count = (cards.count + columns - 1) / columns
        var rows: [[Card]] = [], rest = cards[...]
        for index in 0..<count {
            let left = count - index
            let length = (rest.count + left - 1) / left
            rows.append(Array(rest.prefix(length)))
            rest = rest.dropFirst(length)
        }
        return rows
    }
}

// MARK: - Status

/// One sentence on how the Mac is doing, and the latest slowdown if there was one.
private struct OverviewStatus: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 24)).foregroundStyle(model.headline?.tone.color ?? .secondary)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.headline?.title ?? "Looking at what's running…").font(.title2.weight(.semibold))
                    Text(model.headline?.detail ?? "This takes a few seconds").foregroundStyle(.secondary)
                }
                .lineLimit(2)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                Text("Graphs show the past 2 minutes").font(.callout).foregroundStyle(.secondary).fixedSize()
            }
            if let incident = model.recentIncidents.first { slowdown(incident) }
        }
        .padding(.horizontal, 4)
    }

    private var symbol: String {
        switch model.headline?.tone {
        case .calm, .busy: "checkmark.circle.fill"
        case .strained: "exclamationmark.triangle.fill"
        case nil: "ellipsis.circle.fill"
        }
    }

    private func slowdown(_ incident: Incident) -> some View {
        HStack(spacing: 12) {
            Image(systemName: incident.kind.symbol)
                .foregroundStyle(incident.isOngoing ? .orange : .secondary)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text("\(Text(when(incident)).fontWeight(.semibold)) \(incident.causeText)")
                .lineLimit(2)
                .help(incident.causeText)
            Spacer(minLength: 0)
            Button("See What Happened") { model.showIncident(incident.id) }
                .help("Open this slowdown in History")
        }
    }

    /// "Short on memory at 2:02 PM."
    private func when(_ incident: Incident) -> String {
        let now = model.isDemo ? model.past.now : Date()
        let day = Calendar.current.isDate(incident.start, inSameDayAs: now) ? "" : " yesterday"
        return "\(incident.title)\(day) \(incident.isOngoing ? "since" : "at") \(HistoryFormat.time(incident.start))."
    }
}
