import PerformanceCore
import SwiftUI

extension PanelLayout {
    /// How far a row's highlight reaches past its content.
    static let rowInset: CGFloat = 8
}

struct PanelHover: ViewModifier {
    let id: String
    let model: AppModel

    func body(content: Content) -> some View {
        content.onHover { inside in
            if inside { model.hoveredRow = id } else if model.hoveredRow == id { model.hoveredRow = nil }
        }
    }
}

/// A row that opens something, which the arrow at the end says.
struct PanelRow<Content: View>: View {
    let id: String
    let height: CGFloat
    let model: AppModel
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                content
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, PanelLayout.rowInset)
            .frame(height: height)
            .background(Color.primary.opacity(model.hoveredRow == id ? 0.1 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(PanelHover(id: id, model: model))
        .accessibilityElement(children: .combine)
    }
}

/// What the graph below it shows, with the current value or a control at the end.
struct PanelTitle<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            trailing
        }
        .lineLimit(1)
        .frame(height: 20)
    }
}

/// The past two minutes, with the scale beside it so that the line never runs through the text.
struct PanelGraph: View {
    let points: [LineGraph.Point]
    var maximum = 1.0
    var top = "100%"
    var bottom = "0%"
    var color = Color.brand
    let height: CGFloat

    var body: some View {
        HStack(spacing: 4) {
            LineGraph(points: points, maximum: maximum, color: color)
                .background { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1) }
                .background(Color.primary.opacity(0.05))
                .clipShape(.rect(cornerRadius: 6))
            VStack(alignment: .trailing) {
                Text(top)
                Spacer(minLength: 0)
                Text(bottom)
            }
            .font(.system(size: 10)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
            .frame(width: 38, alignment: .trailing)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// A label with its value at the other end.
struct PanelFact: View {
    let label: String
    let value: String
    var level = Level.normal

    init(_ label: String, _ value: String, level: Level = .normal) {
        self.label = label
        self.value = value
        self.level = level
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).monospacedDigit()
                .foregroundStyle(level == .normal ? AnyShapeStyle(.primary) : AnyShapeStyle(level.color))
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .frame(height: 20)
        .accessibilityElement(children: .combine)
    }
}

/// The five apps using the most of something.
struct PanelApps: View {
    static let height: CGFloat = 20 + 5 * 24

    let title: String
    /// Nil until the first look at every process is done.
    let apps: [AppUsage]?
    let model: AppModel
    let value: (AppUsage) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 13, weight: .semibold)).frame(height: 20)
            if let apps {
                ForEach(apps) { app in
                    PanelRow(id: app.id, height: 24, model: model) { model.showApp(app.id) } content: {
                        AppIcon(identity: app.identity, size: 18)
                        Text(app.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(value(app)).monospacedDigit().fixedSize()
                    }
                    .font(.system(size: 12))
                    .help("Show \(app.name) in the list of apps. \(app.identity.summary ?? app.identity.origin)")
                }
                .padding(.horizontal, -PanelLayout.rowInset)
            } else {
                ProgressView("Looking at your apps…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: Self.height, alignment: .top)
    }
}
