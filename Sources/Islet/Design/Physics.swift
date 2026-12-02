import AppKit
import OSLog
import QuartzCore

/// The motion engine's physics (2.0, "Make all animations more fluid"). Everything that moves on its own clock (the
/// island's shape, the skip swipe's release, gesture hand-offs) steps these springs, so they all share one feel and
/// one set of numbers with `IsletSpring`.
///
/// The springs are solved exactly (the closed-form answer of a damped spring), not stepped in small slices, so a
/// motion lands on the same path at 60 Hz, at 120 Hz, or across a dropped frame.
struct SpringParams: Equatable, Sendable {
    /// SwiftUI's terms: the period in seconds, and the damping fraction (1 = no overshoot).
    var response: Double
    var damping: Double

    init(response: Double, damping: Double) {
        self.response = max(response, 0.001)
        self.damping = max(damping, 0)
    }

    init(_ s: IsletSpring) { self.init(response: s.response, damping: s.damping) }
}

/// One number on a spring: where it is and how fast it's going.
struct SpringValue: Equatable, Sendable {
    var value: Double
    var velocity: Double

    init(_ value: Double, velocity: Double = 0) { self.value = value; self.velocity = velocity }

    /// Moves `dt` seconds toward `target` along the spring's exact path, keeping whatever speed it already has (so a
    /// target changed mid-flight turns the motion around instead of restarting it).
    mutating func advance(toward target: Double, _ p: SpringParams, dt: Double) {
        guard dt > 0 else { return }
        let omega = 2 * Double.pi / p.response
        let zeta = p.damping
        let x0 = value - target
        let v0 = velocity
        let x: Double, v: Double
        if zeta < 0.999 {
            // Underdamped: a decaying wave.
            let wd = omega * (1 - zeta * zeta).squareRoot()
            let decay = exp(-zeta * omega * dt)
            let b = (v0 + zeta * omega * x0) / wd
            let c = cos(wd * dt), s = sin(wd * dt)
            x = decay * (x0 * c + b * s)
            // d/dt of e^(-ζωt)(x0 cos + b sin)
            v = decay * ((b * wd - zeta * omega * x0) * c - (x0 * wd + zeta * omega * b) * s)
        } else if zeta <= 1.001 {
            // Critically damped: the quickest approach without overshoot.
            let decay = exp(-omega * dt)
            let b = v0 + omega * x0
            x = (x0 + b * dt) * decay
            v = (b - omega * (x0 + b * dt)) * decay
        } else {
            // Overdamped: two decaying parts, no wave.
            let root = (zeta * zeta - 1).squareRoot()
            let r1 = -omega * (zeta - root), r2 = -omega * (zeta + root)
            let c2 = (v0 - r1 * x0) / (r2 - r1)
            let c1 = x0 - c2
            let e1 = exp(r1 * dt), e2 = exp(r2 * dt)
            x = c1 * e1 + c2 * e2
            v = c1 * r1 * e1 + c2 * r2 * e2
        }
        value = target + x
        velocity = v
    }

    /// Close enough to `target`, and slow enough, to call it settled (`distance` in the value's own units).
    func isSettled(at target: Double, distance: Double = 0.01, speed: Double = 0.05) -> Bool {
        abs(value - target) < distance && abs(velocity) < speed
    }
}

/// The give past a limit, like a scroll view pulled past its end: the further past, the less it moves. `x` is how far
/// past (any sign), `dimension` how much it can ever give.
enum RubberBand {
    static func offset(_ x: Double, dimension: Double, constant c: Double = 0.55) -> Double {
        guard dimension > 0 else { return 0 }
        let a = abs(x)
        let r = (1 - 1 / (a * c / dimension + 1)) * dimension
        return x < 0 ? -r : r
    }
}

/// Calls `tick` once per frame of the screen the island is on, in step with its refresh (60 or 120 Hz), instead of on a
/// free-running timer that drifts against the display. `tick` gets the time the frame will be on screen
/// (`targetTimestamp`), so a motion is drawn where it will be when it's seen, not where it was when the callback
/// happened to run; that's what keeps steps even at 120 Hz. Falls back to a 120 Hz timer when there is no screen to ask.
@MainActor
final class FrameClock: NSObject {
    private var link: CADisplayLink?
    private var timer: Timer?
    private let tick: (FrameClock, CFTimeInterval) -> Void
    /// Frame pacing, for the log when the motion stops (`MotionStats`).
    private(set) var stats = MotionStats()

    init(screen: NSScreen? = nil, _ tick: @escaping (FrameClock, CFTimeInterval) -> Void) {
        self.tick = tick
        super.init()
        let screen = screen ?? NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
        if let screen {
            let l = screen.displayLink(target: self, selector: #selector(fire(_:)))
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.fireTimer() }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    convenience init(_ tick: @escaping (FrameClock) -> Void) {
        self.init { clock, _ in tick(clock) }
    }

    @objc private func fire(_ link: CADisplayLink) {
        stats.frame(at: link.timestamp, interval: link.targetTimestamp - link.timestamp)
        tick(self, link.targetTimestamp)
    }

    private func fireTimer() {
        let now = CACurrentMediaTime()
        stats.frame(at: now, interval: 1.0 / 120.0)
        tick(self, now)
    }

    func stop() { link?.invalidate(); link = nil; timer?.invalidate(); timer = nil }
}

/// How evenly a motion's frames arrived: a frame is late when it came more than half an interval after the one before
/// should have. Logged under "motion" when a motion settles, so a test build shows where animation drops frames
/// (`log stream --predicate 'subsystem == "com.marcogad.islet" && category == "motion"'`).
struct MotionStats {
    private(set) var frames = 0
    private(set) var late = 0
    private(set) var worst: CFTimeInterval = 0
    private var last: CFTimeInterval?
    private(set) var interval: CFTimeInterval = 1.0 / 60.0

    mutating func frame(at t: CFTimeInterval, interval i: CFTimeInterval) {
        if i > 0.001 { interval = i }
        if let last {
            let gap = t - last
            worst = max(worst, gap)
            if gap > interval * 1.5 { late += 1 }
        }
        last = t
        frames += 1
    }

    private static let log = Logger(subsystem: "com.marcogad.islet", category: "motion")

    func report(_ what: String) {
        guard frames > 2 else { return }
        let hz = Int((1 / interval).rounded())
        let worstMs = Int((worst * 1000).rounded())
        if late > 0 {
            Self.log.notice("\(what, privacy: .public): \(frames) frames at \(hz) Hz, \(late) late, worst \(worstMs) ms")
        } else {
            Self.log.debug("\(what, privacy: .public): \(frames) frames at \(hz) Hz, none late")
        }
    }
}
