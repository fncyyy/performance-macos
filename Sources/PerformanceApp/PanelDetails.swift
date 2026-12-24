import PerformanceCore
import SwiftUI

/// Everything about the selected tile. Each of these has to fit in `PanelLayout.details`.
struct PanelDetails: View {
    let now: SystemReading
    let model: AppModel

    var body: some View {
        switch model.metric {
        case .cpu: ProcessorDetails(now: now, model: model)
        case .gpu: GraphicsDetails(now: now, model: model)
        case .memory: MemoryDetails(now: now, preferences: model.preferences, model: model)
        case .power: PowerDetails(now: now, model: model)
        }
    }
}

private struct BigValue: View {
    let text: String
    var level = Level.normal

    var body: some View {
        Text(text).font(.system(size: 15, weight: .semibold)).monospacedDigit()
            .foregroundStyle(level == .normal ? AnyShapeStyle(.primary) : AnyShapeStyle(level.color))
    }
}

/// A part's average and hottest spot.
private struct Heat: View {
    let part: SensorReading.Temperature.Part
    let now: SystemReading
    let unit: Preferences.TemperatureUnit

    var body: some View {
        let sensors = now.sensors
        let isSlowing = now.heatLevel > .normal
        if let average = sensors.temperature(part) {
            let hottest = sensors.hottest(part) ?? average
            PanelFact(
                isSlowing ? "Slowed by heat" : "Temperature",
                "\(Format.temperature(average, unit)) average, \(Format.temperature(hottest, unit)) hottest", level: now.heatLevel
            )
            .help("The average of all sensors in the \(part.rawValue), and the hottest one")
        } else {
            PanelFact(isSlowing ? "Slowed by heat" : "Temperature", "Not reported by this Mac", level: now.heatLevel)
        }
    }
}

// MARK: - CPU

private struct ProcessorDetails: View {
    let now: SystemReading
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelTitle(title: "CPU use", detail: "past 2 minutes") { BigValue(text: Format.percent(now.cpu), level: now.cpuLevel) }
            PanelGraph(points: model.live.points(\.cpu), color: now.cpuLevel.color, height: 88).padding(.top, 4)
            cores.padding(.top, 12)
            Heat(part: .cpu, now: now, unit: model.preferences.temperatureUnit).padding(.top, 8)
            Spacer(minLength: 0)
            PanelApps(title: "Apps using the most CPU", apps: model.activity?.busiest(5), model: model) { Headline.percent($0.cpu) }
        }
    }

    private var cores: some View {
        let efficiency = now.coreUse.filter { !$0.isPerformance }, performance = now.coreUse.filter(\.isPerformance)
        return HStack(alignment: .top, spacing: 16) {
            if efficiency.isEmpty || performance.isEmpty {
                PanelCoreBars(name: "\(now.coreUse.count) cores", help: "How busy each core is", cores: now.coreUse)
            } else {
                PanelCoreBars(name: "\(efficiency.count) efficiency cores", help: "How busy each core is. Efficiency cores save power", cores: efficiency)
                PanelCoreBars(name: "\(performance.count) performance cores", help: "How busy each core is. Performance cores are the fast ones", cores: performance)
            }
        }
        .frame(height: 52)
    }
}

private struct PanelCoreBars: View {
    let name: String
    let help: String
    let cores: [CoreUse]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { area in
                HStack(alignment: .bottom, spacing: cores.count > 12 ? 2 : 4) {
                    ForEach(cores.indices, id: \.self) { index in
                        bar(cores[index].use, height: area.size.height)
                    }
                }
            }
            Text(name).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
        }
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(cores.map { Format.percent($0.use) }.joined(separator: ", "))
    }

    private func bar(_ use: Double, height: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.08))
            Rectangle().fill(Color.brand).frame(height: height * min(1, max(0, use)))
        }
        .clipShape(.rect(cornerRadius: 2))
    }
}

// MARK: - GPU

private struct GraphicsDetails: View {
    let now: SystemReading
    let model: AppModel

    var body: some View {
        let points = model.live.points(\.gpu)
        let values = points.map(\.value)
        VStack(alignment: .leading, spacing: 0) {
            if values.isEmpty {
                PanelTitle(title: "GPU use", detail: "") { BigValue(text: "–") }
                Text("This Mac doesn't report how busy its GPU is.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                PanelTitle(title: "GPU use", detail: "past 2 minutes") { BigValue(text: Format.percent(now.gpu)) }
                PanelGraph(points: points, height: 184).padding(.vertical, 4)
                PanelFact("Average over 2 minutes", Format.percent(values.reduce(0, +) / Double(values.count))).padding(.top, 8)
                PanelFact("Highest in 2 minutes", Format.percent(values.max()))
            }
            Heat(part: .gpu, now: now, unit: model.preferences.temperatureUnit)
            Spacer(minLength: 0)
            Text("The GPU draws everything on screen and speeds up video, games and AI. macOS only reports it for the whole Mac, not for each app.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - RAM

private struct MemoryDetails: View {
    let now: SystemReading
    @Bindable var preferences: Preferences
    let model: AppModel

    private struct Part: Identifiable {
        var name: String
        var bytes: UInt64
        var color: Color
        var help: String
        var id: String { name }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelTitle(title: "RAM use", detail: "past 2 minutes") {
                BigValue(text: Format.memoryUse(now, preferences.memoryFormat), level: now.memoryLevel)
                Picker("Show RAM as", selection: $preferences.memoryFormat) {
                    Text("%").tag(Preferences.MemoryFormat.percent)
                    Text("GB").tag(Preferences.MemoryFormat.gigabytes)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).frame(width: 72)
                .help("Show RAM as a percentage or in gigabytes, here and in the menu bar")
            }
            PanelGraph(
                points: model.live.points(\.memoryUse), top: isPercent ? "100%" : "\(now.memoryTotal >> 30) GB", bottom: isPercent ? "0%" : "0 GB",
                color: now.memoryLevel.color, height: 72
            )
            .padding(.top, 4)
            breakdown.padding(.top, 12)
            PanelFact("Memory pressure", PanelText.pressure(now.pressure), level: now.memoryLevel)
                .help("How hard macOS has to work to find room. Full RAM is fine as long as this is normal")
                .padding(.top, 4)
            Spacer(minLength: 0)
            PanelApps(title: "Apps using the most RAM", apps: model.activity?.largest(5), model: model) { Format.memory($0) }
        }
    }

    private var isPercent: Bool { preferences.memoryFormat == .percent }

    private var parts: [Part] {
        let memory = now.memory
        let taken = now.memoryUsed + memory.cached
        return [
            Part(name: "Apps", bytes: memory.app, color: .brand, help: "Used by apps and what they have open"),
            Part(name: "Wired", bytes: memory.wired, color: .brand.opacity(0.65), help: "Needed by macOS itself. It always stays in RAM"),
            Part(name: "Compressed", bytes: memory.compressed, color: .brand.opacity(0.38), help: "Squeezed together to make room, because it hasn't been used for a while"),
            Part(name: "Cached files", bytes: memory.cached, color: .primary.opacity(0.28), help: "Kept to open files faster. Given up as soon as an app needs the room"),
            Part(name: "Free", bytes: now.memoryTotal > taken ? now.memoryTotal - taken : 0, color: .primary.opacity(0.1), help: "Not used for anything"),
        ]
    }

    private var breakdown: some View {
        let parts = parts
        return VStack(spacing: 6) {
            GeometryReader { area in
                HStack(spacing: 1) {
                    ForEach(parts) { part in
                        Rectangle().fill(part.color).frame(width: width(part, in: area.size.width - 4))
                    }
                }
            }
            .frame(height: 8)
            .background(Color.primary.opacity(0.1))
            .clipShape(.capsule)
            .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 0) { ForEach(parts.prefix(3)) { row($0.name, $0.bytes, $0.color, $0.help) } }
                VStack(spacing: 0) {
                    ForEach(parts.suffix(2)) { row($0.name, $0.bytes, $0.color, $0.help) }
                    row("Swap", now.swapUsed, nil, "Moved to disk because RAM was full. Some is normal")
                }
            }
        }
    }

    private func width(_ part: Part, in total: CGFloat) -> CGFloat {
        now.memoryTotal > 0 ? max(0, total) * min(1, Double(part.bytes) / Double(now.memoryTotal)) : 0
    }

    private func row(_ name: String, _ bytes: UInt64, _ color: Color?, _ help: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color ?? .clear).frame(width: 7, height: 7)
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(bytes == 0 ? "None" : Format.memory(bytes)).monospacedDigit()
        }
        .font(.system(size: 11))
        .lineLimit(1)
        .frame(height: 17)
        .contentShape(.rect)
        .help(help)
        .accessibilityElement(children: .combine)
        .accessibilityHint(help)
    }
}

// MARK: - Power

private struct PowerDetails: View {
    let now: SystemReading
    let model: AppModel

    var body: some View {
        let points = model.live.points { $0.sensors.systemPower }
        VStack(alignment: .leading, spacing: 0) {
            PanelTitle(title: "Total system power", detail: points.isEmpty ? "" : "past 2 minutes") { BigValue(text: Format.watts(now.sensors.systemPower)) }
            power(points)
            if let adapter = now.sensors.adapterPower {
                PanelFact("Coming from the power adapter", Format.watts(adapter))
                    .help("Runs the Mac and charges the battery, so it can be more than the Mac uses")
            }
            if let battery = now.sensors.battery {
                Divider().padding(.vertical, 8)
                BatteryDetails(battery: battery)
            }
            if !temperatures.isEmpty || !now.sensors.fans.isEmpty {
                Divider().padding(.vertical, 8)
                heat
            }
        }
    }

    @ViewBuilder private func power(_ points: [LineGraph.Point]) -> some View {
        if points.isEmpty {
            Text("This Mac doesn't report how much power it uses.")
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 4)
        } else {
            let values = points.map(\.value), top = PanelText.ceiling(values)
            PanelGraph(points: points, maximum: top, top: "\(Int(top)) W", bottom: "0 W", height: 104).padding(.top, 4)
            Text("What the whole Mac uses, including the display.")
                .font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 4)
            PanelFact("Average over 2 minutes", Format.watts(values.reduce(0, +) / Double(values.count)))
        }
    }

    private struct Spot: Identifiable {
        var part: SensorReading.Temperature.Part
        var celsius: Double
        var id: String { part.rawValue }
    }

    private var temperatures: [Spot] {
        let parts: [SensorReading.Temperature.Part] = [.cpu, .gpu, .memory, .storage, .battery, .wifi]
        return parts.compactMap { part in now.sensors.temperature(part).map { Spot(part: part, celsius: $0) } }
    }

    @ViewBuilder private var heat: some View {
        if !temperatures.isEmpty {
            Text("Temperatures").font(.system(size: 13, weight: .semibold)).frame(height: 20)
            HStack(spacing: 8) {
                ForEach(temperatures) { spot in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(spot.part.rawValue).font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(Format.temperature(spot.celsius, model.preferences.temperatureUnit))
                            .font(.system(size: 13, weight: .medium)).monospacedDigit()
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 2)
        }
        if !now.sensors.fans.isEmpty {
            PanelFact(now.sensors.fans.count == 1 ? "Fan" : "Fans", PanelText.fans(now.sensors.fans)).padding(.top, 4)
        }
    }
}

private struct BatteryDetails: View {
    let battery: SensorReading.Battery

    var body: some View {
        let isLow = battery.level <= 0.1 && !battery.isPluggedIn
        let level: Level = isLow ? .high : .normal
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Battery").font(.system(size: 13, weight: .semibold))
                Spacer()
                BigValue(text: Format.percent(battery.level), level: level)
            }
            .frame(height: 20)
            BarGauge(value: battery.level, color: level.color).padding(.vertical, 4)
            HStack {
                Text(PanelText.battery(battery))
                Spacer(minLength: 8)
                Text(PanelText.batteryAge(battery) ?? "").foregroundStyle(.secondary)
                    .help("How much it holds compared with when it was new, and how often it's been used up and charged")
            }
            .font(.system(size: 12)).monospacedDigit().lineLimit(1)
            .frame(height: 20)
        }
        .accessibilityElement(children: .combine)
    }
}
