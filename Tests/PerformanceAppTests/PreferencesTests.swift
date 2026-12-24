import Foundation
import PerformanceCore
import Testing
@testable import PerformanceApp

/// Settings of their own for every test, removed afterwards.
@MainActor
private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
    // A path, because macOS leaves an empty file behind, which shouldn't end up among the user's own preferences.
    let name = FileManager.default.temporaryDirectory.appending(path: "PreferencesTests-\(UUID().uuidString)").path
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    try body(defaults)
}

@Suite @MainActor struct PreferencesTests {
    @Test func startsWithDefaults() throws {
        try withDefaults { defaults in
            let preferences = Preferences(defaults: defaults)
            #expect(preferences.menuBarItems == [.cpu, .memory, .power])
            #expect(preferences.mergesTemperatures)
            #expect(preferences.memoryFormat == .percent)
            #expect(preferences.updateInterval == 2)
            #expect(preferences.notifiedKinds == Set(Incident.Kind.allCases))
            #expect(preferences.ignoredApps.isEmpty)
            #expect(!preferences.hasSeenWelcome)
        }
    }

    @Test func demosNeedNoWelcome() {
        #expect(Preferences(defaults: nil).hasSeenWelcome)
    }

    @Test func changesAreSaved() throws {
        try withDefaults { defaults in
            let before = Preferences(defaults: defaults)
            before.menuBarItems = [.gpu, .battery]
            before.mergesTemperatures = false
            before.memoryFormat = .gigabytes
            before.temperatureUnit = .fahrenheit
            before.updateInterval = 5
            before.notifiedKinds = [.heat]
            before.setIgnored("/Applications/A.app", name: "A", true)
            before.setIgnored("/Applications/B.app", name: "B", true)
            before.setIgnored("/Applications/A.app", name: "A", false)
            before.hasSeenWelcome = true

            let after = Preferences(defaults: defaults)
            #expect(after.menuBarItems == [.gpu, .battery])
            #expect(!after.mergesTemperatures)
            #expect(after.memoryFormat == .gigabytes)
            #expect(after.temperatureUnit == .fahrenheit)
            #expect(after.updateInterval == 5)
            #expect(after.notifiedKinds == [.heat])
            #expect(after.ignoredApps == ["/Applications/B.app": "B"])
            #expect(after.hasSeenWelcome)

            after.temperatureUnit = .celsius
            #expect(Preferences(defaults: defaults).temperatureUnit == .celsius)
        }
    }

    /// Turning everything off is a choice, not a missing setting.
    @Test func nothingChosenStaysThatWay() throws {
        try withDefaults { defaults in
            let before = Preferences(defaults: defaults)
            before.menuBarItems = []
            before.notifiedKinds = []
            let after = Preferences(defaults: defaults)
            #expect(after.menuBarItems.isEmpty)
            #expect(after.notifiedKinds.isEmpty)
        }
    }

    @Test func unknownValuesAreSkipped() throws {
        try withDefaults { defaults in
            defaults.set(["cpu", "disk"], forKey: "menuBarItems")
            defaults.set("bits", forKey: "memoryFormat")
            defaults.set("kelvin", forKey: "temperatureUnit")
            defaults.set(["heat", "noise"], forKey: "mutedKinds")
            let preferences = Preferences(defaults: defaults)
            #expect(preferences.menuBarItems == [.cpu])
            #expect(preferences.memoryFormat == .percent)
            #expect(preferences.temperatureUnit == (Locale.current.measurementSystem == .us ? .fahrenheit : .celsius))
            #expect(preferences.notifiedKinds == [.processor, .background, .memory])
        }
    }

    @Test(arguments: [0, -3, 0.1]) func updatesAreNeverTooFast(_ seconds: Double) throws {
        try withDefaults { defaults in
            defaults.set(seconds, forKey: "updateInterval")
            #expect(Preferences(defaults: defaults).updateInterval == 2)
        }
    }

    @Test func wrongTypesFallBackToDefaults() throws {
        try withDefaults { defaults in
            defaults.set(3, forKey: "menuBarItems")
            defaults.set(["often"], forKey: "updateInterval")
            defaults.set("none", forKey: "ignoredApps")
            let preferences = Preferences(defaults: defaults)
            #expect(preferences.menuBarItems == [.cpu, .memory, .power])
            #expect(preferences.updateInterval == 2)
            #expect(preferences.ignoredApps.isEmpty)
        }
    }

    /// Written by the version that had these in a menu.
    @Test func loadsSettingsFromTheFirstVersion() throws {
        try withDefaults { defaults in
            defaults.set(["background", "memory"], forKey: "mutedKinds")
            defaults.set(["/Applications/A.app": "A"], forKey: "ignoredApps")
            let preferences = Preferences(defaults: defaults)
            #expect(preferences.notifiedKinds == [.processor, .heat])
            #expect(preferences.ignoredApps == ["/Applications/A.app": "A"])
        }
    }
}
