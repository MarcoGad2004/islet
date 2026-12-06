import SwiftUI

/// The 2.0 unlock finish (owner 2026-12-06, after Apple's Face ID and Touch ID): a ring that spins like a soap bubble,
/// then a check drawn inside it with one small damped bounce. The spin speeds up and eases off, and its speed drives
/// the rest: the ring swells, wobbles slightly out of round, squashes, brightens, and a soft sheen sweeps across it.
/// Drawn on the same 100 x 100 grid as `FaceGlyph` (ring radius 30, so the rounded-off brackets hand over exactly).
/// Approved mock-up: https://claude.ai/artifact/Nb6Yi6cSd44XvF3qGTMBZQ
struct SuccessGlyph: View {
    /// Seconds from `start` at which each beat begins and how long it runs.
    struct Timing {
        /// Drawing the ring in; nil when the ring is whole from the start (Face Unlock: the brackets became it).
        var ring: (at: Double, length: Double)?
        var spin: (at: Double, length: Double)
        var tick: (at: Double, length: Double)
        var end: Double { tick.at + tick.length + 0.5 }

        /// Face Unlock: `start` is when the ring is whole.
        static let face = Timing(ring: nil, spin: (0, 0.56), tick: (0.48, 0.22))
        /// Touch ID: `start` is when the print has filled green; the ring draws round it as it fades.
        static let touch = Timing(ring: (0.02, 0.36), spin: (0.24, 0.5), tick: (0.64, 0.22))
    }

    /// When the sequence starts. nil: the finished glyph, still (the wings' circled check).
    var start: Date?
    var timing: Timing = .face
    var size: CGFloat = 84
    /// In grid units (100 across): 3 matches the face glyph; about 8.5 reads well at wing size.
    var lineWidth: CGFloat = 3
    var color: Color = .isletGreen

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { ctx in
            let t = start.map { ctx.date.timeIntervalSince($0) } ?? 1_000
            Canvas { gc, sz in draw(&gc, sz, t: t) }
        }
        .frame(width: size, height: size)
        .allowsHitTesting(false)
    }

    private func draw(_ gc: inout GraphicsContext, _ sz: CGSize, t: Double) {
        let deg = Double.pi / 180
        func clamp(_ x: Double) -> Double { min(max(x, 0), 1) }
        func sm(_ x: Double) -> Double { let c = clamp(x); return c * c * (3 - 2 * c) }
        func smoother(_ x: Double) -> Double { let c = clamp(x); return c * c * c * (c * (c * 6 - 15) + 10) }

        let ring = timing.ring.map { sm((t - $0.at) / $0.length) } ?? 1
        let s = clamp((t - timing.spin.at) / timing.spin.length)
        let e = smoother(s), vel = 16 * s * s * (1 - s) * (1 - s) // vel peaks at 1 mid-spin
        let th = 40 + 340 * e
        let tick = sm((t - timing.tick.at) / timing.tick.length)
        let popAge = t - timing.tick.at
        let pop = popAge < 0 ? 0 : 0.075 * exp(-7 * popAge) * sin(15 * popAge)
        let sq = 0.025 * vel * cos(2 * th * deg), base = 1 + 0.05 * vel + pop

        gc.translateBy(x: sz.width / 2, y: sz.height / 2)
        gc.scaleBy(x: sz.width / 100 * (base + sq), y: sz.height / 100 * (base - sq))
        let line = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)

        if ring > 0.001 {
            let amp = 1.5 * vel, from = -90 + 360 * sm(ring)
            var p = Path()
            for k in 0...72 {
                let ph = from + 5 * Double(k)
                let r = 30 + amp * sin(2 * (ph - th) * deg) + 0.45 * amp * sin(3 * (ph - 1.4 * th) * deg)
                let pt = CGPoint(x: r * cos(ph * deg), y: r * sin(ph * deg))
                if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            let shown = p.trimmedPath(from: 0, to: ring)
            gc.stroke(shown, with: .color(color), style: line)
            if vel > 0.01 { gc.stroke(shown, with: .color(Color(hex: 0xD6FFE1).opacity(0.55 * vel)), style: line) }
        }

        if vel > 0.01 {
            gc.drawLayer { layer in
                layer.clip(to: Path(ellipseIn: CGRect(x: -34.5, y: -34.5, width: 69, height: 69)))
                layer.addFilter(.blur(radius: 2.4))
                layer.opacity = 0.9 * vel
                layer.rotate(by: .degrees(th))
                layer.translateBy(x: -36 + 72 * e, y: 0)
                layer.scaleBy(x: 0.6 + 0.9 * vel, y: 1)
                let band = CGRect(x: -8, y: -43, width: 16, height: 86)
                layer.fill(Path(ellipseIn: band), with: .linearGradient(
                    Gradient(stops: [.init(color: Color(hex: 0xB8FFCC).opacity(0), location: 0),
                                     .init(color: Color(hex: 0xEAFFF0).opacity(0.95), location: 0.5),
                                     .init(color: Color(hex: 0xB8FFCC).opacity(0), location: 1)]),
                    startPoint: CGPoint(x: band.minX, y: 0), endPoint: CGPoint(x: band.maxX, y: 0)))
            }
        }

        if tick > 0.001 {
            var c = Path()
            c.move(to: CGPoint(x: -14, y: 1)); c.addLine(to: CGPoint(x: -4, y: 11)); c.addLine(to: CGPoint(x: 15, y: -10))
            gc.stroke(c.trimmedPath(from: 0, to: tick), with: .color(color), style: line)
        }
    }
}

/// The finished glyph at wing size: a green circled check.
struct CircledCheck: View {
    var size: CGFloat = 20
    var body: some View { SuccessGlyph(start: nil, size: size, lineWidth: 8.5) }
}
