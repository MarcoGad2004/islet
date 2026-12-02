import AppKit
import QuartzCore

/// A two-finger swipe left or right over playing media (DESIGN.md "Skip and previous").
///
/// While the fingers are down, `progress` follows them directly: 0 is as it was, 1 is the neighbouring song fully
/// pulled in (`IslandStore.skipDistance` of finger travel). When they lift, a spring takes it from exactly there at
/// the fingers' speed, to 1 (the song changes) or back to 0.
struct SkipState: Equatable {
    enum Phase: Equatable {
        /// Following the fingers.
        case tracking
        /// Lifted; the spring is taking it to 1 (`landing`) or 0.
        case releasing(landing: Bool)
        /// Landed: the icon has pushed and the filled disc holds until the player reports the new song (2.5 s at
        /// most), then `hand` springs 0 to 1 on Bouncy: the slot hands back and the real name arrives, together.
        case landed
    }

    /// +1 next (fingers left), -1 previous (fingers right); 0 until the fingers pick a side.
    var dir = 0
    var progress = 0.0
    /// How fast `progress` is changing (per second, smoothed): the names blur sideways with it.
    var speed = 0.0
    var phase = Phase.tracking
    /// The song's name when the swipe began: it rolls out while the incoming one rolls in.
    var fromTitle: String
    /// Where the song was when the swipe began, so a "previous" that restarts the same song still counts as arrived.
    var fromPosition = 0.0
    /// The player has reported the new song (a different name, or the same one restarted).
    var arrived = false
    /// After landing: 0 the disc holds, 1 handed back (Bouncy, so it can pass 1 for a beat).
    var hand = 0.0
    /// Counts landings, so the skip icon plays its push each time.
    var pushes = 0
    /// The trackpad has ticked as the pull caught.
    var caught = false

    var armed: Bool { progress >= 0.5 }
    var landed: Bool { phase == .landed }

    /// How much the slot on the swipe's side has made way for the icon (the app icon for next, the artwork for
    /// previous): 0 untouched, 1 fully replaced. After landing it hands back.
    var slotTaken: Double { landed ? 1 - Self.clamp(hand) : Self.clamp(progress * 2) }

    /// The slot's own content while it's taken: it shrinks away, and comes back from 65% through a clearing blur.
    var contentScale: Double { landed ? 0.65 + 0.35 * hand : 1 - 0.35 * slotTaken }
    var contentBlur: Double { landed ? 3 * Self.clamp(1 - hand) : 0 }

    /// The skip icon's opacity and size in that slot.
    var iconOpacity: Double { landed ? Self.clamp(1 - hand * 1.4) : Self.clamp(progress * 2 - 0.15) }
    var iconScale: Double { landed ? 1 - 0.35 * Self.clamp(hand) : 0.6 + 0.4 * Self.clamp(progress * 2) }

    /// The names' sideways motion blur, in points.
    var motionBlur: Double { landed ? 0 : min(2.6, speed * 1.1) }

    static func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
}

/// A damped spring on one number, stepped once per display frame (`SpringValue`, solved exactly). Used for the skip swipe's release.
@MainActor
final class ValueSpring {
    private var state: SpringValue
    private let target: Double
    private let params: SpringParams
    private var timer: FrameClock?
    private var last = CACurrentMediaTime()
    private let update: (Double) -> Void
    private let done: () -> Void

    /// `response` is the period in seconds; `damping` the damping ratio (1 = no overshoot).
    init(from: Double, to: Double, velocity: Double, response: Double, damping: Double,
         update: @escaping (Double) -> Void, done: @escaping () -> Void) {
        state = SpringValue(from, velocity: velocity); target = to
        params = SpringParams(response: response, damping: damping)
        self.update = update; self.done = done
        timer = FrameClock { [weak self] clock, now in
            guard let self else { clock.stop(); return }
            self.tick(now)
        }
    }

    func stop() { timer?.stop(); timer = nil }

    private func tick(_ now: CFTimeInterval) {
        let dt = min(max(now - last, 0), 0.05)
        last = now
        state.advance(toward: target, params, dt: dt)
        if state.isSettled(at: target, distance: 0.002) {
            stop()
            update(target)
            done()
            return
        }
        update(state.value)
    }
}
