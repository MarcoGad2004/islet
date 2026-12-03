import CoreLocation
import XCTest
@testable import Islet

/// Charging rules' choice of rule and limit (2.0).
final class ChargingRulesTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Phoenix")!
        c.locale = Locale(identifier: "en_US")
        return c
    }()

    /// 2026-12-02 is a Wednesday; 2026-12-05 a Saturday.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private var config: ChargingRulesConfig {
        var c = ChargingRulesConfig()
        c.enabled = true
        c.homeNetworks = ["Home"]
        c.homeLimit = 95
        c.weekendDifferent = true
        c.weekendLimit = 80
        c.awayOn = true
        c.awayLimit = 100
        return c
    }

    func testOffDecidesNothing() {
        var c = config
        c.enabled = false
        XCTAssertNil(c.decide(at: at(2, 12), home: true, calendar: calendar))
    }

    func testHomeWeekdayAndWeekend() {
        XCTAssertEqual(config.decide(at: at(2, 12), home: true, calendar: calendar), ChargingDecision(rule: .home, limit: 95))
        XCTAssertEqual(config.decide(at: at(5, 12), home: true, calendar: calendar), ChargingDecision(rule: .home, limit: 80))
        var same = config
        same.weekendDifferent = false
        XCTAssertEqual(same.decide(at: at(5, 12), home: true, calendar: calendar)?.limit, 95)
    }

    func testAway() {
        XCTAssertEqual(config.decide(at: at(2, 12), home: false, calendar: calendar), ChargingDecision(rule: .away, limit: 100))
        var c = config
        c.awayOn = false
        XCTAssertNil(c.decide(at: at(2, 12), home: false, calendar: calendar))
    }

    func testOvernightHoldsThenFinishesInTime() {
        // 11 PM to 7 AM, hold 80: 55 minutes to finish, so the limit lifts at 6:05.
        let night = config.decide(at: at(2, 23, 30), home: true, calendar: calendar)
        XCTAssertEqual(night?.rule, .overnight)
        XCTAssertEqual(night?.limit, 80)
        XCTAssertEqual(night?.fullBy, at(3, 7))
        XCTAssertEqual(config.decide(at: at(3, 3), home: true, calendar: calendar)?.limit, 80)
        let late = config.decide(at: at(3, 6, 10), home: true, calendar: calendar)
        XCTAssertEqual(late?.limit, 100)
        XCTAssertEqual(late?.finishing, true)
        XCTAssertEqual(late?.fullBy, at(3, 7))
        // Out of its hours, Home again.
        XCTAssertEqual(config.decide(at: at(3, 7, 0), home: true, calendar: calendar)?.rule, .home)
        XCTAssertEqual(config.decide(at: at(2, 22, 59), home: true, calendar: calendar)?.rule, .home)
    }

    func testOvernightOutranksAway() {
        XCTAssertEqual(config.decide(at: at(3, 1), home: false, calendar: calendar)?.rule, .overnight)
    }

    func testHomeByNetworkOrSpot() {
        var c = config
        XCTAssertTrue(c.isHome(ssid: "Home", location: nil))
        XCTAssertFalse(c.isHome(ssid: "Cafe", location: nil))
        c.homePlace = .init(latitude: 33.4484, longitude: -112.0740)
        let near = CLLocation(coordinate: .init(latitude: 33.4490, longitude: -112.0740), altitude: 0,
                              horizontalAccuracy: 30, verticalAccuracy: -1, timestamp: Date())
        let far = CLLocation(coordinate: .init(latitude: 33.4600, longitude: -112.0740), altitude: 0,
                             horizontalAccuracy: 30, verticalAccuracy: -1, timestamp: Date())
        XCTAssertTrue(c.isHome(ssid: "Cafe", location: near))
        XCTAssertFalse(c.isHome(ssid: nil, location: far))
    }

    func testOnHoldLine() {
        var s = ChargerSummary(watts: 96, limit: 85, minutes: 20)
        s.onHold = true
        s.percent = 85
        s.holdNote = "Limit 85%"
        XCTAssertEqual(s.leftText, "Charging on Hold · 85%")
        XCTAssertEqual(s.rightText, "Limit 85%")
        s.holdNote = nil
        XCTAssertEqual(s.rightText, "")
    }

    func testNearestOfferedLimit() {
        XCTAssertEqual(MacChargeLimit.nearest(83, in: [80, 85, 90, 95, 100]), 85)
        XCTAssertEqual(MacChargeLimit.nearest(50, in: [80, 85, 90, 95, 100]), 80)
    }
}
