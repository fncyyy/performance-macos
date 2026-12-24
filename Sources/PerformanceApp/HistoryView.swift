import Charts
import PerformanceCore
import SwiftUI

/// Answers "why was my Mac slow?" by looking back over what was recorded.
struct HistoryView: View {
    @Bindable var model: HistoryModel
    /// Quits, finds or ignores the apps that are named.
    let actions: HistoryActions

    var body: some View {
        VStack(spacing: 0) {
            header
            if !model.hasLoaded {
                Color.clear
            } else if model.isEmpty {
                ContentUnavailableView(
                    "Nothing recorded yet", systemImage: "clock",
                    description: Text("Performance keeps a record from now on. After a slowdown, come back here to see what caused it.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { area in
                    VStack(spacing: 0) {
                        Timeline(model: model)
                            // A short window needs the room for the details.
                            .frame(height: min(170, max(100, area.size.height * 0.32)))
                            .padding(.horizontal, 16)
                            .padding(.bottom, 8)
                        Divider()
                        HStack(spacing: 0) {
                            IncidentList(model: model).frame(width: min(360, area.size.width * 0.45))
                            Divider()
                            details.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
            }
        }
        .onExitCommand { model.clearSelection() }
        .navigationTitle("Performance")
    }

    private var header: some View {
        HStack(spacing: 12) {
            Picker("Range", selection: $model.range) {
                ForEach(HistoryModel.Range.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Spacer(minLength: 0)
            if model.selectedPeriod != nil || model.incident != nil {
                Button("Clear Selection") { model.clearSelection() }.help("Go back to the whole range")
            } else if !model.points.isEmpty {
                Text("Drag across the graph to look at one period").font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(height: 24)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder private var details: some View {
        if let incident = model.incident {
            IncidentDetail(incident: incident, model: model, actions: actions).id(incident.id)
        } else {
            TopApps(model: model, actions: actions)
        }
    }
}

// MARK: - Graph

/// Processor use over the range, with incidents marked.
private struct Timeline: View {
    let model: HistoryModel

    /// Room above the line for the incident labels.
    private static let labelHeight = 22.0

    var body: some View {
        // Marks that depend on the selection are drawn in the background and overlay,
        // so dragging doesn't lay out the whole line again.
        Chart(model.samples) { sample in
            AreaMark(
                x: .value("Time", sample.date), y: .value("Processor", sample.cpu),
                series: .value("Part", sample.part), stacking: .unstacked
            )
            .foregroundStyle(Color.brand.opacity(0.16))
            LineMark(
                x: .value("Time", sample.date), y: .value("Processor", sample.cpu), series: .value("Part", sample.part)
            )
            .foregroundStyle(Color.brand)
            .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .chartXScale(domain: model.domain)
        .chartYScale(domain: 0...1, range: .plotDimension(startPadding: 0, endPadding: Self.labelHeight))
        .chartYAxis {
            AxisMarks(values: [0, 0.5, 1]) { value in
                AxisGridLine()
                AxisValueLabel { Text("\(Int((value.as(Double.self) ?? 0) * 100))%") }
            }
        }
        .chartXAxis {
            AxisMarks(values: TimelineLayout.axisDates(model.loadedRange, model.domain)) { value in
                // Ticks, because full lines would cross the labels and compete with the incidents.
                AxisTick(length: 5, stroke: StrokeStyle(lineWidth: 1))
                if let date = value.as(Date.self), TimelineLayout.hasRoomForLabel(date, in: model.domain) {
                    AxisValueLabel(anchor: .topLeading) { Text(date, format: axisFormat) }
                }
            }
        }
        .chartXSelection(range: Binding(get: { model.selectedPeriod }, set: { period in
            // A drag can go past either end of the graph.
            let period = period?.clamped(to: model.domain)
            model.selectedPeriod = period.flatMap { $0.lowerBound < $0.upperBound ? $0 : nil }
        }))
        .chartGesture { chart in
            DragGesture(minimumDistance: 4)
                .onChanged { chart.selectXRange(from: $0.startLocation.x, to: $0.location.x) }
                .exclusively(before: SpatialTapGesture().onEnded { tap in
                    let date: Date? = chart.value(atX: tap.location.x)
                    let reach = model.loadedRange.seconds * 5 / max(1, chart.plotSize.width)
                    if let id = date.flatMap({ TimelineLayout.incident(near: $0, reach: reach, in: model.incidents, now: model.now) }) {
                        model.selectedIncident = id
                    } else {
                        model.clearSelection()
                    }
                })
        }
        .chartBackground { chart in
            GeometryReader { area in
                if let plot = chart.plotFrame.map({ area[$0] }) { TimelineBands(model: model, plot: plot) }
            }
        }
        .chartOverlay { chart in
            GeometryReader { area in
                if let plot = chart.plotFrame.map({ area[$0] }) {
                    TimelineLabels(model: model, plot: plot, height: Self.labelHeight)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Processor use, past \(model.loadedRange.rawValue.lowercased())")
        .accessibilityValue(summary)
    }

    private var axisFormat: Date.FormatStyle {
        switch model.loadedRange {
        case .day: .dateTime.hour()
        case .week: .dateTime.weekday(.abbreviated).day()
        case .month: .dateTime.month(.abbreviated).day()
        }
    }

    private var summary: String {
        let average = model.points.map(\.cpu).reduce(0, +) / Double(max(1, model.points.count))
        let peak = model.points.map(\.cpuPeak).max() ?? 0
        let count = model.incidents.count
        return "\(Headline.percent(average)) on average, \(Headline.percent(peak)) at most. "
            + (count == 0 ? "No slowdowns." : count == 1 ? "1 slowdown, listed below." : "\(count) slowdowns, listed below.")
    }
}

/// The shaded stretches behind the line: incidents and the selected period.
private struct TimelineBands: View {
    let model: HistoryModel
    let plot: CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let period = model.selectedPeriod {
                let span = TimelineLayout.span(period.lowerBound, period.upperBound, in: model.domain, width: plot.width, minimum: 1)
                Rectangle().fill(Color.primary.opacity(0.1))
                    .overlay(alignment: .leading) { Color.primary.opacity(0.4).frame(width: 1) }
                    .overlay(alignment: .trailing) { Color.primary.opacity(0.4).frame(width: 1) }
                    .frame(width: span.width)
                    .offset(x: span.x)
            }
            ForEach(model.incidents) { incident in
                let span = TimelineLayout.span(incident.start, incident.end ?? model.now, in: model.domain, width: plot.width, minimum: 3)
                Rectangle().fill(.orange.opacity(incident.id == model.selectedIncident ? 0.6 : 0.3))
                    .frame(width: span.width)
                    .offset(x: span.x)
            }
        }
        .frame(width: plot.width, height: plot.height, alignment: .topLeading)
        .clipped()
        .offset(x: plot.minX, y: plot.minY)
    }
}

/// Names the incidents above the graph, and says so where nothing was recorded.
private struct TimelineLabels: View {
    let model: HistoryModel
    let plot: CGRect
    let height: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(labels) { label in
                let isSelected = label.id == model.selectedIncident
                Button { model.selectedIncident = label.id } label: {
                    HStack(spacing: 3) {
                        Image(systemName: label.incident.kind.symbol)
                            .font(.system(size: 9)).frame(width: TimelineLayout.iconWidth - 4)
                        if label.showsText { Text(label.incident.title).font(.caption).fixedSize() }
                    }
                    .fontWeight(isSelected ? .semibold : .regular)
                    .frame(width: label.width, height: height - 4, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("\(label.incident.title), \(HistoryFormat.when(label.incident, now: model.now))")
                .offset(x: label.x)
            }
            ForEach(HistoryModel.gaps(in: model.samples, domain: model.domain), id: \.self) { gap in
                let span = TimelineLayout.span(gap.lowerBound, gap.upperBound, in: model.domain, width: plot.width, minimum: 0)
                if span.width >= 120 {
                    Text("Nothing recorded").font(.caption).foregroundStyle(.secondary)
                        // Between the bottom two lines.
                        .frame(width: span.width, height: (plot.height - height) / 2)
                        .offset(x: span.x, y: height + (plot.height - height) / 2)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: plot.width, height: plot.height, alignment: .topLeading)
        .offset(x: plot.minX, y: plot.minY)
    }

    private var labels: [TimelineLayout.Label] {
        TimelineLayout.labels(for: model.incidents, selected: model.selectedIncident, in: model.domain, width: plot.width) {
            // The selected title is drawn semibold, which is a little wider.
            let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .semibold)
            return ($0 as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
        }
    }
}

/// Where things go on the graph.
enum TimelineLayout {
    struct Label: Identifiable {
        var incident: Incident
        var x: CGFloat
        var width: CGFloat
        var showsText: Bool
        var id: Incident.ID { incident.id }
    }

    static let iconWidth: CGFloat = 18

    static func position(_ date: Date, in domain: ClosedRange<Date>, width: CGFloat) -> CGFloat {
        let length = domain.upperBound.timeIntervalSince(domain.lowerBound)
        return length > 0 ? width * date.timeIntervalSince(domain.lowerBound) / length : 0
    }

    /// Never narrower than `minimum`: ten minutes in a month would be invisible.
    static func span(
        _ start: Date, _ end: Date, in domain: ClosedRange<Date>, width: CGFloat, minimum: CGFloat
    ) -> (x: CGFloat, width: CGFloat) {
        let from = max(0, position(start, in: domain, width: width))
        let to = min(width, position(end, in: domain, width: width))
        let length = max(minimum, to - from)
        return (min(from, width - length), length)
    }

    /// The selected incident's title, then an icon for every other incident with room for one, then more titles.
    static func labels(
        for incidents: [Incident], selected: Incident.ID?, in domain: ClosedRange<Date>, width: CGFloat,
        measure: (String) -> CGFloat
    ) -> [Label] {
        var labels: [Label] = []
        func place(_ incident: Incident, showsText: Bool) {
            let length = iconWidth + (showsText ? measure(incident.title) + 6 : 0)
            let start = max(0, position(incident.start, in: domain, width: width))
            // After the start, or before it when that's too close to the end of the graph.
            let x = start + length <= width ? start : start - length
            let isFree = x >= 0 && !labels.contains { $0.id != incident.id && x < $0.x + $0.width && $0.x < x + length }
            guard isFree else { return }
            labels.removeAll { $0.id == incident.id }
            labels.append(Label(incident: incident, x: x, width: length, showsText: showsText))
        }
        if let incident = incidents.first(where: { $0.id == selected }) { place(incident, showsText: true) }
        let others = incidents.filter { $0.id != selected }
        for incident in others { place(incident, showsText: false) }
        for incident in others where labels.contains(where: { $0.id == incident.id }) { place(incident, showsText: true) }
        return labels
    }

    static func incident(near date: Date, reach: TimeInterval, in incidents: [Incident], now: Date) -> Incident.ID? {
        func distance(_ incident: Incident) -> TimeInterval {
            max(0, incident.start.timeIntervalSince(date), date.timeIntervalSince(incident.end ?? now))
        }
        return incidents.min { distance($0) < distance($1) }.flatMap { distance($0) <= reach ? $0.id : nil }
    }

    /// Every three hours, every midnight, or every start of the week.
    static func axisDates(_ range: HistoryModel.Range, _ domain: ClosedRange<Date>, calendar: Calendar = .current) -> [Date] {
        let components: [DateComponents] = switch range {
        case .day: stride(from: 0, to: 24, by: 3).map { DateComponents(hour: $0, minute: 0) }
        case .week: [DateComponents(hour: 0, minute: 0)]
        case .month: [DateComponents(hour: 0, minute: 0, weekday: calendar.firstWeekday)]
        }
        var dates: [Date] = []
        for component in components {
            calendar.enumerateDates(startingAfter: domain.lowerBound, matching: component, matchingPolicy: .nextTime) { date, _, stop in
                if let date, date <= domain.upperBound { dates.append(date) } else { stop = true }
            }
        }
        return dates.sorted()
    }

    /// Labels start at their line, so one close to the end would run into the percentages.
    static func hasRoomForLabel(_ date: Date, in domain: ClosedRange<Date>) -> Bool {
        position(date, in: domain, width: 1) < 0.97
    }
}

// MARK: - Below the graph

private struct IncidentList: View {
    @Bindable var model: HistoryModel

    var body: some View {
        ScrollViewReader { scroll in
            List(selection: $model.selectedIncident) {
                ForEach(HistoryModel.days(model.incidents), id: \.day) { day in
                    Section(HistoryFormat.day(day.day, now: model.now)) {
                        ForEach(day.incidents) { IncidentRow(incident: $0, now: model.now) }
                    }
                }
            }
            .listStyle(.inset)
            .accessibilityLabel("Slowdowns")
            .onChange(of: model.selectedIncident, initial: true) { _, id in
                if let id { scroll.scrollTo(id) }
            }
        }
        .overlay {
            if model.incidents.isEmpty {
                VStack(spacing: 4) {
                    Text("No slowdowns").font(.headline)
                    Text("Good news. Nothing recorded in the past \(model.loadedRange.rawValue.lowercased()) slowed your Mac down.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
            }
        }
    }
}

private struct IncidentRow: View {
    let incident: Incident
    let now: Date

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: incident.kind.symbol).foregroundStyle(.secondary).frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Text(incident.title).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(HistoryFormat.time(incident.start)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
                HStack {
                    Text(incident.causeText).lineLimit(1).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if incident.isOngoing {
                        Text("Now").fontWeight(.semibold)
                    } else {
                        Text(HistoryFormat.duration(incident.duration())).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    }
                }
                .font(.caption)
            }
        }
        .padding(.vertical, 3)
        .help(incident.causeText)
        .accessibilityElement(children: .combine)
    }
}

/// What used the most over the selected period, or the whole range.
private struct TopApps: View {
    let model: HistoryModel
    let actions: HistoryActions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Using the most").font(.headline)
                    Text(period).foregroundStyle(.secondary)
                }
                if model.apps.isEmpty {
                    Text("Nothing was recorded then. Your Mac was asleep or off, or this app wasn't open.").foregroundStyle(.secondary)
                } else {
                    table
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var period: String {
        guard let period = model.selectedPeriod else { return "Past \(model.loadedRange.rawValue.lowercased())" }
        return HistoryFormat.period(period.lowerBound, period.upperBound, now: model.now)
    }

    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            GridRow {
                Text("Name")
                Text("Processor").gridColumnAlignment(.trailing).help("Average over the whole period")
                Text("Most memory").gridColumnAlignment(.trailing).help("The most it used at any time in the period")
            }
            .font(.callout).foregroundStyle(.secondary)
            Divider()
            ForEach(model.apps) { app in
                GridRow {
                    HStack(spacing: 8) {
                        AppIcon(identity: app.identity)
                        Text(app.identity.name).lineLimit(1).truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(Headline.percent(app.cpu)).monospacedDigit().fixedSize()
                    Text(Format.memory(app.memory)).monospacedDigit().fixedSize()
                }
                .contentShape(.rect)
                .help(app.identity.summary ?? app.identity.origin)
                .contextMenu {
                    Button("See It Running Now") { actions.showInList(app.identity) }
                    if actions.canQuit(app.identity) {
                        Button("Quit \(app.identity.name)") { actions.quit(app.identity) }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
