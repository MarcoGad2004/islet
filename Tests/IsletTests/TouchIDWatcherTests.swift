import XCTest
@testable import Islet

/// The log lines seen on the owner's Mac (RESEARCH.md "Touch ID unlock and finger-on").
final class TouchIDWatcherTests: XCTestCase {
    private func event(_ s: String) -> String? { TouchIDWatcher.event(for: s).map { String(describing: $0) } }

    func testUnlockKind() {
        XCTAssertEqual(event("-[LWScreenLockAuthentication _authSuccessUsingPassword:forUser:] | Screen unlock succeeded via auth service: la, did NOT unlock the user's keychain"), "unlockedWithTouchID")
        XCTAssertEqual(event("-[LWScreenLockAuthentication _authSuccessUsingPassword:forUser:] | Screen unlock succeeded using password, attempting to unlock the login keychain"), "unlockedWithPassword")
        XCTAssertEqual(event("Keybag is locked, setting promptForPassword = YES"), "passwordRequired")
    }

    func testFingerAndMatch() {
        XCTAssertEqual(event("MechanismTouchId[3328](run) has received finger-on from <BKMatchTouchIDOperation: 0x1>"), "fingerOn")
        XCTAssertEqual(event("MechanismTouchId[3328](run) has received finger-off from <BKMatchTouchIDOperation: 0x1>"), "fingerOff")
        XCTAssertEqual(event("matchResult:timestamp: MATCH 501: 1234-ABCD"), "match")
        XCTAssertEqual(event("matchResult:timestamp: NO MATCH"), "noMatch")
        XCTAssertNil(event("sendDistributedNotification: com.apple.screenIsUnlocked, with object:501"))
    }
}
