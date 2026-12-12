import XCTest
@testable import Islet

final class TimerTests: XCTestCase {
    func testDurations() {
        XCTAssertEqual(TimerDuration.parse("10"), 600)
        XCTAssertEqual(TimerDuration.parse("10 min"), 600)
        XCTAssertEqual(TimerDuration.parse("10m"), 600)
        XCTAssertEqual(TimerDuration.parse("10 minutes"), 600)
        XCTAssertEqual(TimerDuration.parse("90 sec"), 90)
        XCTAssertEqual(TimerDuration.parse("1h30"), 5400)
        XCTAssertEqual(TimerDuration.parse("1 hr 30 min"), 5400)
        XCTAssertEqual(TimerDuration.parse("1 hour and 5 minutes"), 3900)
        XCTAssertEqual(TimerDuration.parse("5m30"), 330)
        XCTAssertEqual(TimerDuration.parse("1.5 hours"), 5400)
        XCTAssertEqual(TimerDuration.parse("1:30"), 90)
        XCTAssertEqual(TimerDuration.parse("1:30:00"), 5400)
        XCTAssertEqual(TimerDuration.parse("half an hour"), 1800)
        XCTAssertEqual(TimerDuration.parse("an hour"), 3600)
        XCTAssertEqual(TimerDuration.parse("a minute"), 60)
    }

    func testNotDurations() {
        XCTAssertNil(TimerDuration.parse(""))
        XCTAssertNil(TimerDuration.parse("min"))
        XCTAssertNil(TimerDuration.parse("0"))
        XCTAssertNil(TimerDuration.parse("10 apples"))
        XCTAssertNil(TimerDuration.parse("25 hours"))
        XCTAssertNil(TimerDuration.parse("1:3"))
        XCTAssertNil(TimerDuration.parse("1:75"))
    }

    func testSearchCommands() {
        XCTAssertEqual(SearchCommand.parse("timer 10 min"), .timer(600))
        XCTAssertEqual(SearchCommand.parse("Timer for 5 minutes"), .timer(300))
        XCTAssertEqual(SearchCommand.parse("10 min timer"), .timer(600))
        XCTAssertEqual(SearchCommand.parse("set a timer for 1:30"), .timer(90))
        XCTAssertEqual(SearchCommand.parse("start a 5-minute timer"), .timer(300))
        XCTAssertEqual(SearchCommand.parse("cancel timer"), .cancelTimer)
        XCTAssertNil(SearchCommand.parse("timer"))
        XCTAssertNil(SearchCommand.parse("10 min"))
        XCTAssertNil(SearchCommand.parse("timer app"))
    }

    func testStateAndText() {
        let now = Date()
        var s = TimerState(total: 600, endsAt: now.addingTimeInterval(300))
        XCTAssertTrue(s.running)
        XCTAssertEqual(s.left(at: now), 300, accuracy: 0.01)
        XCTAssertEqual(s.fraction(at: now), 0.5, accuracy: 0.001)
        s.pausedLeft = 120; s.endsAt = nil
        XCTAssertTrue(s.paused)
        XCTAssertEqual(s.left(at: now.addingTimeInterval(1000)), 120)
        s.doneAt = now
        XCTAssertTrue(s.done)
        XCTAssertEqual(s.left(), 0)
        XCTAssertEqual(s.name, "10 min timer")
        XCTAssertEqual(TimerDuration.spoken(5400), "1 hr 30 min")
        XCTAssertEqual(TimerDuration.clock(59.2), "1:00")
        XCTAssertEqual(TimerDuration.clock(3900), "1:05:00")
    }
}
