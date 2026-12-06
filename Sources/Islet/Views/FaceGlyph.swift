import SwiftUI

/// A line-drawn face in four corner brackets, Face ID style (owner's choice, 2026-11-24, replacing the dot grid). The
/// face tilts with the head, blinks, breathes while it's looking. On success (2.0, owner 2026-12-06, after Apple's Face
/// ID) the brackets round off into one ring with a little turn while the face fades, and `SuccessGlyph` takes over:
/// the ring spins like a bubble and a check draws inside it.
/// Drawn on a 100 x 100 grid centred on the origin, scaled to `size`.
struct FaceGlyph: View {
    var color: Color
    var size: CGFloat = 96
    /// Head direction, mirror-style: x right, y up, about -1...1. The features slide that way.
    var tilt: CGSize = .zero
    /// How far the features slide at a tilt of 1, in grid units.
    var reach: CGFloat = 8
    /// Blink now and then (the scan asks for a blink).
    var blinking = false
    /// Fade gently in and out (looking for a face, recognizing it).
    var breathing = false
    /// When the match happened; nil until then.
    var checkedAt: Date?
    private var checked: Bool { checkedAt != nil }

    /// Seconds after the match: the brackets round off over `round`, and the success glyph (whose ring is exactly
    /// where they end up) takes over at `handover`.
    nonisolated static let round = (at: 0.04, length: 0.30)
    nonisolated static let handover = 0.34
    /// The success glyph's clock starts a little before the handover so the ring is already turning when it appears.
    nonisolated static let successStart = 0.26
    /// From the match until the circled check is finished and can fly to the wing.
    nonisolated static let successDone = successStart + SuccessGlyph.Timing.face.tick.at + SuccessGlyph.Timing.face.tick.length + 0.16

    var body: some View {
        TimelineView(.animation(paused: !breathing && !blinking && !checked)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let since = checkedAt.map { context.date.timeIntervalSince($0) } ?? -1
            let round = since < 0 ? 0 : Self.ease((since - Self.round.at) / Self.round.length)
            let fade = since < 0 ? 1 : 1 - Self.ease(since / 0.18)
            let handedOver = since >= Self.handover
            // A blink every 1.6 s, the eyes shut for 0.22 s of it.
            let shut = blinking && !checked && t.truncatingRemainder(dividingBy: 1.6) < 0.22
            let glow = breathing && !checked ? 0.725 + 0.275 * cos(t * 2 * .pi / 1.6) : 1
            ZStack {
                // A match locks on: the brackets draw in a little on Bouncy (2.0), then round off into the ring.
                RoundingBrackets(round: round).stroke(color, style: Self.line)
                    .scaleEffect(checked ? 0.93 : 1)
                    .animation(IsletSpring.bouncy.animation, value: checked)
                    .opacity(handedOver ? 0 : 1)
                ZStack {
                    GlyphShape(kind: .openEyes).stroke(color, style: Self.line).opacity(shut ? 0 : 1)
                    GlyphShape(kind: .shutEyes).stroke(color, style: Self.line).opacity(shut ? 1 : 0)
                    GlyphShape(kind: .noseAndMouth).stroke(color, style: Self.line)
                }
                .offset(x: max(-1.2, min(1.2, tilt.width)) * reach * size / 100,
                        y: -max(-1.2, min(1.2, tilt.height)) * reach * size / 100)
                // The face fades and shrinks a little while the brackets round off.
                .opacity(fade)
                .scaleEffect(0.7 + 0.3 * fade)
                if let checkedAt, handedOver {
                    SuccessGlyph(start: checkedAt.addingTimeInterval(Self.successStart), timing: .face, size: size)
                }
            }
            .opacity(glow)
        }
        .frame(width: size, height: size)
        .animation(.smooth(duration: 0.18), value: tilt)
        .animation(IsletSpring.smooth.animation, value: color)
    }

    private static let line = StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)
    private static func ease(_ x: Double) -> Double { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }
}

/// The four corner brackets, rounding off into a ring of radius 30 as `round` goes 0 -> 1. Each point moves in polar
/// terms around the centre with an extra turn that peaks halfway, so the corners swirl into the circle.
private struct RoundingBrackets: Shape {
    var round: Double

    func path(in rect: CGRect) -> Path {
        let b: Double = 36, k: Double = 12, n = 14, deg = Double.pi / 180
        // Top-left bracket from its lower end, round the corner, to its right end; the others are it turned 90° at a time.
        let tl: [CGPoint] = [CGPoint(x: -b, y: -(b - k)), CGPoint(x: -b, y: -b), CGPoint(x: -(b - k), y: -b)]
        let leg = k
        var p = Path()
        for q in 0..<4 {
            let turn = Double(q) * 90 * deg
            for i in 0..<n {
                // Even spacing along the two legs.
                let d = 2 * leg * Double(i) / Double(n - 1)
                let a = d <= leg ? CGPoint(x: tl[0].x, y: tl[0].y - d) : CGPoint(x: tl[1].x + (d - leg), y: tl[1].y)
                let src = CGPoint(x: a.x * cos(turn) - a.y * sin(turn), y: a.x * sin(turn) + a.y * cos(turn))
                let targetAngle = (180 + 90 * Double(q) + 90 * Double(i) / Double(n - 1)) * deg
                let srcAngle = atan2(src.y, src.x), srcR = hypot(src.x, src.y)
                var delta = targetAngle - srcAngle
                while delta > .pi { delta -= 2 * .pi }
                while delta < -.pi { delta += 2 * .pi }
                let angle = srcAngle + delta * round + 28 * deg * sin(.pi * round)
                let r = srcR + (30 - srcR) * round
                let pt = CGPoint(x: r * cos(angle), y: r * sin(angle))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
        return p.applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: rect.width / 100, y: rect.height / 100))
    }
}

private struct GlyphShape: Shape {
    enum Kind { case openEyes, shutEyes, noseAndMouth }
    let kind: Kind

    func path(in rect: CGRect) -> Path {
        var p = Path()
        switch kind {
        case .openEyes:
            for x in [-11.5, 11.5] { p.move(to: CGPoint(x: x, y: -12)); p.addLine(to: CGPoint(x: x, y: -6)) }
        case .shutEyes:
            for x in [-11.5, 11.5] { p.move(to: CGPoint(x: x - 4, y: -8)); p.addLine(to: CGPoint(x: x + 4, y: -8)) }
        case .noseAndMouth:
            p.move(to: CGPoint(x: 1, y: -10)); p.addLine(to: CGPoint(x: 1, y: 2)); p.addLine(to: CGPoint(x: -3, y: 2))
            p.move(to: CGPoint(x: -11, y: 11)); p.addQuadCurve(to: CGPoint(x: 11, y: 11), control: CGPoint(x: 0, y: 19))
        }
        return p.applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: rect.width / 100, y: rect.height / 100))
    }
}
