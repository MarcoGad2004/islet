import XCTest
@testable import Islet

final class ConnectAttemptTests: XCTestCase {
    func testCancelledIsUndone() {
        let a = ConnectAttempt()
        XCTAssertFalse(a.isCancelled)
        XCTAssertFalse(a.shouldUndo)
        a.cancel()
        XCTAssertTrue(a.isCancelled)
        XCTAssertTrue(a.shouldUndo)
    }

    /// Cancelled, then asked for again: what the first try connected is wanted, so it's left alone.
    func testAskedForAgainIsKept() {
        let a = ConnectAttempt()
        a.cancel()
        a.replace()
        XCTAssertTrue(a.isCancelled)
        XCTAssertFalse(a.shouldUndo)
    }

    func testRemembersTheNetworkItJoined() {
        let a = ConnectAttempt()
        XCTAssertNil(a.joinedNetwork)
        a.markJoined("Cafe")
        XCTAssertEqual(a.joinedNetwork, "Cafe")
    }
}
