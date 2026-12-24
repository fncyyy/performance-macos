import PerformanceCore
import SwiftUI

/// How much attention a number deserves. The accent color means normal, so any other color stands out.
enum Level: Comparable {
    case normal, high, critical

    var color: Color {
        switch self {
        case .normal: .brand
        case .high: .orange
        case .critical: .red
        }
    }
}

/// A line over the past two minutes, newest at the right edge.
struct LineGraph: View {
    struct Point: Equatable {
        var date: Date
        var value: Double
    }

    let points: [Point]
    /// The value at the top edge. Nil fits the highest one.
    var maximum: Double? = 1
    var color = Color.brand

    var body: some View {
        GeometryReader { area in
            let line = line(in: area.size)
            if line.count > 1, let first = line.first, let last = line.last {
                Path { path in
                    path.move(to: CGPoint(x: first.x, y: area.size.height))
                    line.forEach { path.addLine(to: $0) }
                    path.addLine(to: CGPoint(x: last.x, y: area.size.height))
                }
                .fill(LinearGradient(colors: [color.opacity(0.28), color.opacity(0.04)], startPoint: .top, endPoint: .bottom))
                Path { $0.addLines(line) }
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }

    private func line(in size: CGSize) -> [CGPoint] {
        guard let end = points.last?.date else { return [] }
        let top = max(maximum ?? (points.map(\.value).max() ?? 0) * 1.15, .leastNormalMagnitude)
        return points.map { point in
            let age = end.timeIntervalSince(point.date) / AppModel.liveSeconds
            // Half the line's width stays inside at both ends.
            return CGPoint(x: size.width * (1 - age), y: 0.75 + (size.height - 1.5) * (1 - min(1, max(0, point.value / top))))
        }
    }
}

/// A ring that fills up from 0 to 1, with something in the middle.
struct RingGauge<Center: View>: View {
    let value: Double
    var color = Color.brand
    var lineWidth: CGFloat = 6
    @ViewBuilder let center: Center

    var body: some View {
        ZStack {
            Circle().inset(by: lineWidth / 2).stroke(.quaternary, lineWidth: lineWidth)
            Circle().inset(by: lineWidth / 2).trim(from: 0, to: min(1, max(0, value)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            center
        }
        .accessibilityElement(children: .combine)
    }
}

/// A thin bar that fills up from 0 to 1.
struct BarGauge: View {
    let value: Double
    var color = Color.brand

    var body: some View {
        GeometryReader { area in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(color).frame(width: area.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

extension [SystemReading] {
    /// Points for a graph. Readings without the value are left out.
    func points(_ value: (SystemReading) -> Double?) -> [LineGraph.Point] {
        compactMap { reading in value(reading).map { LineGraph.Point(date: reading.date, value: $0) } }
    }
}
