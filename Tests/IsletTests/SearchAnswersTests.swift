import XCTest
@testable import Islet

final class SearchAnswersTests: XCTestCase {
    func testUnits() {
        XCTAssertEqual(SearchUnits.answer("10 km in mi")?.value, "6.21 mi")
        XCTAssertEqual(SearchUnits.answer("10km")?.value, "6.21 mi")
        XCTAssertEqual(SearchUnits.answer("72 F in C")?.value, "22.22°C")
        XCTAssertEqual(SearchUnits.answer("100 c")?.value, "212°F")
        XCTAssertEqual(SearchUnits.answer("5 lb to kg")?.value, "2.27 kg")
        XCTAssertEqual(SearchUnits.answer("10 in in cm")?.value, "25.4 cm")
        XCTAssertEqual(SearchUnits.answer("1.5 fl oz in ml")?.value, "44.36 mL")
        XCTAssertEqual(SearchUnits.answer("1,000 m in km")?.value, "1 km")
        XCTAssertEqual(SearchUnits.answer("10 km in mi")?.detail, "10 km =")
        XCTAssertNil(SearchUnits.answer("10 km in kg"))      // not the same kind
        XCTAssertNil(SearchUnits.answer("10"))
        XCTAssertNil(SearchUnits.answer("km"))
        XCTAssertNil(SearchUnits.answer("5 in a row"))
        XCTAssertNil(SearchUnits.answer("2 fast"))
    }

    func testDates() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 18)))
        func a(_ s: String) -> SearchAnswer? { SearchDates.answer(s, now: now, calendar: cal) }
        XCTAssertEqual(a("days until Dec 25")?.value, "25 days from today")
        XCTAssertEqual(a("days until Dec 25")?.detail, "Friday, December 25, 2026")
        XCTAssertEqual(a("how many days to christmas?")?.value, "25 days from today")
        XCTAssertEqual(a("december 1")?.value, "Tomorrow")
        XCTAssertEqual(a("nov 30")?.value, "Today")
        XCTAssertEqual(a("days since jan 1")?.value, "333 days ago")
        XCTAssertEqual(a("jan 1")?.value, "32 days from today")       // the next one
        XCTAssertEqual(a("25th december 2027")?.value, "390 days from today")
        XCTAssertNil(a("christmas"))     // a named day alone stays a search
        XCTAssertNil(a("march"))
        XCTAssertNil(a("feb 30"))
        XCTAssertNil(a("may the force"))
    }

    func testCommands() {
        XCTAssertEqual(SearchCommand.parse("wifi off"), .wifi(false))
        XCTAssertEqual(SearchCommand.parse("Wi-Fi"), .wifi(nil))
        XCTAssertEqual(SearchCommand.parse("turn off wifi"), .wifi(false))
        XCTAssertEqual(SearchCommand.parse("turn bluetooth on"), .bluetooth(true))
        XCTAssertEqual(SearchCommand.parse("dark mode"), .darkMode(nil))
        XCTAssertEqual(SearchCommand.parse("light mode"), .darkMode(false))
        XCTAssertEqual(SearchCommand.parse("focus work"), .focus("Work"))
        XCTAssertEqual(SearchCommand.parse("work focus"), .focus("Work"))
        XCTAssertEqual(SearchCommand.parse("focus off"), .focusOff)
        XCTAssertEqual(SearchCommand.parse("dnd"), .focus(nil))
        XCTAssertEqual(SearchCommand.parse("volume 30"), .volume(30))
        XCTAssertEqual(SearchCommand.parse("set volume to 30%"), .volume(30))
        XCTAssertEqual(SearchCommand.parse("vol 250"), .volume(100))
        XCTAssertEqual(SearchCommand.parse("brightness"), .brightness(nil))
        XCTAssertEqual(SearchCommand.parse("airpods"), .airpods)
        XCTAssertEqual(SearchCommand.parse("low power on"), .lowPower(true))
        XCTAssertEqual(SearchCommand.parse("storage"), .stats(.storage))
        XCTAssertEqual(SearchCommand.parse("clean up"), .stats(.cleanUp))
        XCTAssertEqual(SearchCommand.parse("cpu"), .stats(.cpu))
        XCTAssertNil(SearchCommand.parse("wif"))
        XCTAssertNil(SearchCommand.parse("volume up please"))
        XCTAssertNil(SearchCommand.parse("safari"))
        XCTAssertNil(SearchCommand.parse("focusrite"))
    }
}
