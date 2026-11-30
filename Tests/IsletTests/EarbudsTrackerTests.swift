import XCTest
@testable import Islet

/// Which added case shows the card, and when a hidden card ends the opening (`EarbudsTracker`).
final class EarbudsTrackerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private func reading(_ pair: String, caseLevel: Int = 50) -> EarbudsReading {
        EarbudsReading(model: 0x2024, name: pair, pro: true, earbuds: 90, caseLevel: caseLevel, earbudsCharging: true,
                       caseCharging: false, address: pair)
    }

    func testShowsOnlyWithinReach() {
        var t = EarbudsTracker()
        t.hear(reading("a"), pair: "a", open: true, rssi: -70, at: start)
        XCTAssertEqual(t.decide(at: start), .hidden(lidClosed: true))
        var u = EarbudsTracker()
        u.hear(reading("a"), pair: "a", open: true, rssi: -40, at: start)
        XCTAssertEqual(u.decide(at: start), .open(reading("a")))
    }

    func testADipDoesNotHideTheCardOrEndTheOpening() {
        var t = EarbudsTracker()
        t.hear(reading("a"), pair: "a", open: true, rssi: -50, at: start)
        XCTAssertEqual(t.decide(at: start), .open(reading("a")))
        // A hand moving: a few weaker messages, still above the band's lower edge after smoothing.
        var now = start
        for _ in 0..<3 {
            now += 0.1
            t.hear(reading("a"), pair: "a", open: true, rssi: -64, at: now)
            XCTAssertEqual(t.decide(at: now), .open(reading("a")))
        }
        // Carried a step away, still open: no card, but the opening goes on.
        for _ in 0..<10 {
            now += 0.1
            t.hear(reading("a"), pair: "a", open: true, rssi: -80, at: now)
        }
        XCTAssertEqual(t.decide(at: now), .hidden(lidClosed: false))
        // Brought back: it has to come within reach again.
        for _ in 0..<10 {
            now += 0.1
            t.hear(reading("a"), pair: "a", open: true, rssi: -45, at: now)
        }
        XCTAssertEqual(t.decide(at: now), .open(reading("a")))
    }

    func testClosingEndsTheOpeningAtOnce() {
        var t = EarbudsTracker()
        t.hear(reading("a"), pair: "a", open: true, rssi: -45, at: start)
        _ = t.decide(at: start)
        t.hear(reading("a"), pair: "a", open: false, rssi: -45, at: start + 0.1)
        XCTAssertEqual(t.decide(at: start + 0.1), .hidden(lidClosed: true))
    }

    func testSilenceEndsTheOpening() {
        var t = EarbudsTracker()
        t.hear(reading("a"), pair: "a", open: true, rssi: -45, at: start)
        _ = t.decide(at: start)
        XCTAssertEqual(t.decide(at: start + 2), .open(reading("a")))
        XCTAssertEqual(t.decide(at: start + 3.5), .hidden(lidClosed: true))
    }

    func testTheNearestPairShowsAndARemovedOneGoes() {
        var t = EarbudsTracker()
        t.hear(reading("a"), pair: "a", open: true, rssi: -55, at: start)
        t.hear(reading("b"), pair: "b", open: true, rssi: -35, at: start)
        XCTAssertEqual(t.decide(at: start), .open(reading("b")))
        t.prune(keeping: ["a"], at: start)
        XCTAssertEqual(t.decide(at: start), .open(reading("a")))
    }
}
