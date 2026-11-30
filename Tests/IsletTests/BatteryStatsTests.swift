import XCTest
@testable import Islet

/// The battery history behind the menu bar battery's stats, and the stats' wording.
@MainActor
final class BatteryStatsTests: XCTestCase {
    private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func state(_ percent: Int, ac: Bool, charging: Bool = false) -> PowerMonitor.State {
        var s = PowerMonitor.State()
        s.percent = percent
        s.onAC = ac
        s.charging = charging
        return s
    }

    func testParsesPowerdLog() {
        let log = """
        2026-11-23 09:37:41 -0700 Sleep               \tEntering Sleep state due to 'Maintenance Sleep':TCPKeepAlive=active Using Batt (Charge:41%) 95 secs
        2026-11-23 09:54:12 -0700 Assertions          \tSummary- [System: PrevIdle DeclUser SysAct kDisp] Using AC(Charge: 40)
        2026-11-23 09:55:00 -0700 Wake                \tsomething without a charge
        """
        let samples = BatteryHistory.parseLog(log, since: .distantPast)
        XCTAssertEqual(samples.map(\.percent), [41, 40])
        XCTAssertEqual(samples.map(\.onAC), [false, true])
        XCTAssertEqual(samples[1].time.timeIntervalSince(samples[0].time), 16 * 60 + 31)
    }

    func testRecordsChangesAndTicks() {
        let h = BatteryHistory(file: nil)
        h.record(state(50, ac: true), at: t0)
        h.record(state(50, ac: true), at: t0.addingTimeInterval(60)) // nothing new
        h.record(state(51, ac: true), at: t0.addingTimeInterval(120))
        h.record(state(51, ac: true), at: t0.addingTimeInterval(120 + BatteryHistory.interval))
        XCTAssertEqual(h.samples.map(\.percent), [50, 51, 51])
    }

    /// 2.0: ten days are kept (for the usage chart), and the display's sleep and wake each make a sample.
    func testKeepsTenDaysAndScreenState() {
        let h = BatteryHistory(file: nil)
        h.record(state(90, ac: false), at: t0)
        h.record(state(85, ac: false), at: t0.addingTimeInterval(3600))
        h.record(state(80, ac: false), at: t0.addingTimeInterval(9 * 24 * 3600))
        XCTAssertEqual(h.samples.map(\.percent), [90, 85, 80])
        h.record(state(70, ac: false), at: t0.addingTimeInterval(11 * 24 * 3600))
        // The first two are past ten days; the last of them stays to carry the line to the window's edge.
        XCTAssertEqual(h.samples.map(\.percent), [85, 80, 70])
        XCTAssertEqual(h.samples.last?.screenOn, true)
        h.screenChanged(false)
        XCTAssertEqual(h.samples.last?.screenOn, false)
        XCTAssertEqual(h.samples.last?.percent, 70)
    }

    /// An empty policy list on battery keeps the last limit seen; on the charger it means the limit is off.
    func testChargeLimitRememberedOnBattery() {
        let d = UserDefaults(suiteName: "islet-test-\(UUID().uuidString)")!
        XCTAssertEqual(PowerMonitor.rememberedChargeLimit(85, onAC: true, defaults: d), 85)
        XCTAssertEqual(PowerMonitor.rememberedChargeLimit(nil, onAC: false, defaults: d), 85)
        // Just plugged in, powerd's list not filled yet: still 85, not "no limit".
        XCTAssertEqual(PowerMonitor.rememberedChargeLimit(nil, onAC: true, settled: false, defaults: d), 85)
        XCTAssertNil(PowerMonitor.rememberedChargeLimit(nil, onAC: true, defaults: d))
        XCTAssertNil(PowerMonitor.rememberedChargeLimit(nil, onAC: false, defaults: d))
    }

    /// The usage chart: screen-on minutes and charge used, per bucket; a long gap counts no screen time.
    func testUsageBuckets() {
        typealias S = BatteryHistory.Sample
        let samples = [
            S(time: t0, percent: 50, onAC: false, screenOn: true),
            S(time: t0.addingTimeInterval(600), percent: 48, onAC: false, screenOn: true),
            S(time: t0.addingTimeInterval(1200), percent: 47, onAC: false, screenOn: false),
            S(time: t0.addingTimeInterval(4000), percent: 46, onAC: false, screenOn: true), // after a gap
            S(time: t0.addingTimeInterval(4300), percent: 46, onAC: true, screenOn: true),
        ]
        let buckets = [DateInterval(start: t0, duration: 3600), DateInterval(start: t0.addingTimeInterval(3600), duration: 3600)]
        let u = BatteryHistory.usage(samples, buckets: buckets, now: t0.addingTimeInterval(4600))
        XCTAssertEqual(u[0].screenMinutes, 20, accuracy: 0.01)
        XCTAssertEqual(u[0].batteryUsed, 3)
        // 4000 to 4600 s: ten minutes on, all in the second hour; the drop to 46 lands there too.
        XCTAssertEqual(u[1].screenMinutes, 10, accuracy: 0.01)
        XCTAssertEqual(u[1].batteryUsed, 1)
    }

    /// Apps Using Significant Energy: helpers count under their app; the list is the average over the readings.
    func testSignificantEnergyApps() {
        XCTAssertEqual(EnergyApps.appBundle("/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Google Chrome Helper (Renderer)"),
                       "/Applications/Google Chrome.app")
        XCTAssertEqual(EnergyApps.appBundle("/System/Applications/Music.app/Contents/MacOS/Music"), "/System/Applications/Music.app")
        XCTAssertNil(EnergyApps.appBundle("/usr/libexec/trustd"))
        let readings: [[String: Double]] = [["/A.app": 4, "/B.app": 1], ["/A.app": 2, "/B.app": 2.5], ["/C.app": 9]]
        let list = EnergyApps.significant(readings)
        XCTAssertEqual(list.map(\.id), ["/C.app", "/A.app"]) // C 3 W, A 2 W, B 1.17 W (under 1.5)
        XCTAssertEqual(list[1].watts, 2, accuracy: 0.001)
    }

    /// The plug-in event's line (owner's wording, 2026-11-30).
    func testChargerLine() {
        var c = ChargerSummary(watts: 60, limit: 85, minutes: 47)
        XCTAssertEqual(c.leftText, "60 W charger")
        XCTAssertEqual(c.rightText, "Reaches 85% in 47 min")
        c.limit = nil; c.minutes = 85
        XCTAssertEqual(c.rightText, "Fully charges in 1 hr 25 min")
        c.minutes = 120
        XCTAssertEqual(c.rightText, "Fully charges in 2 hr")
        c.minutes = nil
        XCTAssertEqual(c.rightText, "Charging to full")
        c.minutes = nil; c.limit = 85
        XCTAssertEqual(c.rightText, "Charging to 85%")
        c.slow = true
        XCTAssertEqual(c.leftText, "Slow charger · 60 W")
    }

    /// Right after plug-in the current is still ramping: the charger's spare power sets a floor; macOS's own time to
    /// full, once it has one, sets the pace.
    func testMinutesToLimit() {
        var d = PowerMonitor.Details()
        d.currentMAh = 1200; d.fullMAh = 6000; d.voltage = 12 // 14.4 of 72 Wh
        d.batteryWatts = 10; d.adapterWatts = 60; d.systemWatts = 10
        // 43.2 Wh to the 80% knee + 3.6 Wh at half power = 50.4 Wh-equivalent at 44 W (60 x 0.9 - 10).
        XCTAssertEqual(BatteryPage.minutesToFull(d, target: 85), 69)
        // macOS says 60 min to 100%: 72 Wh-equivalent an hour, so 85% is 42 min away.
        XCTAssertEqual(BatteryPage.minutesToFull(d, target: 85, macOS: 60), 42)
    }

    func testUnplugTime() {
        let h = BatteryHistory(file: nil)
        h.record(state(80, ac: true), at: t0)
        XCTAssertNil(h.unpluggedAt)
        h.record(state(80, ac: false), at: t0.addingTimeInterval(100))
        XCTAssertEqual(h.unpluggedAt, t0.addingTimeInterval(100))
        h.record(state(79, ac: false), at: t0.addingTimeInterval(200))
        XCTAssertEqual(h.unpluggedAt, t0.addingTimeInterval(100))
        h.record(state(79, ac: true), at: t0.addingTimeInterval(300))
        XCTAssertNil(h.unpluggedAt)
    }

    /// Islet started on battery: the log says when the charger came out.
    func testUnplugTimeFromLog() {
        let h = BatteryHistory(file: nil)
        let now = t0.addingTimeInterval(3 * 3600)
        h.record(state(60, ac: false), at: now)
        let logged = [
            BatteryHistory.Sample(time: t0, percent: 90, onAC: true),
            BatteryHistory.Sample(time: t0.addingTimeInterval(600), percent: 88, onAC: false),
            BatteryHistory.Sample(time: t0.addingTimeInterval(3600), percent: 75, onAC: false),
        ]
        h.merge(logged, now: now)
        XCTAssertEqual(h.unpluggedAt, t0.addingTimeInterval(600))
        XCTAssertEqual(h.samples.count, 4)
    }

    func testRecentCarriesTheChargeToBothEdges() {
        let h = BatteryHistory(file: nil)
        h.record(state(90, ac: false), at: t0)
        h.record(state(70, ac: false), at: t0.addingTimeInterval(13 * 3600))
        let now = t0.addingTimeInterval(14 * 3600)
        let recent = h.recent(hours: 12, now: now, current: state(65, ac: false))
        XCTAssertEqual(recent.first?.time, now.addingTimeInterval(-12 * 3600))
        XCTAssertEqual(recent.first?.percent, 90)
        XCTAssertEqual(recent.last?.percent, 65)
    }

    func testChargeRows() {
        var s = state(36, ac: false)
        s.minutesToEmpty = 187
        let rows = BatteryStatsView.chargeRows(s, PowerMonitor.Details(), unplugged: t0, now: t0.addingTimeInterval(26 * 3600 + 43 * 60))
        XCTAssertEqual(rows.map(\.0), ["Time Left", "Since Unplugged"])
        XCTAssertEqual(rows[0].1, BatteryStatsView.duration(187))
        XCTAssertTrue(rows[1].1.contains("26"))
        let charging = BatteryStatsView.chargeRows(state(40, ac: true, charging: true), PowerMonitor.Details(), unplugged: nil)
        XCTAssertEqual(charging.map(\.0), ["Time to Full"])
        // With a charge limit: the time to the limit, and the limit right under it.
        var limited = PowerMonitor.Details()
        limited.chargeLimit = 85
        limited.currentMAh = 3000; limited.fullMAh = 6000; limited.voltage = 12; limited.batteryWatts = 36
        let toLimit = BatteryStatsView.chargeRows(state(50, ac: true, charging: true), limited, unplugged: nil)
        XCTAssertEqual(toLimit.map(\.0), ["Time to 85%", "Charge Limit"])
        XCTAssertEqual(toLimit[0].1, BatteryStatsView.duration(48)) // 36 to 57.6 Wh (80%) at 36 W, then to 61.2 Wh at half that
    }

    func testIconIsTemplateUnlessColoured() {
        XCTAssertTrue(MenuBarBattery.image(percent: 50, charging: false, onAC: false, lowPower: false).isTemplate)
        XCTAssertFalse(MenuBarBattery.image(percent: 5, charging: false, onAC: false, lowPower: false).isTemplate)
        XCTAssertFalse(MenuBarBattery.image(percent: 50, charging: false, onAC: false, lowPower: true).isTemplate)
        // Green while charging; plugged in but not charging goes back to the menu bar's colour.
        XCTAssertFalse(MenuBarBattery.image(percent: 5, charging: true, onAC: true, lowPower: false).isTemplate)
        XCTAssertTrue(MenuBarBattery.image(percent: 80, charging: false, onAC: true, lowPower: false).isTemplate)
    }

    func testTemperatureReadsOrIsAbsent() {
        // On a MacBook the SMC answers with a room-ish temperature; elsewhere nothing.
        if let t = SMCSensors.temperature() { XCTAssertTrue((5...70).contains(t), "\(t)") }
        // The Mac's draw is always there; the battery's own sensor isn't kept in step with it, which is why the
        // diagram works the battery's share out from the other two.
        if let p = SMCSensors.power() { XCTAssertGreaterThan(p.system, 0) }
    }

    /// The diagram's labels add up whichever way the power goes.
    func testPowerFlowsAddUp() {
        func details(_ system: Double, _ input: Double?, _ battery: Double?) -> PowerMonitor.Details {
            var d = PowerMonitor.Details()
            d.systemWatts = system; d.adapterInWatts = input; d.batteryWatts = battery
            return d
        }
        // Charging: 57.6 in, 10.6 to the Mac, 47 to the battery.
        let charging = PowerFlows(state: state(33, ac: true, charging: true), details: details(10.6, 57.6, 47))
        XCTAssertEqual(charging.charger, (charging.mac ?? 0) + charging.chargerToBattery)
        XCTAssertEqual(charging.chargerToBattery, 47)
        XCTAssertEqual(charging.batteryToMac, 0)
        // A weak charger: the battery makes up the rest.
        let weak = PowerFlows(state: state(70, ac: true), details: details(45, 30, -15))
        XCTAssertEqual(weak.chargerToMac, 30)
        XCTAssertEqual(weak.batteryToMac, 15)
        XCTAssertEqual(weak.mac, 45)
        // On battery, small numbers keep a decimal and still add up.
        let battery = PowerFlows(state: state(30, ac: false), details: details(6.54, nil, -6.4))
        XCTAssertEqual(battery.batteryToMac, 6.5, accuracy: 0.001)
        XCTAssertEqual(battery.mac ?? 0, 6.5, accuracy: 0.001)
        XCTAssertNil(battery.charger)
        // Plugged in and resting: everything from the charger, nothing to the battery.
        let resting = PowerFlows(state: state(85, ac: true), details: details(9.1, 9.2, 0))
        XCTAssertEqual(resting.chargerToBattery, 0)
        XCTAssertEqual(resting.batteryToMac, 0)
    }

    /// Faster with more power, never racing, and a change of speed never moves the dashes backwards.
    func testFlowSpeed() {
        XCTAssertLessThan(FlowClock.speed(6), FlowClock.speed(50))
        XCTAssertEqual(FlowClock.speed(500), 30, accuracy: 0.001)
        let clock = FlowClock()
        var t = Date(timeIntervalSinceReferenceDate: 0)
        var last = clock.tick(t, watts: [5])[0]
        for step in 0..<60 {
            t += 1.0 / 60
            let now = clock.tick(t, watts: [step < 30 ? 5 : 90])[0]
            XCTAssertGreaterThan(now, last)
            last = now
        }
    }
}
