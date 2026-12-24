import PerformanceCore
import SwiftUI

struct MenuBarSettings: View {
    @Bindable var preferences: Preferences
    let now: SystemReading?

    var body: some View {
        Section {
            Toggle(isOn: $preferences.mergesTemperatures) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Combine use and temperature")
                    Text("Shows CPU and GPU temperature below their use, to save space")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        Section {
            ForEach(MenuBarChoice.all(now, preferences)) { choice in
                Toggle(isOn: $preferences.menuBarItems.contains(choice)) { ChoiceLabel(choice: choice) }
                    .disabled(!choice.isAvailable || choice.isMerged)
            }
        } header: {
            Text("Show in the menu bar")
        } footer: {
            Text("With everything off, Performance shows an icon instead.").settingsFooter()
        }
    }
}

/// Something that can be shown in the menu bar, in words, with its current value.
struct MenuBarChoice: Identifiable {
    let item: Preferences.MenuBarItem
    let name: String
    let detail: String
    /// Nil if this Mac doesn't have it.
    let value: String?
    /// Already shown below the use of the same part.
    var isMerged = false

    var id: Preferences.MenuBarItem { item }
    /// For where there's little room.
    var shortName: String { item == .power ? "Power" : name }
    var isAvailable: Bool { value != nil }

    @MainActor static func all(_ now: SystemReading?, _ preferences: Preferences) -> [MenuBarChoice] {
        var choices = Preferences.MenuBarItem.allCases.map { choice($0, now, preferences) }
        let available = Set(choices.filter(\.isAvailable).map(\.item))
        for index in choices.indices {
            let item = choices[index].item
            guard let use = item.use else { continue }
            choices[index].isMerged = preferences.isMerged(item) && available.contains(item) && available.contains(use)
        }
        return choices
    }

    @MainActor private static func choice(
        _ item: Preferences.MenuBarItem, _ now: SystemReading?, _ preferences: Preferences
    ) -> MenuBarChoice {
        /// Before the first reading, nothing is known to be missing.
        func value(_ text: (SystemReading) -> String?) -> String? {
            guard let now else { return "–" }
            return text(now)
        }
        func temperature(_ part: SensorReading.Temperature.Part) -> String? {
            value { $0.sensors.temperature(part).map { Format.temperature($0, preferences.temperatureUnit) } }
        }
        switch item {
        case .cpu:
            return MenuBarChoice(item: item, name: "CPU", detail: "How busy the processor is", value: value { Format.percent($0.cpu) })
        case .gpu:
            let use = value { $0.gpu.map { Format.percent($0) } }
            return MenuBarChoice(item: item, name: "GPU", detail: "How busy the graphics processor is", value: use)
        case .memory:
            let use = value { Format.memoryUse($0, preferences.memoryFormat) }
            return MenuBarChoice(item: item, name: "RAM", detail: "How much memory is in use", value: use)
        case .power:
            let watts = value { $0.sensors.systemPower.map { Format.watts($0) } }
            return MenuBarChoice(item: item, name: "Total system power", detail: "What your whole Mac uses, with its display", value: watts)
        case .cpuTemperature:
            return MenuBarChoice(item: item, name: "CPU temperature", detail: "The average of its sensors", value: temperature(.cpu))
        case .gpuTemperature:
            return MenuBarChoice(item: item, name: "GPU temperature", detail: "The average of its sensors", value: temperature(.gpu))
        case .network:
            let both = value { "\(Format.rate($0.networkIn)) in, \(Format.rate($0.networkOut)) out" }
            return MenuBarChoice(
                item: item, name: "Network", detail: "Data coming in and going out", value: both
            )
        case .battery:
            let level = value { $0.sensors.battery.map { Format.percent($0.level) } }
            return MenuBarChoice(item: item, name: "Battery", detail: "How much charge is left", value: level)
        }
    }

    /// What it is, or why it can't be changed.
    var note: String {
        if isMerged { return "Shown below \(item == .cpuTemperature ? "CPU" : "GPU") use" }
        if isAvailable { return detail }
        return item == .battery ? "This Mac doesn't have a battery" : "This Mac doesn't report it"
    }
}

extension Binding where Value == Set<Preferences.MenuBarItem> {
    @MainActor func contains(_ choice: MenuBarChoice) -> Binding<Bool> {
        let chosen = Binding<Bool>(self, contains: choice.item)
        if choice.isMerged { return .constant(true) }
        // What this Mac doesn't have never shows, whatever was chosen on another one.
        return choice.isAvailable ? chosen : .constant(false)
    }
}

private struct ChoiceLabel: View {
    let choice: MenuBarChoice

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.name).foregroundStyle(choice.isAvailable ? .primary : .secondary)
                Text(choice.note)
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let value = choice.value {
                Text(value).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

/// The right end of the menu bar, with the readouts drawn exactly as they are there.
struct MenuBarPreview: View {
    let readout: MenuBarReadout

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                readouts
                neighbors
            }
            readouts
        }
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .trailing)
        .padding(.horizontal, 12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Menu bar preview")
        .accessibilityValue(readout.items.isEmpty ? "Only an icon" : readout.items.map(\.words).joined(separator: ", "))
    }

    private var readouts: some View { Image(nsImage: MenuBarImage.make(readout)).renderingMode(.template).fixedSize() }

    /// Other icons, faded, to show where this is.
    private var neighbors: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi")
            Image(systemName: "magnifyingglass")
            Image(systemName: "switch.2")
        }
        .font(.system(size: 13))
        .foregroundStyle(.tertiary)
    }
}

extension Text {
    /// Below a section of settings, lined up with its rows.
    func settingsFooter() -> some View {
        font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
    }
}
