import Foundation
import PerformanceCore
import Testing
@testable import PerformanceApp

private let gigabyte = 1_073_741_824.0

private func reading(
    cpu: Double = 0.12, used: Double = 11.4, total: Double = 16, gpu: Double? = 0.3, sensors: SensorReading = everything
) -> SystemReading {
    SystemReading(
        cpu: cpu, memoryUsed: UInt64(used * gigabyte), memoryTotal: UInt64(total * gigabyte), gpu: gpu,
        networkIn: 210_000, networkOut: 24_000, sensors: sensors
    )
}

private let everything = SensorReading(
    systemPower: 12.4,
    temperatures: [.init(id: "a", part: .cpu, celsius: 60), .init(id: "b", part: .cpu, celsius: 70), .init(id: "c", part: .gpu, celsius: 50)],
    battery: .init(level: 0.82, isPluggedIn: true, isCharging: true)
)

private let all = Set(Preferences.MenuBarItem.allCases)

@Suite struct MenuBarTests {
    @Test func showsWhatWasChosenInAFixedOrder() {
        let readout = MenuBarReadout(live: [reading()], chosen: [.power, .cpu, .memory])
        #expect(readout.items.map(\.top) == ["CPU", "RAM", "PWR"])
        #expect(readout.items.map(\.bottom) == ["12%", "71%", "12W"])
        #expect(readout.tooltip == "CPU 12%\nRAM 71%\nPower 12 W")
    }

    @Test func memoryInGigabytes() {
        func text(_ used: Double, _ total: Double) -> String? {
            MenuBarReadout(live: [reading(used: used, total: total)], chosen: [.memory], memoryFormat: .gigabytes).items.first?.bottom
        }
        #expect(text(11.4, 16) == "11.4/16.0")
        #expect(text(7.25, 128) == "7.2/128")
        #expect(text(108.4, 128) == "108/128")
    }

    @Test func temperaturesFollowTheUnit() {
        func text(_ unit: Preferences.TemperatureUnit) -> [String] {
            MenuBarReadout(live: [reading()], chosen: [.cpuTemperature, .gpuTemperature], unit: unit).items.map(\.bottom)
        }
        #expect(text(.celsius) == ["65°", "50°"])
        #expect(text(.fahrenheit) == ["149°", "122°"])
    }

    @Test func networkIsUploadOverDownload() {
        let item = MenuBarReadout(live: [reading()], chosen: [.network]).items.first
        #expect(item?.top == "24 KB/s")
        #expect(item?.bottom == "210 KB/s")
    }

    @Test func leavesOutMissingHardwareOnceThatIsKnown() {
        let waiting = MenuBarReadout(live: [], chosen: all)
        #expect(waiting.items.map(\.kind) == Preferences.MenuBarItem.allCases)
        #expect(waiting.items.allSatisfy { $0.bottom == "–" })

        let bare = reading(gpu: nil, sensors: .init())
        #expect(MenuBarReadout(live: [bare], chosen: all).items.map(\.kind) == [.cpu, .memory, .network])
        // A single missing value doesn't make an item disappear.
        let hiccup = MenuBarReadout(live: [reading(), bare], chosen: all)
        #expect(hiccup.items.count == all.count)
        #expect(hiccup.items.first { $0.kind == .battery }?.bottom == "–")
    }

    @Test func ongoingSlowdownsComeFirst() {
        let old = Incident(kind: .heat, start: Date(), end: Date()), new = Incident(kind: .memory, start: Date())
        #expect(MenuBarReadout(live: [], chosen: []).badge == nil)
        #expect(MenuBarReadout(live: [], chosen: [], unseen: old).badge == .unseen)
        let both = MenuBarReadout(live: [], chosen: [], ongoing: new, unseen: old)
        #expect(both.badge == .ongoing)
        #expect(both.tooltip.hasPrefix(new.title))
    }

    @Test func smallChangesNeedNoDrawing() {
        #expect(MenuBarReadout(live: [reading(cpu: 0.121)], chosen: [.cpu]) == MenuBarReadout(live: [reading(cpu: 0.119)], chosen: [.cpu]))
    }

    @Test func widthStaysTheSameAsNumbersChange() {
        for format in Preferences.MemoryFormat.allCases {
            for total in [16.0, 128] {
                func width(_ share: Double, _ watts: Double, _ celsius: Double, _ rate: Double) -> CGFloat {
                    var now = reading(cpu: share, used: total * share, total: total, gpu: share, sensors: SensorReading(
                        systemPower: watts,
                        temperatures: [.init(id: "a", part: .cpu, celsius: celsius), .init(id: "b", part: .gpu, celsius: celsius)],
                        battery: .init(level: share, isPluggedIn: false, isCharging: false)
                    ))
                    now.networkIn = rate
                    now.networkOut = rate
                    return MenuBarImage.width(MenuBarReadout(live: [now], chosen: all, memoryFormat: format, unit: .fahrenheit))
                }
                #expect(width(0.01, 4, 9, 0) == width(1, 240, 110, 1.25e9))
            }
        }
        #expect(MenuBarImage.width(MenuBarReadout(live: [], chosen: [])) > 0)
    }
}

@Suite struct PanelTextTests {
    @Test func tilesShowMemoryBothWays() {
        let now = reading()
        #expect(PanelText.main(.memory, now, .percent) == ("71", "%"))
        #expect(PanelText.note(.memory, now, .percent, .celsius) == "11.4/16.0 GB")
        #expect(PanelText.main(.memory, now, .gigabytes) == ("11.4", "GB"))
        #expect(PanelText.note(.memory, now, .gigabytes, .celsius) == "71% of 16.0")
    }

    @Test func tilesWithoutSensors() {
        let now = reading(gpu: nil, sensors: .init())
        #expect(PanelText.main(.gpu, now, .percent) == ("–", ""))
        #expect(PanelText.main(.power, now, .percent) == ("–", ""))
        #expect(PanelText.note(.gpu, now, .percent, .celsius) == "Not reported")
        #expect(PanelText.note(.power, now, .percent, .celsius) == "Plugged in")
    }

    @Test func batteryInWords() {
        func text(_ level: Double, pluggedIn: Bool, charging: Bool, _ minutes: Int?) -> String {
            PanelText.battery(.init(level: level, isPluggedIn: pluggedIn, isCharging: charging, minutesLeft: minutes))
        }
        #expect(text(0.5, pluggedIn: true, charging: true, 48) == "Charging, full in 48 min")
        #expect(text(0.8, pluggedIn: true, charging: false, nil) == "Plugged in, not charging")
        #expect(text(1, pluggedIn: true, charging: false, nil) == "Full")
        #expect(text(0.5, pluggedIn: false, charging: false, 200) == "3 hr 20 min left")
        #expect(text(0.5, pluggedIn: false, charging: false, nil) == "On battery")
    }

    @Test func graphsEndAtARoundNumber() {
        #expect(PanelText.ceiling([]) == 10)
        #expect(PanelText.ceiling([4, 21]) == 30)
        #expect(PanelText.ceiling([420]) == 500)
    }
}
