import AppKit
import QuartzCore

/// Calls `tick` once per frame of the screen the island is on, in step with its refresh (60 or 120 Hz), instead of on a
/// free-running timer that drifts against the display. Falls back to a 120 Hz timer when there is no screen to ask.
/// `tick` gets the clock back, so a gone owner can stop it.
@MainActor
final class FrameClock: NSObject {
    private var link: CADisplayLink?
    private var timer: Timer?
    private let tick: (FrameClock) -> Void

    init(_ tick: @escaping (FrameClock) -> Void) {
        self.tick = tick
        super.init()
        let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let l = screen.displayLink(target: self, selector: #selector(fire))
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.fire() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    @objc private func fire() { tick(self) }

    func stop() { link?.invalidate(); link = nil; timer?.invalidate(); timer = nil }
}

/// Drives the island metrics with one spring per dimension, so each part of the motion can have its own
/// timing (DESIGN.md "Flow down, then bubble out"). A single SwiftUI animation can't do that for one shape.
/// The timer only runs while something is moving, so an idle island costs nothing.
@MainActor @Observable
final class IslandAnimator {
    private(set) var metrics: IslandMetrics

    private struct Spring {
        var response: Double; var damping: Double
        init(response: Double, damping: Double) { self.response = response; self.damping = damping }
        init(_ s: IsletSpring) { response = s.response; damping = s.damping }
    }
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

    init(initial: IslandMetrics = IslandMetrics(sw: 190, sh: 34, bw: 190, bh: 0, tr: 0, br: 10, ic: 0, y: 0)) {
        metrics = initial
        for i in 0..<IslandMetrics.channelCount { channels[i].value = initial[i]; channels[i].target = initial[i] }
    }

    /// Jump without animating (display changes).
    func snap(to target: IslandMetrics) {
        for i in 0..<IslandMetrics.channelCount {
            channels[i] = Channel(value: target[i], velocity: 0, target: target[i])
        }
        metrics = target + swellNow + extra
    }

    /// The finger-driven layer: applied at once, on top of the springs and the swell.
    func setExtra(_ e: IslandMetrics) {
        guard e != extra else { return }
        extra = e
        metrics = base + swellNow + extra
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
        metrics = base + swellNow
        startTimer()
    }

    /// The shape without the hover swell: what the motion plans and the close legs look at.
    private var base: IslandMetrics {
        var m = metrics
        for i in 0..<IslandMetrics.channelCount { m[i] = channels[i].value }
        return m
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
                if !inFlight { channels[3].spring = Spring(response: 0.22, damping: 1); channels[3].delay = 0 }
                startTimer()
                return
            }
        }
        then = nil; thenAtWidth = nil; thenWhen = nil; thenSpring = nil
        if floating { goFloating(target); return }
        var goal = target
        let current = base
        let growsBody = target.bh > current.bh + 0.5
        let shrinksBody = target.bh < current.bh - 0.5

        // Channel order: sw sh bw bh tr br ic
        let specs: [(Spring, Double)]
        let widthChange = target.sw - current.sw
        if current.bh > 40 && target.bh > 40 && abs(widthChange) < 2 && abs(target.bw - current.bw) < 2 {
            // The expanded panel changing height (Wi-Fi and Bluetooth lists): it bubbles to the new size, a soft
            // overshoot and settle, the same spring family as the hover bubble.
            let bubble = Spring(response: 0.46, damping: 0.55)
            specs = [(bubble, 0), (bubble, 0), (bubble, 0), (bubble, 0), (bubble, 0), (bubble, 0), (bubble, 0)]
        } else if growsBody && widthChange > 40 && target.bh > 100 && abs(target.sw - target.bw) < 1 {
            // The panel opening flush with the top (DESIGN.md "Flush panel"): like the wings, out sideways with the
            // soft overshoot while it flows down, all at once.
            let out = Spring(response: 0.5, damping: 0.62)
            let down = Spring(response: 0.34, damping: 1)
            let corner = Spring(response: 0.35, damping: 1)
            specs = [(out, 0), (down, 0), (out, 0), (down, 0), (corner, 0), (corner, 0.06), (corner, 0)]
        } else if (growsBody || shrinksBody) && abs(widthChange) > 40 {
            // Wings <-> chin: one connected morph. The bar pinches in to the notch while the body drops out of
            // it (or the reverse), all on the same spring so nothing lags behind.
            let morph = Spring(response: 0.42, damping: 0.8)
            specs = [(morph, 0), (morph, 0), (morph, 0), (morph, 0), (morph, 0), (morph, 0), (morph, 0)]
        } else if growsBody && target.bh <= 70 {
            // The chin (and quick info's chin) opening: one continuous glide (owner, 2026-11-30). The body drops and
            // widens together on the Drop spring, the width trailing by 40 ms, and the corners round as it goes,
            // instead of dropping at the notch's width, stopping, then bubbling out.
            let glide = Spring(IsletSpring.drop)
            specs = [(glide, 0.04), (glide, 0), (glide, 0.04), (glide, 0), (glide, 0), (glide, 0), (glide, 0.04)]
        } else if growsBody {
            // Flow down first, bubble out sideways from 0.2 s, corners from 0.12 s, inner curves from 0.22 s.
            let down = Spring(response: 0.32, damping: 1)
            let out = Spring(response: 0.5, damping: 0.62)
            let corner = Spring(response: 0.35, damping: 1)
            specs = [(out, 0.2), (down, 0), (out, 0.2), (down, 0), (corner, 0.12), (corner, 0.12), (corner, 0.22)]
        } else if shrinksBody && target.bh < 0.5 && current.bw > target.sw + 20 {
            // Chin or panel closing into the notch (DESIGN.md "Closing"). Like the iPhone's island it lands in a
            // pill a little bigger than the notch first: the stem swells while the body pulls in just ahead of
            // rising into it, so the body's corners stay round the whole way (tuned so they never dip below
            // 14 pt). When the body is gone, `tick` eases the pill down to the real notch.
            goal.sw = target.sw + 18
            goal.sh = target.sh + 6
            goal.bw = goal.sw
            goal.bh = 0
            goal.tr = 0
            goal.br = target.br + 4
            goal.ic = 0
            then = target
            if current.bh <= 70 {
                // The chin closing: the same glide in reverse (owner, 2026-11-30). The body pulls in while it rises,
                // on one smooth motion into the pill, rather than pulling in first and then rolling up.
                let smooth = Spring(IsletSpring.smooth)
                let up = Spring(response: 0.32, damping: 1)
                specs = [(smooth, 0), (smooth, 0), (smooth, 0), (up, 0), (smooth, 0), (smooth, 0), (smooth, 0)]
            } else {
                let swell = Spring(response: 0.3, damping: 0.8)
                let inward = Spring(response: 0.18, damping: 1)
                let up = Spring(response: 0.26, damping: 1)
                specs = [(swell, 0), (swell, 0), (inward, 0), (up, 0.06), (inward, 0), (up, 0.06), (inward, 0)]
            }
        } else if shrinksBody {
            // Reverse, as two separate steps so they never fight: the width pulls in to the notch's (settled by
            // 0.22 s), then the body rolls straight up behind the stem.
            let inward = Spring(response: 0.18, damping: 1)
            let up = Spring(response: 0.3, damping: 1)
            // Corner radii ride with the height (same delay and spring), so the shape stays rounded all the
            // way up instead of snapping boxy first. The inner curves shrink with the width.
            specs = [(inward, 0), (up, 0.22), (inward, 0), (up, 0.22), (up, 0.22), (up, 0.22), (inward, 0)]
        } else if widthChange < -40 && current.bh < 0.5 && target.bh < 0.5 {
            // Wings closing (a charge, media or an event ending): the same tuck as the chin. The wings pull in with
            // their momentum to a pill a touch bigger than the notch, which then eases down into it, instead of
            // stopping dead at the notch's edge.
            goal.sw = target.sw + 12
            goal.bw = goal.sw
            goal.sh = target.sh + 3
            goal.br = target.br + 3
            then = target
            thenAtWidth = goal.sw
            let inward = Spring(response: 0.3, damping: 0.86)
            let swell = Spring(response: 0.26, damping: 0.8)
            specs = [(inward, 0), (swell, 0), (inward, 0), (swell, 0), (swell, 0), (swell, 0), (swell, 0)]
        } else if widthChange > 40 {
            // Wings spring out with the soft overshoot (~0.55 s).
            let width = Spring(IsletSpring.island)
            let other = Spring(response: 0.35, damping: 0.9)
            specs = [(width, 0), (other, 0), (width, 0), (other, 0), (other, 0), (other, 0), (other, 0)]
        } else if widthChange > 2 || target.sh - current.sh > 2 {
            // Hover peek: a small, springy "bubble" up to the slightly larger shape.
            let bubble = Spring(response: 0.4, damping: 0.5)
            specs = [(bubble, 0), (bubble, 0), (bubble, 0), (bubble, 0), (bubble, 0), (bubble, 0), (bubble, 0)]
        } else {
            let settle = Spring(response: 0.3, damping: 0.9)
            specs = [(settle, 0), (settle, 0), (settle, 0), (settle, 0), (settle, 0), (settle, 0), (settle, 0)]
        }

        apply(goal, specs)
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
        timer = FrameClock { [weak self] clock in
            guard let self else { clock.stop(); return }
            self.tick()
        }
    }

    private func tick() {
        let now = CACurrentMediaTime()
        let dt = min(now - lastTick, 0.05)
        lastTick = now
        var moving = false
        for i in 0..<channels.count {
            if Self.step(&channels[i], dt) { moving = true }
            if Self.step(&swell[i], dt) { moving = true }
        }
        let next = base
        metrics = next + swellNow + extra
        // Second leg of a close: once the body has been absorbed into the swollen pill, it eases down to the notch.
        let legDone = thenWhen?(next) ?? thenAtWidth.map { next.sw - $0 < 3 } ?? (next.bh < 2 && next.bw - next.sw < 1)
        if let final = then, legDone {
            let settle = thenSpring ?? Spring(response: 0.38, damping: 0.9)
            then = nil; thenAtWidth = nil; thenWhen = nil; thenSpring = nil
            apply(final, Array(repeating: (settle, 0), count: IslandMetrics.channelCount))
            moving = true
        }
        if !moving { timer?.stop(); timer = nil; onSettled?() }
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

        // Mass-spring-damper from response and damping fraction; fixed substeps for stability.
        let omega = 2 * Double.pi / c.spring.response
        let k = omega * omega
        let damp = 2 * c.spring.damping * omega
        let steps = max(1, Int((remaining / (1.0 / 480.0)).rounded(.up)))
        let h = remaining / Double(steps)
        for _ in 0..<steps {
            let a = -k * (c.value - c.target) - damp * c.velocity
            c.velocity += a * h
            c.value += c.velocity * h
        }
        if abs(c.value - c.target) < 0.01 && abs(c.velocity) < 0.05 {
            c.value = c.target; c.velocity = 0
            return false
        }
        return true
    }
}
