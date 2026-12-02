import XCTest
@testable import Islet

/// The 2.0 motion engine's physics and Reveal's room check.
final class MotionEngineTests: XCTestCase {
    /// Many small frames and one big step land on the same point: the springs are solved, not sliced.
    func testSpringIsTheSameAtAnyFrameRate() {
        for damping in [0.5, 1.0, 1.4] {
            let p = SpringParams(response: 0.4, damping: damping)
            var fine = SpringValue(0, velocity: 300), coarse = fine
            for _ in 0..<12 { fine.advance(toward: 100, p, dt: 1.0 / 120) }
            coarse.advance(toward: 100, p, dt: 0.1)
            XCTAssertEqual(fine.value, coarse.value, accuracy: 1e-6, "damping \(damping)")
            XCTAssertEqual(fine.velocity, coarse.velocity, accuracy: 1e-5, "damping \(damping)")
        }
    }

    func testSpringSettlesOnItsTarget() {
        var s = SpringValue(0)
        for _ in 0..<240 { s.advance(toward: 50, SpringParams(.bouncy), dt: 1.0 / 120) }
        XCTAssertTrue(s.isSettled(at: 50))
    }

    /// Damping 1 never overshoots, so a shape shrinking on it can't dip under the notch.
    func testCriticalDampingNeverOvershoots() {
        var s = SpringValue(300, velocity: -2000)
        for _ in 0..<240 {
            s.advance(toward: 190, SpringParams(response: 0.3, damping: 1), dt: 1.0 / 120)
            XCTAssertGreaterThan(s.value, 190 - 1e-6)
        }
    }

    func testRubberBandGivesLessTheFurtherItGoes() {
        let a = RubberBand.offset(50, dimension: 100), b = RubberBand.offset(100, dimension: 100)
        XCTAssertLessThan(a, 50)
        XCTAssertLessThan(b - a, a)
        XCTAssertEqual(RubberBand.offset(-50, dimension: 100), -a, accuracy: 1e-9)
    }

    // MARK: Reveal

    private let open = IslandMetrics(sw: 500, sh: 34, bw: 500, bh: 276, tr: 0, br: 30, ic: 0)
    private let closed = IslandMetrics(sw: 190, sh: 34, bw: 190, bh: 0, tr: 0, br: 10, ic: 0)
    private let width: CGFloat = 560

    func testAPieceInsideTheOpenPanelFits() {
        let slot = CGRect(x: 280 - 234, y: 50, width: 468, height: 70)
        XCTAssertTrue(Reveal.fits(open, frame: slot, role: .primary, band: nil, spaceWidth: width))
        XCTAssertFalse(Reveal.fits(closed, frame: slot, role: .primary, band: nil, spaceWidth: width))
    }

    func testATuckedCornerNeedsTheCurveToClearIt() {
        // A slider in the panel's bottom corner: inside the bounding box, but the 30 pt rounding cuts it.
        let slot = CGRect(x: 280 - 249, y: 300, width: 40, height: 9)
        XCTAssertLessThan(Reveal.room(open, slot: slot, spaceWidth: width), 0)
    }

    func testDetailNeedsMoreRoomThanPrimary() {
        // 10 pt clear of the bottom edge: enough for primary, not for detail.
        let slot = CGRect(x: 280 - 100, y: 34 + 276 - 10 - 20, width: 200, height: 20)
        XCTAssertTrue(Reveal.fits(open, frame: slot, role: .primary, band: nil, spaceWidth: width))
        XCTAssertFalse(Reveal.fits(open, frame: slot, role: .detail, band: nil, spaceWidth: width))
    }

    func testABandOnlyChecksTheTop() {
        let page = CGRect(x: 280 - 234, y: 40, width: 468, height: 260)
        var opening = open; opening.bh = 80
        XCTAssertFalse(Reveal.fits(opening, frame: page, role: .primary, band: nil, spaceWidth: width))
        XCTAssertTrue(Reveal.fits(opening, frame: page, role: .primary, band: 48, spaceWidth: width))
    }
}
