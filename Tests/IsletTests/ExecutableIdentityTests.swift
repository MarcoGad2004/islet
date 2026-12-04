import XCTest
@testable import Islet

final class ExecutableIdentityTests: XCTestCase {
    private let a = ExecutableIdentity(device: 1, inode: 10, size: 100, modifiedSeconds: 5, modifiedNanoseconds: 7)

    func testSameFileIsNotReplaced() {
        XCTAssertFalse(ExecutableIdentity.replaced(started: a, now: a))
    }

    func testGoneFileIsReplaced() {
        XCTAssertTrue(ExecutableIdentity.replaced(started: a, now: nil))
    }

    func testNewInodeSizeOrTimeIsReplaced() {
        var b = a; b.inode = 11
        XCTAssertTrue(ExecutableIdentity.replaced(started: a, now: b))
        b = a; b.size = 101
        XCTAssertTrue(ExecutableIdentity.replaced(started: a, now: b))
        b = a; b.modifiedNanoseconds = 8
        XCTAssertTrue(ExecutableIdentity.replaced(started: a, now: b))
    }

    func testUnreadStartNeverCounts() {
        XCTAssertFalse(ExecutableIdentity.replaced(started: nil, now: a))
        XCTAssertFalse(ExecutableIdentity.replaced(started: nil, now: nil))
    }

    func testReadsARealFile() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("id-\(UUID().uuidString)")
        try? Data("x".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = ExecutableIdentity.read(url.path)
        XCTAssertNotNil(first)
        XCTAssertEqual(first, ExecutableIdentity.read(url.path))
        try? FileManager.default.removeItem(at: url)
        XCTAssertNil(ExecutableIdentity.read(url.path))
    }
}
