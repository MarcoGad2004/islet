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

    func testAddedPairsAreKeptAndRemoved() throws {
        let suite = "EarbudsChoiceTests"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        d.removePersistentDomain(forName: suite)
        // Nothing shows the card until it's added, not even a pair with the user's name.
        XCTAssertEqual(EarbudsChoice.stored(d), [:])
        EarbudsChoice.add(mine, to: d)
        EarbudsChoice.add(friend, to: d)
        EarbudsChoice.add(mine, to: d)
        XCTAssertEqual(EarbudsChoice.stored(d), [mine.id: mine.name, friend.id: friend.name])
        EarbudsChoice.remove(friend.id, from: d)
        XCTAssertEqual(EarbudsChoice.stored(d), [mine.id: mine.name])
    }

    /// 1.7.6 clears every AirPods setting the first time it runs, and never again.
    func testSettingsAreClearedOnce() throws {
        let suite = "EarbudsResetTests"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        d.removePersistentDomain(forName: suite)
        d.set(false, forKey: Feature.earbudsKey)
        d.set([mine.id], forKey: "earbudsAllowed")
        d.set(false, forKey: Feature.shazamKey)
        EarbudsChoice.add(friend, to: d)
        EarbudsChoice.resetOnce(d)
        XCTAssertNil(d.object(forKey: Feature.earbudsKey))
        XCTAssertNil(d.object(forKey: "earbudsAllowed"))
        XCTAssertEqual(EarbudsChoice.stored(d), [:])
        XCTAssertEqual(d.object(forKey: Feature.shazamKey) as? Bool, false) // nothing else is touched
        // What's set up from then on stays.
        EarbudsChoice.add(mine, to: d)
        d.set(false, forKey: Feature.earbudsKey)
        EarbudsChoice.resetOnce(d)
        XCTAssertEqual(EarbudsChoice.stored(d), [mine.id: mine.name])
        XCTAssertEqual(d.object(forKey: Feature.earbudsKey) as? Bool, false)
    }

    // MARK: Adding by opening and closing the case

    private let a = UUID(), b = UUID()

    func testOpenThenCloseAdds() {
        var l = EarbudsLearner()
        XCTAssertEqual(l.hear(a, pair: mine, open: true, near: true), .opened(mine.name))
        XCTAssertNil(l.hear(a, pair: mine, open: true, near: true)) // said once
        // The hand weakens the signal as it closes the lid.
        XCTAssertEqual(l.hear(a, pair: mine, open: false, near: false), .learned(mine))
        XCTAssertNil(l.hear(a, pair: mine, open: false, near: true)) // the rest of the closing burst
    }

    func testClosingAloneOrFarAwayDoesNothing() {
        var l = EarbudsLearner()
        XCTAssertNil(l.hear(a, pair: mine, open: false, near: true))
        XCTAssertNil(l.hear(a, pair: mine, open: true, near: false))
        XCTAssertNil(l.hear(a, pair: mine, open: false, near: false))
    }

    func testAStrangersCaseIsRefusedAndListeningGoesOn() {
        var l = EarbudsLearner()
        XCTAssertEqual(l.hear(a, pair: nil, open: true, near: true), .opened(nil))
        XCTAssertEqual(l.hear(a, pair: nil, open: false, near: true), .unrecognised)
        XCTAssertEqual(l.hear(b, pair: mine, open: true, near: true), .opened(mine.name))
        XCTAssertEqual(l.hear(b, pair: mine, open: false, near: true), .learned(mine))
    }

    func testAStrangersCaseDoesNotInterruptARecognisedOne() {
        var l = EarbudsLearner()
        _ = l.hear(a, pair: mine, open: true, near: true)
        XCTAssertNil(l.hear(b, pair: nil, open: true, near: true))
        XCTAssertNil(l.hear(b, pair: nil, open: false, near: true))
        XCTAssertEqual(l.hear(a, pair: mine, open: false, near: true), .learned(mine))
    }

    /// macOS may only recognise a case after its first message, and a later one can come without its name.
    func testRecognisedPartWay() {
        var l = EarbudsLearner()
        XCTAssertEqual(l.hear(a, pair: nil, open: true, near: true), .opened(nil))
        XCTAssertEqual(l.hear(a, pair: mine, open: true, near: true), .opened(mine.name))
        XCTAssertNil(l.hear(a, pair: nil, open: true, near: true))
        XCTAssertEqual(l.hear(a, pair: nil, open: false, near: true), .learned(mine))
    }
}
