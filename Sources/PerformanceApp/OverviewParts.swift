import Observation
import PerformanceCore
import SwiftUI

/// What the pointer is doing on the Overview screen.
@MainActor @Observable
final class OverviewState {
    static let shared = OverviewState()
    var hoveredApp: String?
    var showsSensors = false
}

/// The box around every card.
struct CardBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.primary.opacity(0.035), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.08)) }
            .accessibilityElement(children: .contain)
    }
}

/// The name of a card, with a few words when something needs attention.
struct CardTitle: View {
    let title: String
    let symbol: String
    var level = Level.normal
    var warning = ""

    var body: some View {
        HStack(spacing: 8) {
            Label(title, systemImage: symbol).font(.headline).labelStyle(CardLabelStyle())
                .accessibilityAddTraits(.isHeader)
            if level > .normal {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.medium)).foregroundStyle(level.color).labelStyle(CardLabelStyle())
            }
        }
        .lineLimit(1)
        .frame(minHeight: 20)
    }
}

/// The default style leaves more room than a small card has.
private struct CardLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.frame(minWidth: 16)
            configuration.title
        }
    }
}

/// The number a card is about.
struct CardValue: View {
    let value: String
    var detail = ""
    var level = Level.normal

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(value).font(.system(size: 28, weight: .semibold)).monospacedDigit()
                .foregroundStyle(level > .normal ? level.color : .primary)
            Text(detail).font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}

/// A name with its value at the right.
struct CardRow: View {
    let name: String
    let value: String
    var help = ""

    init(_ name: String, _ value: String, help: String = "") {
        self.name = name
        self.value = value
        self.help = help
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).monospacedDigit()
        }
        .font(.callout)
        .lineLimit(1)
        .contentShape(.rect)
        .help(help)
        .accessibilityElement(children: .combine)
    }
}

/// One or two lines over the past two minutes, with the scale at the right.
struct CardGraph: View {
    struct Line {
        var points: [LineGraph.Point]
        var color: Color
    }

    let lines: [Line]
    /// The value at the top edge.
    var maximum = 1.0
    var top = "100%"
    var bottom = "0%"
    let height: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                ForEach(lines.indices, id: \.self) { index in
                    LineGraph(points: lines[index].points, maximum: maximum, color: lines[index].color)
                }
            }
            .overlay(alignment: .top) { edge }
            .overlay(alignment: .bottom) { edge }
            VStack(alignment: .leading) {
                Text(top)
                Spacer(minLength: 0)
                Text(bottom)
            }
            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            // Wide enough for most labels, so the graph keeps its width when the scale changes.
            .frame(minWidth: 34, alignment: .leading)
        }
        .frame(minHeight: height, idealHeight: height, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    private var edge: some View { Color.primary.opacity(0.12).frame(height: 1) }

    /// The next 1, 2 or 5 followed by zeros.
    static func roundScale(above value: Double, atLeast minimum: Double) -> Double {
        let value = max(value, minimum)
        let unit = pow(10, floor(log10(value)))
        return ([1, 2, 5].first { $0 * unit >= value } ?? 10) * unit
    }
}

/// The three apps using the most of something. Clicking one opens its details.
struct CardApps: View {
    let model: AppModel
    let metric: Metric

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Using the most \(metric.rawValue)").foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("All Apps") { showAll() }
                    .buttonStyle(.plain).foregroundStyle(Color.brand)
                    .help("See everything that's running, sorted by \(metric.rawValue) use")
            }
            .font(.callout)
            VStack(spacing: 0) {
                ForEach(apps) { CardAppRow(app: $0, value: value($0), id: "\(metric.rawValue) \($0.id)", model: model) }
            }
            // The rows reach a little past the text, for the highlight.
            .padding(.horizontal, -4)
            .frame(minHeight: 3 * CardAppRow.height, alignment: .top)
        }
    }

    private var apps: [AppUsage] {
        guard let activity = model.activity else { return [] }
        return metric == .memory ? activity.largest(3) : activity.busiest(3)
    }

    private func value(_ app: AppUsage) -> String { metric == .memory ? Format.memory(app) : Headline.percent(app.cpu) }

    private func showAll() {
        let key = metric == .memory ? KeyPathComparator(\AppUsage.memory, order: .reverse) : KeyPathComparator(\AppUsage.cpu, order: .reverse)
        model.order = [key]
        model.show(.apps)
    }
}

private struct CardAppRow: View {
    static let height: CGFloat = 24

    let app: AppUsage
    let value: String
    let id: String
    let model: AppModel
    private var state: OverviewState { .shared }

    var body: some View {
        Button { model.showApp(app.id) } label: {
            HStack(spacing: 8) {
                AppIcon(identity: app.identity, size: 16)
                Text(app.name).truncationMode(.middle)
                Spacer(minLength: 0)
                Text(value).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 4)
            .frame(height: Self.height)
            .background(Color.primary.opacity(state.hoveredApp == id ? 0.08 : 0), in: .rect(cornerRadius: 5))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isInside in
            if isInside { state.hoveredApp = id } else if state.hoveredApp == id { state.hoveredApp = nil }
        }
        .help("\(app.name): \(app.identity.summary ?? app.identity.origin). Click for details")
    }
}

/// How busy each core of one kind is, as a row of small bars.
struct CoreBars: View {
    let name: String
    let cores: [CoreUse]
    let help: String

    var body: some View {
        HStack(spacing: 8) {
            Text(name).foregroundStyle(.secondary).frame(width: 114, alignment: .leading)
            GeometryReader { area in
                let gap: CGFloat = cores.count > 12 ? 2 : 4
                let width = (area.size.width + gap) / CGFloat(cores.count) - gap
                bars(area.size.height, width: width, step: width + gap) { _ in 1 }.fill(.quaternary)
                bars(area.size.height, width: width, step: width + gap) { max(0.08, min(1, $0.use)) }.fill(Color.brand)
            }
            .frame(height: 16)
            Text(Format.percent(average)).monospacedDigit().frame(width: 36, alignment: .trailing)
        }
        .font(.callout)
        .lineLimit(1)
        .contentShape(.rect)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue("\(Format.percent(average)) on average")
    }

    private var average: Double { cores.map(\.use).reduce(0, +) / Double(max(1, cores.count)) }

    private func bars(_ height: CGFloat, width: CGFloat, step: CGFloat, share: (CoreUse) -> Double) -> Path {
        Path { path in
            for (index, core) in cores.enumerated() {
                let filled = height * share(core)
                let bar = CGRect(x: CGFloat(index) * step, y: height - filled, width: width, height: filled)
                path.addRoundedRect(in: bar, cornerSize: CGSize(width: 1.5, height: 1.5))
            }
        }
    }
}
