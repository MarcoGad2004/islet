import XCTest
@testable import Islet

final class ReleaseNotesTests: XCTestCase {
    private let full = """
    Copy codes from the notch, and
    watch a speed test.

    **New**

    - **Copy sign-in codes.** A notification shows a button.
      - A detail that isn't a change of its own.
    - **Say "Test speed again".** It has room.
    - A plain line without a name.
    - **Three.** x
    - **Four.** x

    **Fixes**

    - **The slider didn't move.** It does now.
    """

    func testSummaryIsTheOpeningParagraph() {
        XCTAssertEqual(ReleaseNotes(full).summary, "Copy codes from the notch, and watch a speed test.")
        XCTAssertNil(ReleaseNotes("**New**\n\n- **A.** b").summary)
    }

    func testChangesAreNamedByTheirBoldWords() {
        let n = ReleaseNotes(full)
        XCTAssertEqual(n.changes, ["Copy sign-in codes", "Say \"Test speed again\"", "A plain line without a name", "Three", "Four"])
        XCTAssertEqual(n.fixes, ["The slider didn't move"])
        XCTAssertEqual(n.highlights.count, 4)
        XCTAssertEqual(n.rest, "1 more and 1 fix")
        XCTAssertEqual(n.highlightsTitle, "WHAT'S NEW")
    }

    func testOnlyFixes() {
        let n = ReleaseNotes("A crash fix.\n\n**Fixes**\n\n- **One.** a\n- **Two.** b")
        XCTAssertEqual(n.highlights, ["One", "Two"])
        XCTAssertEqual(n.highlightsTitle, "FIXED")
        XCTAssertNil(n.rest)
    }

    /// Several versions at once: the newest one's summary, and everyone's changes.
    func testSkippedVersions() {
        let n = ReleaseNotes("## 1.6\n\nSix.\n\n**New**\n\n- **A.** a\n\n**Fixes**\n\n- **B.** b\n\n## 1.5\n\nFive.\n\n- **C.** c")
        XCTAssertEqual(n.summary, "Six.")
        XCTAssertEqual(n.changes, ["A", "C"])
        XCTAssertEqual(n.fixes, ["B"])
    }

    func testEmptyNotes() {
        let n = ReleaseNotes(" \n")
        XCTAssertTrue(n.isEmpty)
        XCTAssertNil(n.summary); XCTAssertNil(n.rest)
        XCTAssertEqual(n.highlights, [])
    }

    /// Right of a 190 pt notch there are 129 pt: only music and a Focus together push Shazam out.
    func testShazamGivesWayOnlyToMusicAndFocus() {
        XCTAssertTrue(ControlStage.shazamFits(room: 129, media: true, focus: false))
        XCTAssertTrue(ControlStage.shazamFits(room: 129, media: false, focus: true))
        XCTAssertFalse(ControlStage.shazamFits(room: 129, media: true, focus: true))
        XCTAssertTrue(ControlStage.shazamFits(room: 146, media: true, focus: true))
    }

    @MainActor func testOfferedVersion() {
        let u = Updater.shared
        defer { u.preview(.idle, notes: "") }
        u.preview(.available("v9.9"), notes: full)
        XCTAssertEqual(u.offeredTag, "v9.9"); XCTAssertEqual(u.availableTag, "v9.9")
        XCTAssertEqual(u.releaseNotes, ReleaseNotes(full))
        u.preview(.downloading("v9.9"), notes: full)
        XCTAssertEqual(u.offeredTag, "v9.9"); XCTAssertNil(u.availableTag)
        u.preview(.failed("No"), notes: full, failedTag: "v9.9")
        XCTAssertEqual(u.offeredTag, "v9.9")
        // A check that failed isn't an update that failed.
        u.preview(.failed("No"), notes: full)
        XCTAssertNil(u.offeredTag)
        u.preview(.upToDate, notes: "", failedTag: "v9.9")
        XCTAssertNil(u.offeredTag)
    }
}
