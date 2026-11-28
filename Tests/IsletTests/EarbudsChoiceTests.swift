import XCTest
@testable import Islet

/// Whose AirPods case a broadcast came from, and which may show the card (RESEARCH.md "AirPods case").
final class EarbudsChoiceTests: XCTestCase {
    private let mine = PairedEarbuds(id: "38:c4:3a:16:ff:cd", name: "Marco’s AirPods Pro")
    private let friend = PairedEarbuds(id: "40:b3:fa:84:0d:d9", name: "Joystina’s AirPods Pro")

    private func data(_ hex: String) -> Data {
        Data(stride(from: 0, to: hex.count, by: 2).map { i in
            UInt8(hex[hex.index(hex.startIndex, offsetBy: i)...hex.index(hex.startIndex, offsetBy: i + 1)], radix: 16)!
        })
    }
    // Captured: the owner's case (macOS decoded the end of it), and a stranger's.
    private var ownCase: Data { data("4c00071901242055aab331000404e4e42039520216ffcd0610e796bfb5") }
    private var strangersCase: Data { data("4c00071901192004fa953100009a25b3a9ff826107e15a71dde5bf3320") }

    func testKnowsTheOwnersCaseByItsAddress() {
        XCTAssertEqual(PairedEarbuds.sender(of: ownCase, named: nil, among: [friend, mine]), mine)
        // The address decides over a name (both pairs are the same model, and names can be shared).
        XCTAssertEqual(PairedEarbuds.sender(of: ownCase, named: friend.name, among: [friend, mine]), mine)
    }

    func testAStrangersCaseIsNobodys() {
        XCTAssertNotNil(EarbudsReading.decode(strangersCase))
        XCTAssertNil(PairedEarbuds.sender(of: strangersCase, named: nil, among: [friend, mine]))
        XCTAssertNil(PairedEarbuds.sender(of: strangersCase, named: "", among: [friend, mine]))
        XCTAssertNil(PairedEarbuds.sender(of: ownCase, named: nil, among: [friend]))
    }

    func testTheNameIsTheFallbackUnlessShared() {
        XCTAssertEqual(PairedEarbuds.sender(of: strangersCase, named: friend.name, among: [friend, mine]), friend)
        let twin = PairedEarbuds(id: "00:11:22:33:44:55", name: friend.name)
        XCTAssertNil(PairedEarbuds.sender(of: strangersCase, named: friend.name, among: [friend, twin]))
    }

    func testBeforeAnyChoice() {
        XCTAssertEqual(EarbudsChoice.allowed([friend, mine], stored: nil, user: "Marco Gad"), [mine.id])
        XCTAssertEqual(EarbudsChoice.allowed([friend], stored: nil, user: "Marco Gad"), [friend.id])
        XCTAssertEqual(EarbudsChoice.allowed([friend, mine], stored: nil, user: "Someone"), [])
        XCTAssertEqual(EarbudsChoice.allowed([], stored: nil, user: ""), [])
    }

    func testAChoiceIsKeptAsIs() {
        XCTAssertEqual(EarbudsChoice.allowed([friend, mine], stored: [friend.id], user: "Marco Gad"), [friend.id])
        XCTAssertEqual(EarbudsChoice.allowed([mine], stored: [], user: "Marco Gad"), [])
    }
}
