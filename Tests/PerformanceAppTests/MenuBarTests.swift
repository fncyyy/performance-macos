import AppKit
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
        #expect(readout.items.map(\.top) == ["12%", "RAM", "PWR"])
        #expect(readout.items.map(\.bottom) == ["65°", "71%", "12W"])
        #expect(readout.items.map(\.side) == ["CPU", nil, nil])
        #expect(readout.tooltip == "CPU 12%\nCPU temperature 65°C\nRAM 71%\nPower 12 W")

        let separate = MenuBarReadout(live: [reading()], chosen: [.power, .cpu, .memory], mergesTemperatures: false)
        #expect(separate.items.map(\.top) == ["CPU", "RAM", "PWR"])
        #expect(separate.items.map(\.bottom) == ["12%", "71%", "12W"])
        #expect(separate.tooltip == "CPU 12%\nRAM 71%\nPower 12 W")
    }

    @Test func mergedTemperaturesAreNotShownTwice() {
        let merged = MenuBarReadout(live: [reading()], chosen: all)
        #expect(merged.items.map(\.kind) == [.cpu, .gpu, .memory, .power, .network, .battery])
        #expect(merged.items.compactMap(\.side) == ["CPU", "GPU"])
        #expect(MenuBarImage.width(merged) < MenuBarImage.width(MenuBarReadout(live: [reading()], chosen: all, mergesTemperatures: false)))
        // On its own, a temperature has nothing to go below.
        let mixed = MenuBarReadout(live: [reading()], chosen: [.cpu, .gpuTemperature])
        #expect(mixed.items.map(\.kind) == [.cpu, .gpuTemperature])
        #expect(mixed.items.map(\.side) == ["CPU", nil])
    }

    @Test func mergingNeedsATemperature() {
        let bare = reading(sensors: .init())
        let item = MenuBarReadout(live: [bare], chosen: [.cpu]).items.first
        #expect(item?.side == nil && item?.top == "CPU" && item?.bottom == "12%")
        // One missing value changes nothing but the number.
        let hiccup = MenuBarReadout(live: [reading(), bare], chosen: [.cpu]).items.first
        #expect(hiccup?.side == "CPU" && hiccup?.top == "12%" && hiccup?.bottom == "–")
        // Without GPU use, its temperature stands alone.
        #expect(MenuBarReadout(live: [reading(gpu: nil)], chosen: [.gpu, .gpuTemperature]).items.map(\.kind) == [.gpuTemperature])
    }

    @Test @MainActor func settingsSayWhereAMergedTemperatureIs() {
        let preferences = Preferences(defaults: nil)
        preferences.menuBarItems = [.cpu]
        func merged(_ now: SystemReading) -> [Preferences.MenuBarItem] {
            MenuBarChoice.all(now, preferences).filter(\.isMerged).map(\.item)
        }
        #expect(merged(reading()) == [.cpuTemperature])
        #expect(merged(reading(sensors: .init())).isEmpty)
        preferences.menuBarItems = [.cpu, .gpu]
        #expect(merged(reading()) == [.cpuTemperature, .gpuTemperature])
        #expect(merged(reading(gpu: nil)) == [.cpuTemperature])
        preferences.mergesTemperatures = false
        #expect(merged(reading()).isEmpty)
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
        let waiting = MenuBarReadout(live: [], chosen: all, mergesTemperatures: false)
        #expect(waiting.items.map(\.kind) == Preferences.MenuBarItem.allCases)
        #expect(waiting.items.allSatisfy { $0.bottom == "–" })

        let bare = reading(gpu: nil, sensors: .init())
        #expect(MenuBarReadout(live: [bare], chosen: all).items.map(\.kind) == [.cpu, .memory, .network])
        // A single missing value doesn't make an item disappear.
        let hiccup = MenuBarReadout(live: [reading(), bare], chosen: all, mergesTemperatures: false)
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

    /// Nothing may touch the edge of the image, where it would be cut off.
    @Test func nothingIsCutOff() throws {
        for kind in Preferences.MenuBarItem.allCases {
            for (merges, share) in [(true, 0.03), (true, 1), (false, 0.08), (false, 1)] {
                let sensors = SensorReading(
                    systemPower: 88, temperatures: [.init(id: "a", part: .cpu, celsius: 108), .init(id: "b", part: .gpu, celsius: 88)],
                    battery: .init(level: share, isPluggedIn: false, isCharging: false)
                )
                let now = reading(cpu: share, used: 16 * share, gpu: share, sensors: sensors)
                let image = MenuBarImage.make(MenuBarReadout(live: [now], chosen: [kind], mergesTemperatures: merges))
                let wide = Int(image.size.width) * 4, high = Int(image.size.height) * 4
                let bitmap = try #require(NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: wide, pixelsHigh: high, bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
                ))
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                image.draw(in: NSRect(x: 0, y: 0, width: wide, height: high))
                NSGraphicsContext.restoreGraphicsState()
                func ink(_ x: Int, _ y: Int) -> Bool { (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 }
                let sides = (0..<high).contains { ink(0, $0) || ink(wide - 1, $0) }
                let ends = (0..<wide).contains { ink($0, 0) || ink($0, high - 1) }
                let isEmpty = !(0..<wide).contains { x in (0..<high).contains { ink(x, $0) } }
                #expect(!sides && !ends && !isEmpty, "\(kind), merged: \(merges), \(share)")
            }
        }
    }

    @Test func widthStaysTheSameAsNumbersChange() {
        for (format, merges) in [(Preferences.MemoryFormat.percent, true), (.gigabytes, true), (.percent, false), (.gigabytes, false)] {
            for total in [16.0, 128] {
                func width(_ share: Double, _ watts: Double, _ celsius: Double, _ rate: Double) -> CGFloat {
                    var now = reading(cpu: share, used: total * share, total: total, gpu: share, sensors: SensorReading(
                        systemPower: watts,
                        temperatures: [.init(id: "a", part: .cpu, celsius: celsius), .init(id: "b", part: .gpu, celsius: celsius)],
                        battery: .init(level: share, isPluggedIn: false, isCharging: false)
                    ))
                    now.networkIn = rate
                    now.networkOut = rate
                    let readout = MenuBarReadout(
                        live: [now], chosen: all, mergesTemperatures: merges, memoryFormat: format, unit: .fahrenheit
                    )
                    return MenuBarImage.width(readout)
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
