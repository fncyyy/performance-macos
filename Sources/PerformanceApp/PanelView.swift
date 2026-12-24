import AppKit
import PerformanceCore
import SwiftUI

/// What opens from the menu bar. Every part has a fixed height, so the panel never changes size.
struct PanelView: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if let now = model.now {
                HStack(spacing: 6) {
                    ForEach(Metric.allCases, id: \.self) { PanelTile(metric: $0, now: now, model: model) }
                }
                .padding([.horizontal, .top], PanelLayout.margin)
                PanelDetails(now: now, model: model)
                    .frame(height: PanelLayout.details, alignment: .top)
                    .padding(PanelLayout.margin)
                Divider()
                PanelSpeeds(now: now)
                Divider()
                PanelSlowdown(model: model)
            } else {
                ProgressView("Taking a first reading…").controlSize(.small)
                    .frame(maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .frame(width: PanelLayout.width, height: PanelLayout.height)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button("Open Performance") { model.show(.overview) }
                .help("See everything in a window: all apps, all sensors and past slowdowns")
            Spacer()
            Button("Settings…") { model.showSettings() }
                .help("Choose what the menu bar shows, units and notifications")
            Button("Quit") { NSApp.terminate(nil) }.help("Quit Performance")
        }
        .padding(.horizontal, PanelLayout.margin)
        .frame(height: PanelLayout.strip)
    }
}

enum PanelLayout {
    static let width: CGFloat = 360
    static let margin: CGFloat = 12
    static let tile: CGFloat = 84
    static let details: CGFloat = 356
    /// The network and disk line, the slowdown and the buttons are each this high.
    static let strip: CGFloat = 44
    static let height = tile + details + 3 * margin + 3 * (strip + 1)
}

/// One of the four numbers at the top. Choosing it shows its details below.
private struct PanelTile: View {
    let metric: Metric
    let now: SystemReading
    let model: AppModel

    private var isSelected: Bool { model.metric == metric }

    var body: some View {
        let note = PanelText.note(metric, now, model.preferences.memoryFormat, model.preferences.temperatureUnit)
        let main = PanelText.main(metric, now, model.preferences.memoryFormat)
        Button { model.metric = metric } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(metric.rawValue)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isSelected ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.secondary))
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(main.number).font(.system(size: 22, weight: .semibold)).monospacedDigit()
                    Text(main.unit).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
                .padding(.top, 1)
                gauge.frame(height: 10)
                Text(note ?? " ").font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary)
                    .padding(.top, 3)
            }
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: PanelLayout.tile)
            .modifier(PanelTileBackground(isSelected: isSelected, isHovered: model.hoveredRow == hoverID))
        }
        .buttonStyle(.plain)
        .modifier(PanelHover(id: hoverID, model: model))
        .help("Show \(metric.rawValue) details")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.rawValue)
        .accessibilityValue([main.number + " " + main.unit, note].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Shows details below")
        .accessibilityAction { model.metric = metric }
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var hoverID: String { "tile " + metric.rawValue }

    @ViewBuilder private var gauge: some View {
        switch metric {
        case .cpu: BarGauge(value: now.cpu, color: now.cpuLevel.color)
        case .gpu: BarGauge(value: now.gpu ?? 0)
        case .memory: BarGauge(value: now.memoryUse, color: now.memoryLevel.color)
        // Power has no maximum to measure against, so this shows where it's been instead.
        case .power: LineGraph(points: model.live.points { $0.sensors.systemPower }, maximum: nil)
        }
    }
}

private struct PanelTileBackground: ViewModifier {
    let isSelected: Bool
    let isHovered: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        let fill = isSelected ? Color.brand.opacity(0.14) : Color.primary.opacity(isHovered ? 0.11 : 0.05)
        content
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(isSelected ? Color.brand : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1))
            .contentShape(shape)
    }
}

/// Network and disk, in the same four columns as the tiles.
private struct PanelSpeeds: View {
    let now: SystemReading

    var body: some View {
        HStack(spacing: 6) {
            speed("Download", now.networkIn, "Coming in over the network, for all apps together")
            speed("Upload", now.networkOut, "Going out over the network, for all apps together")
            speed("Disk read", now.diskRead, "Read from disks, for all apps together")
            speed("Disk write", now.diskWrite, "Written to disks, for all apps together")
        }
        .padding(.horizontal, PanelLayout.margin)
        .frame(height: PanelLayout.strip)
    }

    private func speed(_ label: String, _ rate: Double, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            Text(Format.rate(rate)).font(.system(size: 12, weight: .medium)).monospacedDigit()
        }
        .lineLimit(1)
        .padding(.leading, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(help)
        .accessibilityElement(children: .combine)
    }
}

/// The latest slowdown of the past day.
private struct PanelSlowdown: View {
    let model: AppModel

    var body: some View {
        Group {
            if let incident = model.recentIncidents.first {
                PanelRow(id: incident.id.uuidString, height: 36, model: model) { model.showIncident(incident.id) } content: {
                    Image(systemName: incident.kind.symbol)
                        .foregroundStyle(incident.isOngoing ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(incident.title).font(.system(size: 12, weight: .medium))
                        Text(incident.causeText).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(when(incident)).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                .help("Show what happened. \(incident.causeText)")
            } else {
                Text("No slowdowns in the past 24 hours").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, PanelLayout.margin - PanelLayout.rowInset)
        .frame(height: PanelLayout.strip)
    }

    private func when(_ incident: Incident) -> String {
        if incident.isOngoing { return "Now" }
        let now = model.isDemo ? model.past.now : Date()
        return Calendar.current.isDate(incident.start, inSameDayAs: now) ? HistoryFormat.time(incident.start) : "Yesterday"
    }
}
