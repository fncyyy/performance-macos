import AppKit
import PerformanceCore
import SwiftUI

struct GeneralSettings: View {
    @Bindable var preferences: Preferences
    let now: SystemReading?

    var body: some View {
        Section {
            Toggle(isOn: preferences.openAtLogin) {
                Text("Open at login")
                Text("Performance can only notice slowdowns while it's open.")
            }
        }
        Section {
            Picker(selection: $preferences.updateInterval) {
                Text("Every second").tag(1.0)
                Text("Every 2 seconds").tag(2.0)
                Text("Every 3 seconds").tag(3.0)
                Text("Every 5 seconds").tag(5.0)
            } label: {
                Text("Update live numbers")
                Text("Faster updates use a little more power. In Low Power Mode it's always every 5 seconds.")
            }
            Picker("Show RAM as", selection: $preferences.memoryFormat) {
                Text(memory(.percent)).tag(Preferences.MemoryFormat.percent).accessibilityLabel("Percent")
                Text(memory(.gigabytes)).tag(Preferences.MemoryFormat.gigabytes).accessibilityLabel("Gigabytes")
            }
            .pickerStyle(.segmented)
            Picker("Show temperature in", selection: $preferences.temperatureUnit) {
                Text("°C").tag(Preferences.TemperatureUnit.celsius).accessibilityLabel("Celsius")
                Text("°F").tag(Preferences.TemperatureUnit.fahrenheit).accessibilityLabel("Fahrenheit")
            }
            .pickerStyle(.segmented)
        }
        Section {
            LabeledContent {
                Button("Quit Performance") { NSApp.terminate(nil) }
            } label: {
                Text("Quit")
                Text("Slowdowns aren't noticed until you open it again.")
            }
        }
    }

    private func memory(_ format: Preferences.MemoryFormat) -> String {
        now.map { Format.memoryUse($0, format) } ?? (format == .percent ? "%" : "GB")
    }
}
