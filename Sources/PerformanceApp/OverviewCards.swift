import PerformanceCore
import SwiftUI

/// One card on the Overview screen.
struct OverviewCard: View {
    let kind: OverviewLayout.Card
    let model: AppModel
    let graphHeight: CGFloat

    var body: some View {
        if let now = model.now {
            switch kind {
            case .cpu: ProcessorCard(model: model, now: now, graphHeight: graphHeight)
            case .memory: MemoryCard(model: model, now: now, graphHeight: graphHeight)
            case .power: PowerCard(model: model, now: now, graphHeight: graphHeight)
            case .gpu: GraphicsCard(model: model, now: now, graphHeight: graphHeight)
            case .temperatures: TemperatureCard(model: model, now: now, graphHeight: graphHeight)
            case .battery: BatteryCard(now: now)
            case .network: network(now)
            case .disk: disk(now)
            case .networkAndDisk:
                VStack(spacing: OverviewLayout.gap) {
                    network(now)
                    disk(now)
                }
            }
        }
    }

    private func network(_ now: SystemReading) -> some View {
        TrafficCard(
            title: "Network", symbol: "network", incoming: "Download", outgoing: "Upload", minimum: 100_000,
            live: model.live, graphHeight: kind == .networkAndDisk ? 36 : graphHeight, valueIn: \.networkIn, valueOut: \.networkOut
        )
    }

    private func disk(_ now: SystemReading) -> some View {
        TrafficCard(
            title: "Disk", symbol: "internaldrive", incoming: "Read", outgoing: "Write", minimum: 1_000_000,
            live: model.live, graphHeight: kind == .networkAndDisk ? 36 : graphHeight, valueIn: \.diskRead, valueOut: \.diskWrite
        )
    }
}

private extension [LineGraph.Point] {
    var average: Double { map(\.value).reduce(0, +) / Double(Swift.max(1, count)) }
    var highest: Double { map(\.value).max() ?? 0 }
}

// MARK: - CPU and GPU

private struct ProcessorCard: View {
    let model: AppModel
    let now: SystemReading
    let graphHeight: CGFloat

    var body: some View {
        CardBox {
            VStack(alignment: .leading, spacing: 0) {
                CardTitle(title: "CPU", symbol: "cpu", level: now.cpuLevel, warning: "Almost fully used")
                    .help("The processor, which does most of the work for every app")
                CardValue(value: Format.percent(now.cpu), detail: "of all \(now.cores) cores", level: now.cpuLevel)
            }
            CardGraph(lines: [.init(points: model.live.points(\.cpu), color: now.cpuLevel.color)], height: graphHeight)
            VStack(spacing: 8) {
                if let average = now.sensors.temperature(.cpu) {
                    let unit = model.preferences.temperatureUnit
                    CardRow(
                        "Temperature", "\(Format.temperature(average, unit)), hottest \(Format.temperature(now.sensors.hottest(.cpu), unit))",
                        help: "The average of all sensors in the CPU, and the hottest one. Up to about \(Format.temperature(100, unit)) is normal under load"
                    )
                }
                cores
                // Otherwise they're with the temperatures.
                if now.sensors.temperatures.isEmpty { FanRows(fans: now.sensors.fans) }
            }
            CardApps(model: model, metric: .cpu)
        }
    }

    @ViewBuilder private var cores: some View {
        let efficiency = now.coreUse.filter { !$0.isPerformance }, performance = now.coreUse.filter(\.isPerformance)
        let isMixed = !efficiency.isEmpty && !performance.isEmpty
        if isMixed {
            CoreBars(name: "Efficiency cores", cores: efficiency, help: "These save power and handle light and background work")
        }
        if !performance.isEmpty || !efficiency.isEmpty {
            CoreBars(
                name: isMixed ? "Performance cores" : "Cores", cores: performance.isEmpty ? efficiency : performance,
                help: isMixed ? "These are the fastest and handle demanding work" : "How busy each core is"
            )
        }
    }
}

private struct GraphicsCard: View {
    let model: AppModel
    let now: SystemReading
    let graphHeight: CGFloat

    var body: some View {
        let points = model.live.points(\.gpu)
        CardBox {
            VStack(alignment: .leading, spacing: 0) {
                CardTitle(title: "GPU", symbol: "cube")
                    .help("The graphics processor, which draws the screen, games and video, and speeds up some AI work")
                CardValue(value: Format.percent(now.gpu), detail: "in use")
            }
            CardGraph(lines: [.init(points: points, color: .brand)], height: graphHeight)
            VStack(spacing: 8) {
                CardRow("2-minute average", Format.percent(points.average))
                if let average = now.sensors.temperature(.gpu) {
                    let unit = model.preferences.temperatureUnit
                    CardRow(
                        "Temperature", "\(Format.temperature(average, unit)), hottest \(Format.temperature(now.sensors.hottest(.gpu), unit))",
                        help: "The average of all sensors in the GPU, and the hottest one"
                    )
                }
            }
            Text("macOS doesn't report GPU use for each app.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

// MARK: - RAM

private struct MemoryCard: View {
    let model: AppModel
    let now: SystemReading
    let graphHeight: CGFloat

    var body: some View {
        let format = model.preferences.memoryFormat
        CardBox {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    CardTitle(
                        title: "RAM", symbol: "memorychip", level: now.memoryLevel,
                        warning: now.memoryLevel == .critical ? "Out of memory" : "Running low"
                    )
                    .help("Memory: where apps keep what they're working on")
                    Spacer(minLength: 8)
                    formatSwitch
                }
                CardValue(
                    value: Format.memoryUse(now, format),
                    detail: format == .percent ? Format.memoryUse(now, .gigabytes) + " used" : Format.percent(now.memoryUse) + " used",
                    level: now.memoryLevel
                )
            }
            CardGraph(lines: [.init(points: model.live.points(\.memoryUse), color: now.memoryLevel.color)], height: graphHeight)
            if now.memory != MemoryBreakdown() { MemoryParts(now: now, color: now.memoryLevel.color) }
            CardRow("Memory pressure", pressure, help: "Whether macOS has enough memory for what's open. This matters more than how full it is")
            CardApps(model: model, metric: .memory)
        }
    }

    private var formatSwitch: some View {
        @Bindable var preferences = model.preferences
        return Picker("Show RAM as", selection: $preferences.memoryFormat) {
            Text("%").tag(Preferences.MemoryFormat.percent)
            Text("GB").tag(Preferences.MemoryFormat.gigabytes)
        }
        .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
        .help("Show RAM as a percentage or in gigabytes, here and in the menu bar")
    }

    private var pressure: String {
        switch now.pressure {
        case .normal: "Normal"
        case .warning: "High, closing apps will help"
        case .critical: "Critical, close some apps"
        }
    }
}

/// What the memory is used for, as a divided bar with a key.
private struct MemoryParts: View {
    private struct Part {
        var name: String
        var bytes: UInt64
        var color: Color
        var help: String
    }

    let now: SystemReading
    let color: Color

    var body: some View {
        let parts = parts
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { area in
                HStack(spacing: 1) {
                    ForEach(parts, id: \.name) { part in
                        part.color.frame(width: max(0, area.size.width * share(part) - 1))
                    }
                }
            }
            .frame(height: 8)
            .clipShape(.capsule)
            .accessibilityHidden(true)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { ForEach(parts.prefix(3), id: \.name, content: key) }
                GridRow {
                    ForEach(parts.suffix(2), id: \.name, content: key)
                    key(swap)
                }
            }
        }
    }

    /// Not in the bar, because it isn't in memory.
    private var swap: Part {
        Part(name: "Swap", bytes: now.swapUsed, color: .clear, help: "Moved from memory to the SSD to make room, which is slower. Not part of the bar")
    }

    private func share(_ part: Part) -> Double { now.memoryTotal > 0 ? Double(part.bytes) / Double(now.memoryTotal) : 0 }

    private var parts: [Part] {
        let memory = now.memory
        let taken = now.memoryUsed + memory.cached
        return [
            Part(name: "Apps", bytes: memory.app, color: color, help: "What apps and their helpers are using"),
            Part(name: "Wired", bytes: memory.wired, color: color.opacity(0.65), help: "Needed by macOS itself, so it can't be compressed or moved"),
            Part(name: "Compressed", bytes: memory.compressed, color: color.opacity(0.35), help: "Not used recently, so macOS squeezed it to take up less room"),
            Part(name: "Cached files", bytes: memory.cached, color: .secondary.opacity(0.4), help: "Recently used files kept for speed. Apps get this room as soon as they need it"),
            Part(name: "Free", bytes: now.memoryTotal > taken ? now.memoryTotal - taken : 0, color: .secondary.opacity(0.15), help: "Not used for anything"),
        ]
    }

    private func key(_ part: Part) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2).fill(part.color).frame(width: 8, height: 8)
                    .overlay { if part.color == .clear { RoundedRectangle(cornerRadius: 2).strokeBorder(.tertiary) } }
                Text(part.name).foregroundStyle(.secondary)
            }
            Text(part.bytes == 0 ? "None" : Format.memory(part.bytes)).monospacedDigit().padding(.leading, 12)
        }
        .font(.callout)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .help(part.help)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Power

private struct PowerCard: View {
    let model: AppModel
    let now: SystemReading
    let graphHeight: CGFloat

    var body: some View {
        CardBox {
            if let power = now.sensors.systemPower {
                let points = model.live.points(\.sensors.systemPower)
                let top = CardGraph.roundScale(above: points.highest, atLeast: 10)
                VStack(alignment: .leading, spacing: 0) {
                    CardTitle(title: "Total system power", symbol: "bolt")
                        .help("How much electricity the whole Mac is using right now")
                    // Desktops usually have a display with its own plug.
                    CardValue(value: Format.watts(power), detail: now.sensors.battery == nil ? "whole Mac" : "including the display")
                }
                CardGraph(
                    lines: [.init(points: points, color: .brand)], maximum: top, top: "\(Int(top)) W", bottom: "0 W", height: graphHeight
                )
                VStack(spacing: 8) {
                    CardRow("2-minute average", Format.watts(points.average))
                    if let adapter = now.sensors.adapterPower {
                        CardRow("From the power adapter", Format.watts(adapter), help: "What comes in from the wall. Includes charging the battery")
                    }
                }
                if let battery = now.sensors.battery {
                    Divider()
                    VStack(spacing: 8) {
                        CardRow("Battery", "\(Format.percent(battery.level)), \(battery.state)")
                        BatteryRows(battery: battery)
                    }
                }
            }
        }
    }
}

/// For Macs that don't report their power use.
private struct BatteryCard: View {
    let now: SystemReading

    var body: some View {
        if let battery = now.sensors.battery {
            CardBox {
                VStack(alignment: .leading, spacing: 0) {
                    CardTitle(title: "Battery", symbol: "battery.75percent")
                    CardValue(value: Format.percent(battery.level), detail: battery.state)
                }
                BarGauge(value: battery.level)
                BatteryRows(battery: battery)
            }
        }
    }
}

private extension SensorReading.Battery {
    var state: String {
        if isCharging { return "charging" }
        guard isPluggedIn else { return "not plugged in" }
        return level >= 0.995 ? "plugged in" : "plugged in, not charging"
    }
}

private struct BatteryRows: View {
    let battery: SensorReading.Battery

    var body: some View {
        VStack(spacing: 8) {
            if battery.isCharging || !battery.isPluggedIn {
                CardRow(
                    battery.isCharging ? "Full in" : "Time left",
                    battery.minutesLeft.map { HistoryFormat.duration(Double($0) * 60) } ?? "Working it out…",
                    help: "macOS's own estimate. It changes with what you're doing"
                )
            }
            if let health = battery.health {
                CardRow("Battery health", "\(Format.percent(health)) of original", help: "How much the battery can hold compared with when it was new")
            }
            if let cycles = battery.cycles {
                CardRow("Charge cycles", cycles.formatted(), help: "One cycle is using up a full charge, all at once or in parts. Most Mac batteries are made for 1,000")
            }
        }
    }
}

// MARK: - Temperatures

private struct TemperatureCard: View {
    /// What the graph covers, so that ordinary changes are visible.
    private static let scale = 20.0...110.0

    let model: AppModel
    let now: SystemReading
    let graphHeight: CGFloat

    private var unit: Preferences.TemperatureUnit { model.preferences.temperatureUnit }
    private var parts: [SensorReading.Temperature.Part] {
        SensorReading.Temperature.Part.allCases.filter { part in part != .other && now.sensors.temperatures.contains { $0.part == part } }
    }

    var body: some View {
        let parts = parts
        CardBox {
            VStack(alignment: .leading, spacing: 0) {
                CardTitle(
                    title: "Temperatures", symbol: "thermometer.medium",
                    level: now.heatLevel, warning: "Slowed by heat"
                )
                if let main = parts.first {
                    CardValue(value: Format.temperature(now.sensors.temperature(main), unit), detail: "\(main.name) average", level: now.heatLevel)
                }
            }
            if let main = parts.first { graph(main) }
            VStack(spacing: 8) {
                if !parts.isEmpty { table(parts) }
                FanRows(fans: now.sensors.fans)
            }
            allSensors
        }
    }

    private func graph(_ part: SensorReading.Temperature.Part) -> some View {
        let points = model.live.points { reading in reading.sensors.temperature(part).map { $0 - Self.scale.lowerBound } }
        return CardGraph(
            lines: [.init(points: points, color: now.heatLevel.color)], maximum: Self.scale.upperBound - Self.scale.lowerBound,
            top: Format.temperature(Self.scale.upperBound, unit), bottom: Format.temperature(Self.scale.lowerBound, unit), height: graphHeight
        )
    }

    private func table(_ parts: [SensorReading.Temperature.Part]) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 4) {
            GridRow {
                Color.clear.frame(height: 1)
                Text("Average")
                Text("Hottest").help("The hottest sensor in that part")
            }
            .foregroundStyle(.secondary)
            ForEach(parts, id: \.self) { part in
                GridRow {
                    Text(part.name).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    Text(Format.temperature(now.sensors.temperature(part), unit)).monospacedDigit()
                    Text(Format.temperature(now.sensors.hottest(part), unit)).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.callout)
    }

    private var allSensors: some View {
        @Bindable var state = OverviewState.shared
        return Button("Show All \(now.sensors.temperatures.count) Sensors") { state.showsSensors = true }
            .controlSize(.small)
            .popover(isPresented: $state.showsSensors) { SensorList(model: model) }
    }
}

private struct FanRows: View {
    let fans: [SensorReading.Fan]

    var body: some View {
        ForEach(fans) { fan in
            CardRow(
                fans.count == 1 ? "Fan" : "Fan \(fan.id + 1)", fan.rpm < 1 ? "Off" : "\(Int(fan.rpm).formatted()) rpm",
                help: fan.maximum.map { "Turns per minute. At most \(Int($0).formatted())" } ?? "Turns per minute"
            )
        }
    }
}

private extension SensorReading.Temperature.Part {
    var name: String { self == .memory ? "RAM" : rawValue }
}

/// Every temperature sensor by itself.
struct SensorList: View {
    let model: AppModel

    var body: some View {
        let sensors = model.now?.sensors.temperatures ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Sensors have Apple's own names, which aren't documented.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(SensorReading.Temperature.Part.allCases, id: \.self) { part in
                    let group = sensors.filter { $0.part == part }
                    if !group.isEmpty {
                        Text(part.name).font(.headline).padding(.top, 8)
                        ForEach(group) { CardRow($0.id, Format.temperature($0.celsius, model.preferences.temperatureUnit)) }
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 260)
        .frame(maxHeight: 420)
    }
}

// MARK: - Network and disk

private struct TrafficCard: View {
    let title: String
    let symbol: String
    let incoming: String
    let outgoing: String
    /// The smallest scale, so that a trickle doesn't look like a flood.
    let minimum: Double
    let live: [SystemReading]
    let graphHeight: CGFloat
    let valueIn: KeyPath<SystemReading, Double>
    let valueOut: KeyPath<SystemReading, Double>

    var body: some View {
        let incomingPoints = live.points { $0[keyPath: valueIn] }, outgoingPoints = live.points { $0[keyPath: valueOut] }
        let top = CardGraph.roundScale(above: max(incomingPoints.highest, outgoingPoints.highest), atLeast: minimum)
        CardBox {
            VStack(alignment: .leading, spacing: 4) {
                CardTitle(title: title, symbol: symbol)
                HStack(spacing: 16) {
                    rate(incoming, incomingPoints.last?.value, .brand)
                    rate(outgoing, outgoingPoints.last?.value, .secondary)
                }
            }
            CardGraph(
                lines: [.init(points: outgoingPoints, color: .secondary), .init(points: incomingPoints, color: .brand)],
                maximum: top, top: Format.rate(top).replacing(".0 ", with: " "), bottom: "0", height: graphHeight
            )
        }
    }

    private func rate(_ name: String, _ value: Double?, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Capsule().fill(color).frame(width: 10, height: 3)
                Text(name).font(.callout).foregroundStyle(.secondary)
            }
            Text(value.map(Format.rate) ?? "–").font(.title3.weight(.semibold)).monospacedDigit()
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
