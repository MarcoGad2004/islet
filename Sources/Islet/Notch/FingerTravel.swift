import AppKit
import OSLog

/// How far the fingers have really moved across the trackpad, in millimetres (2.0, owner 2026-12-02: a skip should
/// take about 2 cm of finger travel, however fast the swipe).
///
/// A scroll's deltas are points after macOS's scroll acceleration, so the same 2 cm reads as ~60 pt slowly and several
/// hundred quickly. The trackpad's own touches don't have that problem: each has a position across the pad (0 to 1)
/// and the pad's size (in points of 1/72 inch). A listen-only event tap watches the gesture events that carry them; it
/// never holds or changes an event. `x` sums the average sideways move of the fingers that stay down between two
/// events, so a finger landing or lifting doesn't make it jump.
@MainActor
final class FingerTravel {
    static let shared = FingerTravel()
    private static let log = Logger(subsystem: "com.marcogad.islet", category: "gesture")

    /// Total sideways travel since launch, in mm (+ right). Read it twice and subtract.
    private(set) var x: Double = 0
    /// When the last touch event arrived, and how many fingers were down.
    private(set) var updated: TimeInterval = 0
    private(set) var fingers = 0
    private var lastByIdentity: [Int: Double] = [:]
    private var tap: CFMachPort?
    private var logged = false

    /// Whether the touches are fresh enough to measure the gesture happening now (a scroll comes with them).
    func live(at now: TimeInterval) -> Bool { tap != nil && fingers >= 2 && now - updated < 0.1 }

    func start() {
        guard tap == nil else { return }
        // NSEvent.EventType.gesture: the trackpad's touch frames.
        let mask = CGEventMask(1) << CGEventMask(NSEvent.EventType.gesture.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                MainActor.assumeIsolated { if let t = FingerTravel.shared.tap { CGEvent.tapEnable(tap: t, enable: true) } }
            } else if let e = NSEvent(cgEvent: event), e.type == .gesture {
                // Plain numbers only across to the main actor: each finger's identity and position across the pad.
                let touches: [Touch] = e.touches(matching: .touching, in: nil).compactMap { t in
                    let w = Double(t.deviceSize.width)
                    return w > 0 ? Touch(id: t.identity.hash, mm: Double(t.normalizedPosition.x) * w / 72 * 25.4, padMM: w / 72 * 25.4) : nil
                }
                let at = e.timestamp
                MainActor.assumeIsolated { FingerTravel.shared.take(touches, at: at) }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                        eventsOfInterest: mask, callback: callback, userInfo: nil) else {
            Self.log.notice("finger travel: no event tap, skip swipes use scroll distance")
            return
        }
        tap = t
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    private struct Touch: Sendable { var id: Int; var mm: Double; var padMM: Double }

    private func take(_ touches: [Touch], at time: TimeInterval) {
        var moved = 0.0, shared = 0
        for t in touches {
            if let before = lastByIdentity[t.id] { moved += t.mm - before; shared += 1 }
        }
        if shared > 0 { x += moved / Double(shared) }
        lastByIdentity = Dictionary(touches.map { ($0.id, $0.mm) }, uniquingKeysWith: { a, _ in a })
        fingers = touches.count
        updated = time
        if !logged, let pad = touches.first?.padMM {
            logged = true
            Self.log.notice("finger travel: touches arrive (pad \(Int(pad)) mm wide)")
        }
    }
}
