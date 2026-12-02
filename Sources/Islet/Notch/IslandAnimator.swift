import AppKit
import QuartzCore

/// Drives the island metrics with one spring per dimension, so each part of the motion can have its own
/// timing (DESIGN.md "Flow down, then bubble out"). A single SwiftUI animation can't do that for one shape.
/// The timer only runs while something is moving, so an idle island costs nothing.
///
/// 2.0 motion engine (notch mode): one continuous simulation instead of a recipe per transition. Every channel heads
/// straight for its target from wherever it is, at whatever speed it has, with no start delays and no second legs:
/// - each channel's spring depends on what it is doing (growing arrives with a little life, shrinking leaves cleanly);
/// - a body growing out of the notch leads and the width gathers pace with it (coupling, not a delay: nothing waits);
/// - closing into the notch, the area the body loses pushes into the stem for a moment (`bulge`), so it lands in a
///   pill a touch bigger than the notch and eases into it, as one motion;
/// - the drawn shape never gets smaller than the notch itself, so no edge of the real notch can show mid-close.
/// Content arrives as the shape makes room for it (`lookahead`, Design/Reveal.swift).
@MainActor @Observable
final class IslandAnimator {
    private(set) var metrics: IslandMetrics

    private typealias Spring = SpringParams
    private struct Channel {
        var value = 0.0, velocity = 0.0, target = 0.0
        var spring = Spring(response: 0.3, damping: 1)
        var delay = 0.0
    }

    private var channels = [Channel](repeating: Channel(), count: IslandMetrics.channelCount)
    /// Hover swell: a small bulge added on top of the shape on springs of its own, so the island answers the pointer
    /// at once whatever it is in the middle of (wings springing out, the chin dropping), without re-planning that motion.
    private var swell = [Channel](repeating: Channel(), count: IslandMetrics.channelCount)
    private static let swellSpring = Spring(response: 0.32, damping: 0.52)
    /// Set directly every frame by a gesture (the skip swipe deepening the peek): it follows the fingers exactly, with
    /// no spring of its own; the gesture's own spring takes it back when they lift.
    private var extra = IslandMetrics.zero
    @ObservationIgnored private var timer: FrameClock?
    /// Called when the motion has come to rest (the pointer is tested again then: the shape may have moved away from it).
    @ObservationIgnored var onSettled: (() -> Void)?
    @ObservationIgnored private var lastTick = CACurrentMediaTime()
    /// Closing into the notch runs in two legs: into a slightly swollen pill, then down to this.
    @ObservationIgnored private var then: IslandMetrics?
    /// For a wings close (no body to wait for): start the second leg once the width is this close to the pill's.
    @ObservationIgnored private var thenAtWidth: Double?
    /// Bezel mode legs: when to start the second leg, and its spring.
    @ObservationIgnored private var thenWhen: ((IslandMetrics) -> Bool)?
    @ObservationIgnored private var thenSpring: Spring?
    /// Bezel mode (no notch): the island is a card that drips out of the top edge and floats (`goFloating`).
    @ObservationIgnored var floating = false
    /// The notch's own size in notch mode (nil in the other modes): the shape is never drawn smaller than this.
    @ObservationIgnored var notch: (width: Double, height: Double)?
    /// Channels moving on the engine's flowing springs (chosen each frame); false where a plan pinned a spring.
    @ObservationIgnored private var flow = [Bool](repeating: false, count: IslandMetrics.channelCount)
    /// A small reshape (the hover peek, a panel changing height) bubbles on one spring instead.
    @ObservationIgnored private var bubble: Spring?
    /// Heading into the notch (closed or the peek): the body's lost area swells the stem for a moment.
    @ObservationIgnored private var closing = false
    /// The swell from that lost area: width and height, on springs of their own.
    @ObservationIgnored private var bulgeW = Channel()
    @ObservationIgnored private var bulgeH = Channel()
    /// Where the shape will be ~60 ms from now, never larger than it is now: content checks it for room, so it arrives
    /// once there is room and is never cut by an edge that is about to pass it (Design/Reveal.swift).
    private(set) var lookahead: IslandMetrics
    /// The screen the island is on (its frame), so frames are paced by that display's refresh, not the built-in one's.
    @ObservationIgnored var screenFrame: CGRect?

    init(initial: IslandMetrics = IslandMetrics(sw: 190, sh: 34, bw: 190, bh: 0, tr: 0, br: 10, ic: 0, y: 0)) {
        metrics = initial
        lookahead = initial
        for i in 0..<IslandMetrics.channelCount { channels[i].value = initial[i]; channels[i].target = initial[i] }
    }

    /// Jump without animating (display changes).
    func snap(to target: IslandMetrics) {
        for i in 0..<IslandMetrics.channelCount {
            channels[i] = Channel(value: target[i], velocity: 0, target: target[i])
        }
        bulgeW = Channel(); bulgeH = Channel()
        publish()
    }

    /// The finger-driven layer: applied at once, on top of the springs and the swell.
    func setExtra(_ e: IslandMetrics) {
        guard e != extra else { return }
        extra = e
        publish()
    }

    /// A tracked swipe committed: the finger-driven layer becomes part of the springs, so whatever the swipe does next
    /// (opening, closing, hiding) moves on from where the fingers left the shape, without a jump. `velocity` (per
    /// channel, points per second) carries the fingers' speed into it.
    func releaseExtra(velocity: IslandMetrics = .zero) {
        guard extra != .zero else { return }
        for i in 0..<IslandMetrics.channelCount {
            channels[i].value += extra[i]
            channels[i].velocity += velocity[i]
        }
        extra = .zero
        publish()
        startTimer()
    }

    /// The shape without the hover swell: what the motion plans and the close legs look at.
    private var base: IslandMetrics {
        var m = metrics
        for i in 0..<IslandMetrics.channelCount { m[i] = channels[i].value }
        return m
    }

    /// What's drawn: the springs, the hover swell, the fingers' layer and the closing swell, never smaller than the notch.
    private func compose(_ b: IslandMetrics) -> IslandMetrics {
        var m = b + swellNow + extra
        if bulgeW.value != 0 || bulgeH.value != 0 {
            m.sw += bulgeW.value
            m.sh += bulgeH.value
            m.br += bulgeH.value * 0.8
            if m.bw < m.sw { m.bw = m.sw }
        }
        if let n = notch, !floating {
            // The real notch is black hardware: a shape narrower or shorter than it (a spring dipping past its target,
            // a gesture pulling in) would show the notch's own edge as a thin line beside or under the island.
            m.sw = max(m.sw, n.width)
            m.sh = max(m.sh, n.height)
            if m.bw < m.sw && m.bh < 0.5 { m.bw = m.sw }
        }
        return m
    }

    private func publish() {
        let b = base
        metrics = compose(b)
        var ahead = b
        for i in 0..<IslandMetrics.channelCount {
            let p = channels[i].value + channels[i].velocity * 0.06
            if p < channels[i].value { ahead[i] = p }
        }
        lookahead = compose(ahead)
    }

    /// The hover swell as it is right now, mid-spring: the content scales with it (`IslandView`).
    var hoverSwell: IslandMetrics { swellNow }

    private var swellNow: IslandMetrics {
        var m = IslandMetrics.zero
        for i in 0..<IslandMetrics.channelCount { m[i] = swell[i].value }
        return m
    }

    /// Sets the hover swell (zero to let it go). It keeps its momentum when it changes mid-bounce.
    func setSwell(_ s: IslandMetrics) {
        var changed = false
        for i in 0..<IslandMetrics.channelCount where swell[i].target != s[i] {
            swell[i].target = s[i]
            swell[i].spring = Self.swellSpring
            changed = true
        }
        if changed { startTimer() }
    }

    /// Where the channels are heading.
    private var target: IslandMetrics {
        var t = metrics
        for i in 0..<IslandMetrics.channelCount { t[i] = channels[i].target }
        return t
    }

    /// `smoothHeight`: a change of the body's height alone eases there without a bounce (search's results).
    func go(to target: IslandMetrics, smoothHeight: Bool = false) {
        // Same destination (the pointer crossing the edge mid-morph, a refresh that changed nothing): leave the
        // running motion alone. Re-planning it would restart the delays and swap springs halfway through.
        if target == (then ?? self.target) { return }
        // Only the body's height changed (search's results while typing). Mid-motion (search typed into while it opens)
        // just the height's target moves and everything else carries on: the opening never stops or restarts
        // (DESIGN.md "Typing while it opens").
        if then == nil, !floating, Self.onlyHeightDiffers(self.target, target) {
            let inFlight = channels.contains { $0.delay > 0 || abs($0.velocity) > 1 || abs($0.value - $0.target) > 0.5 }
            if inFlight || smoothHeight {
                channels[3].target = target.bh
                if !inFlight { flow[3] = false; channels[3].spring = Spring(response: 0.22, damping: 1); channels[3].delay = 0 }
                startTimer()
                return
            }
        }
        then = nil; thenAtWidth = nil; thenWhen = nil; thenSpring = nil
        if floating { goFloating(target); return }
        let current = base
        let widthChange = target.sw - current.sw
        bubble = nil
        if current.bh > 40 && target.bh > 40 && abs(widthChange) < 2 && abs(target.bw - current.bw) < 2 {
            // The expanded panel changing height (Wi-Fi and Bluetooth lists): it bubbles to the new size, a soft
            // overshoot and settle, the same spring family as the hover bubble.
            bubble = Spring(response: 0.46, damping: 0.55)
        } else if abs(widthChange) <= 40 && abs(target.bh - current.bh) < 0.5 && abs(target.bw - current.bw) <= 40
                    && (widthChange > 2 || target.sh - current.sh > 2) {
            // Hover peek: a small, springy "bubble" up to the slightly larger shape.
            bubble = Spring(response: 0.4, damping: 0.5)
        }
        closing = notch.map { target.bh < 0.5 && target.sw <= $0.width + 20 } ?? false
        for i in 0..<IslandMetrics.channelCount {
            channels[i].target = target[i]
            channels[i].delay = 0
            flow[i] = bubble == nil
            if let b = bubble { channels[i].spring = b }
        }
        startTimer()
    }

    // MARK: The engine's springs (notch mode)

    /// Width growing (wings springing out, a panel widening): arrives with a little life.
    private static let widthGrow = Spring(response: 0.46, damping: 0.72)
    /// Width pulling in: quick and clean.
    private static let widthShrink = Spring(response: 0.34, damping: 0.94)
    /// Height growing (the body dropping out of the notch).
    private static let heightGrow = Spring(response: 0.40, damping: 0.84)
    /// Height shrinking (the body rolling up): no bounce, so it can't dip under the notch.
    private static let heightShrink = Spring(response: 0.30, damping: 1)
    /// Corners and inner curves ride along, just behind.
    private static let radius = Spring(response: 0.36, damping: 0.9)
    /// The closing swell rising and easing back.
    private static let bulgeSpring = Spring(response: 0.26, damping: 0.78)

    /// Picks each flowing channel's spring for this frame from what it is doing.
    private func chooseSprings() {
        let bodyTarget = channels[3].target
        let progress = bodyTarget > 1 ? min(1, max(0, channels[3].value / bodyTarget)) : 1
        let eased = progress * progress * (3 - 2 * progress)
        for i in 0..<IslandMetrics.channelCount where flow[i] {
            let c = channels[i]
            let growing = c.target > c.value + 0.01
            switch i {
            case 0, 2:
                var s = growing ? Self.widthGrow : Self.widthShrink
                // Coupling instead of a delay: a body growing out of the notch leads and the width gathers pace with
                // it. It never stops or waits, it just starts softer.
                if growing && bodyTarget > 1 { s.response /= (0.45 + 0.55 * eased).squareRoot() }
                channels[i].spring = s
            case 1, 3: channels[i].spring = growing ? Self.heightGrow : Self.heightShrink
            case 4, 5, 6: channels[i].spring = Self.radius
            default: channels[i].spring = Self.heightShrink
            }
        }
    }

    /// Closing into the notch: the rate the shape is losing area swells the stem (capped), and it eases back as the
    /// motion slows. Volume goes somewhere, so the close lands in a pill and settles, with no second leg to hand over to.
    private func stepBulge(_ dt: Double) -> Bool {
        let m = base
        let dA = channels[0].velocity * m.sh + m.sw * channels[1].velocity
            + channels[2].velocity * max(m.bh, 0) + max(m.bw, 0) * channels[3].velocity
        let loss = closing ? max(0, -dA) : 0
        // Only near the notch: a panel still wide or deep doesn't grow while it closes; the stem swells as the body
        // reaches it.
        let nw = notch?.width ?? m.sw
        let near = max(0, min(1, 1 - max(m.bh, 0) / 40, 1 - (max(m.sw, m.bw) - nw) / 80))
        bulgeW.target = min(16, loss * 6e-4) * near
        bulgeH.target = min(5, loss * 2e-4) * near
        bulgeW.spring = Self.bulgeSpring; bulgeH.spring = Self.bulgeSpring
        let a = Self.step(&bulgeW, dt), b = Self.step(&bulgeH, dt)
        return a || b || loss > 0
    }

    /// Bezel mode. The card is at `y` (below 0: tucked above the top edge, unseen; 0: the orb hanging from the edge;
    /// above 0: floating under the menu bar). The neck to the edge is drawn by `BezelBackdrop`; this only moves the
    /// card. Timings are 0.6x the first mockup's, as decided on the "Islet without a notch" canvas.
    private func goFloating(_ target: IslandMetrics) {
        let cur = base
        func all(_ s: Spring) -> [(Spring, Double)] { Array(repeating: (s, 0), count: IslandMetrics.channelCount) }
        let floats = { (m: IslandMetrics) in m.y > 1 }
        let attached = abs(cur.y) < 0.5 && cur.height > 1
        // Channel order: sw sh bw bh tr br ic y
        if floats(cur) && !floats(target) {
            // Leaving: content gone, it pulls in to a small drop where it floats, then rises into the edge (or reaches
            // up to it, when the pointer is still in the strip and it becomes the orb).
            var gather = cur
            gather.sw = 48; gather.bw = 48; gather.sh = 30; gather.bh = 0; gather.br = 15; gather.tr = 0; gather.ic = 0
            then = target
            thenWhen = { abs($0.sw - 48) < 3 && $0.height < 34 }
            thenSpring = Spring(response: 0.25, damping: 1)
            apply(gather, all(Spring(response: 0.18, damping: 1)))
        } else if attached && floats(target) {
            // The swipe: the drop lets go of the edge and springs down a touch, then bubbles out.
            var drop = target
            drop.sw = 32; drop.bw = 32; drop.sh = 32; drop.bh = 0; drop.br = 16
            then = target
            thenWhen = { abs($0.y - target.y) < 4 }
            thenSpring = Spring(response: 0.33, damping: 0.62)
            apply(drop, all(Spring(response: 0.18, damping: 0.6)))
        } else if floats(target) && !floats(cur) {
            // Arriving: a drop falls out of the edge, snaps free, then springs out sideways.
            let down = Spring(response: 0.2, damping: 0.85), out = Spring(response: 0.33, damping: 0.62)
            apply(target, [(out, 0.1), (down, 0), (out, 0.1), (down, 0), (down, 0), (out, 0.1), (down, 0), (down, 0)])
        } else if floats(target) {
            // One floating shape to another (a notice changing, the panel growing): a soft bubble.
            apply(target, all(Spring(response: 0.33, damping: 0.62)))
        } else {
            // The orb reaching down from the edge, or pulling back into it: one smooth motion, no bounce.
            apply(target, all(Spring(response: 0.27, damping: 1)))
        }
    }

    private static func onlyHeightDiffers(_ a: IslandMetrics, _ b: IslandMetrics) -> Bool {
        guard abs(a.bh - b.bh) > 0.5 else { return false }
        for i in 0..<IslandMetrics.channelCount where i != 3 && abs(a[i] - b[i]) > 0.5 { return false }
        return true
    }

    private func apply(_ goal: IslandMetrics, _ specs: [(Spring, Double)]) {
        for i in 0..<IslandMetrics.channelCount {
            // Notch-mode plans name the first seven channels; `y` stays 0 there, so its spring doesn't matter.
            let spec = i < specs.count ? specs[i] : specs[specs.count - 1]
            flow[i] = false
            channels[i].target = goal[i]
            channels[i].spring = spec.0
            // Delays stage a motion from rest. A channel that is already moving (hover bubble interrupted by the
            // chin, or the chin by the hover) turns toward the new target straight away with its momentum,
            // instead of freezing mid-air for the delay and then jumping on.
            let moving = abs(channels[i].velocity) > 1
            channels[i].delay = moving ? 0 : spec.1
        }
        startTimer()
    }

    private func startTimer() {
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let screen = screenFrame.flatMap { f in NSScreen.screens.first { $0.frame == f } }
        timer = FrameClock(screen: screen) { [weak self] clock, now in
            guard let self else { clock.stop(); return }
            self.tick(now)
        }
    }

    /// `now` is when this frame will be on screen.
    private func tick(_ now: CFTimeInterval) {
        // A frame the display skipped is still stepped exactly (the springs are solved, not sliced); a long stall
        // (the Mac waking) is capped so nothing jumps.
        let dt = min(max(now - lastTick, 0), 0.05)
        lastTick = now
        var moving = false
        chooseSprings()
        for i in 0..<channels.count {
            if Self.step(&channels[i], dt) { moving = true }
            if Self.step(&swell[i], dt) { moving = true }
        }
        if !floating, stepBulge(dt) { moving = true }
        let next = base
        publish()
        // Second leg of a close: once the body has been absorbed into the swollen pill, it eases down to the notch.
        let legDone = thenWhen?(next) ?? thenAtWidth.map { next.sw - $0 < 3 } ?? (next.bh < 2 && next.bw - next.sw < 1)
        if let final = then, legDone {
            let settle = thenSpring ?? Spring(response: 0.38, damping: 0.9)
            then = nil; thenAtWidth = nil; thenWhen = nil; thenSpring = nil
            apply(final, Array(repeating: (settle, 0), count: IslandMetrics.channelCount))
            moving = true
        }
        if !moving {
            timer?.stats.report("island")
            timer?.stop(); timer = nil; onSettled?()
        }
    }

    /// Advances one channel by `dt`; true while it is still moving (or waiting out its delay).
    private static func step(_ c: inout Channel, _ dt: Double) -> Bool {
        var remaining = dt
        if c.delay > 0 {
            let used = min(c.delay, remaining)
            c.delay -= used
            remaining -= used
        }
        if c.delay > 0 { return true }
        if c.value == c.target && c.velocity == 0 { return false }

        // Solved exactly for the time that passed: the same path at any refresh rate.
        var sv = SpringValue(c.value, velocity: c.velocity)
        sv.advance(toward: c.target, c.spring, dt: remaining)
        c.value = sv.value; c.velocity = sv.velocity
        if abs(c.value - c.target) < 0.01 && abs(c.velocity) < 0.05 {
            c.value = c.target; c.velocity = 0
            return false
        }
        return true
    }
}
