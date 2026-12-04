import SwiftUI

/// The air moving through a Mac with fans, as the approved mock-up draws it (owner, 2026-12-03): thin smoky wisps that
/// come in low through each side vent, cross the battery, pass through a fan and its fin stack and leave by the hinge
/// vent. It follows the fans' real speed: more air is released the faster they spin (the stream gets denser, not just
/// quicker), and it slows and stops with them.
///
/// The physics is simple but honest: each parcel of air carries its own temperature and only trades heat with what it
/// is touching, for as long as it touches it (a little from the battery, most from the fins), so slow air leaves the
/// fins hotter and fast air cooler but carries more heat away; the jet out of the vent spreads, slows and mixes into the
/// room. The stream narrows a little where it speeds up and widens where it slows (mass is conserved).
@MainActor
final class AirflowSim {
    private struct Lut {
        var length: CGFloat = 0
        var x: [CGFloat] = [], y: [CGFloat] = [], tx: [CGFloat] = [], ty: [CGFloat] = []

        func at(_ s: CGFloat) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
            let f = max(0, min(CGFloat(x.count) - 1.001, s / 2))
            let i = Int(f), u = f - CGFloat(i)
            return (x[i] + (x[i + 1] - x[i]) * u, y[i] + (y[i + 1] - y[i]) * u, tx[i], ty[i])
        }
    }

    private struct Lane {
        let route: AirRoute
        let lut: Lut
        /// Where the lane reaches the fan.
        let fanAt: CGFloat
    }

    private struct Parcel {
        var lane: Int
        var s: CGFloat
        var j: CGFloat
        var phase: Double
        var freq: Double
        var weight: CGFloat
        var temp: Double
        var inFins = false
        var fade: Double = 1
    }

    private struct Stroke: Hashable { var temp: Int; var alpha: Int; var width: Int }

    /// Room air (°C): what comes in through the vents.
    static let ambient = 22.0

    private var kind: BoardKind?
    private var lanes: [Lane] = []
    private var parcels: [Parcel] = []
    private var spawn: [Double] = []
    private var last: Double = 0
    private var warm = false
    /// The fans' speed, eased, so nothing jumps when the once-a-second reading changes.
    private(set) var rpm: [Double] = [0, 0]
    private var angle: [Double] = [0, 0]
    /// The fin stacks' temperature, eased (they have far more mass than the chip).
    private var sink: Double?
    private var exhaustTemp: [Double?] = [nil, nil]
    private var strokes: [Stroke: Path] = [:]

    /// No air left moving: with the fans stopped too, there's nothing to animate.
    var settled: Bool { parcels.isEmpty && rpm.allSatisfy { $0 < 1 } }

    /// The page opened: start from still, so the fans spin up and the air flows in from the vents as if they'd just
    /// started, rather than appearing mid-flow.
    func restart() {
        parcels = []
        rpm = [0, 0]
        last = 0
        warm = true
        strokes = [:]
        spawn = spawn.map { _ in .random(in: 0..<1) }
    }

    /// The drawn fans' turns per second. The real speed can't be shown: 11 blades at 7,800 rpm, drawn 30 times a
    /// second, alias and look still or backwards. So the drawing turns at a gentle rate that still rises with every
    /// step in speed, and stays under a third of a blade's spacing a frame; past that, motion blur says "fast".
    static func turnsPerSecond(_ rpm: Double) -> Double {
        guard rpm > 1 else { return 0 }
        return 0.42 * pow(rpm / 2300, 0.55)
    }

    /// The air leaving a fin stack, as measured off the parcels crossing it.
    func exhaust(_ fan: Int) -> Double? { fan < exhaustTemp.count ? exhaustTemp[fan] : nil }

    // MARK: Simulation

    func step(now: Double, geo: BoardGeometry, temps: [String: Double], fans: [Double], size: CGSize, animate: Bool,
              thermals: BoardThermals? = nil) {
        let dt = last == 0 ? 0 : min(0.05, max(0, now - last))
        last = now
        let layout = geo.layout
        if kind != layout.kind { build(layout) }
        for i in 0..<2 {
            let target = i < fans.count ? fans[i] : 0
            rpm[i] += (target - rpm[i]) * (1 - exp(-dt / 0.9))
            angle[i] = (angle[i] + dt * 360 * Self.turnsPerSecond(rpm[i])).truncatingRemainder(dividingBy: 360)
        }
        let chip = [temps["cpuP"], temps["gpu"]].compactMap { $0 }.max()
        let sinkTarget = chip.map { $0 - 6 } ?? Self.ambient
        sink = sink.map { $0 + (sinkTarget - $0) * (1 - exp(-dt / 1.2)) } ?? sinkTarget
        strokes = [:]
        guard animate, !lanes.isEmpty, let hs = sink else { return }

        let amb = Self.ambient
        let near = lanes.map { lane -> Double in
            let v = lane.route.near.compactMap { temps[$0] }
            return v.isEmpty ? amb : v.reduce(0, +) / Double(v.count)
        }
        let sizeK = Double(max(0.3, min(1, size.width / 560)))
        let fins = layout.fins, pipeW = layout.pipeWidth, fanIn = layout.fanInY

        // Release: more air per second the faster the fans spin (faster than they move it, so the stream thickens).
        for (i, lane) in lanes.enumerated() {
            let k = rpm[lane.route.fan] / 2300
            guard k > 0.03 else { continue }
            let rate = Self.density * pow(k, 1.6) * sizeK
            if !warm {
                let n = Int(rate * Double(lane.lut.length) / (95 * k))
                for _ in 0..<n {
                    var p = newParcel(i, s: CGFloat.random(in: 0..<lane.lut.length))
                    p.temp = lane.lut.at(p.s).1 < (fins.first?.minY ?? 100) ? amb + (hs - amb) * 0.6 : amb + (near[i] - amb) * 0.3
                    parcels.append(p)
                }
            }
            spawn[i] += dt * rate
            while spawn[i] >= 1 { spawn[i] -= 1; parcels.append(newParcel(i, s: CGFloat.random(in: 0..<4))) }
        }
        if rpm.contains(where: { $0 / 2300 > 0.03 }) { warm = true }

        let ex = { (tau: Double) in 1 - exp(-dt / tau) }
        var kept: [Parcel] = []
        kept.reserveCapacity(parcels.count)
        for var q in parcels {
            let lane = lanes[q.lane], fan = lane.route.fan, k = rpm[fan] / 2300
            let L = lane.lut.length, sf = lane.fanAt
            guard q.s < L else { continue }
            // With the fans stopped the air left inside settles and fades.
            if k <= 0.03 { q.fade -= dt; if q.fade <= 0 { continue } }
            let fin = fan < fins.count ? fins[fan] : .zero
            let hotTop = fin.minY, hotBottom = fin.maxY + pipeW
            let P = lane.lut.at(q.s), y = P.1
            var w: CGFloat, v: CGFloat, lw: CGFloat, mix: Double = 1, past: CGFloat = 0
            if q.s < sf {
                let u = q.s / sf, e = u * u * (3 - 2 * u)
                w = 52 - 30 * e; v = 0.5 + 0.9 * u * u; lw = 7 - 2.5 * e
                q.temp += (near[q.lane] - q.temp) * ex(3)
            } else if y > hotBottom {
                let r = max(0, min(1, (fanIn - y) / (fanIn - hotBottom))), e = r * r * (3 - 2 * r)
                w = 22 + 18 * e; v = 1.4 - 0.45 * e; lw = 4.5 + 1.5 * e
            } else if y > hotTop {
                w = 40; v = 0.95; lw = 6
                // Convection from the fin it is crossing, which is only as warm as the heat pipe has made it there.
                // h grows with air speed (∝ v^0.8) while the time spent in the fins falls (∝ 1/v), so faster air
                // leaves a little cooler but carries far more heat away in total.
                let fin = thermals?.finTemperature(atX: P.0) ?? hs
                q.temp += (fin - q.temp) * ex(0.18 / pow(max(k, 0.1), 0.8))
                q.inFins = true
            } else {
                past = hotTop - y
                w = 40 + past * 0.3; v = 0.95 / (1 + past / 70); lw = 6 + past * 0.12; mix = 1 / (1 + Double(past) / 45)
                if q.inFins {
                    q.inFins = false
                    exhaustTemp[fan] = exhaustTemp[fan].map { $0 + (q.temp - $0) * 0.04 } ?? q.temp
                }
                // The plume mixes into the room and cools, but slowly: air that has crossed warm fins is still warm as
                // it leaves, only a little cooler than the fins (owner, 2026-12-03).
                q.temp += (amb - q.temp) * ex(10)
            }
            let speed = 95 * max(k, 0.03) * Double(v)
            // A little turbulence, more once the air is free of the case.
            let t = now
            let turb = sin(t * q.freq + q.phase) * (q.s < sf ? 0.07 : past > 0 ? 0.07 + Double(past) * 0.002 : 0.03)
                + sin(t * q.freq * 2.3 + q.phase * 1.7) * (past > 0 ? Double(past) * 0.001 : 0.015)
            let off = (q.j + CGFloat(turb)) * w * 0.68
            let fadeIn = min(1, Double(q.s / (0.08 * L))), fadeOut = min(1, Double((L - q.s) / (0.06 * L)))
            let alpha = fadeIn * fadeOut * mix * Double(q.weight) * q.fade * Self.strength
            if alpha > 0.01 {
                // A short tail behind the parcel: where it was over the last fraction of a second, fading.
                let tail = CGFloat(speed * 0.08)
                let key = { (a: Double) in Stroke(temp: Int(q.temp.rounded()), alpha: Int((min(1, a) * 12).rounded()),
                                                  width: Int((lw * q.weight * 1.2).rounded())) }
                var prev: CGPoint?
                for (n, a) in [(3, 0.25), (2, 0.55), (1, 0.85), (0, 1.0)] {
                    let pt = lane.lut.at(max(0, q.s - tail * CGFloat(n)))
                    let p = CGPoint(x: pt.0 - pt.3 * off, y: pt.1 + pt.2 * off)
                    if let prev {
                        let k = key(alpha * a)
                        if k.alpha > 0 { strokes[k, default: Path()].move(to: prev); strokes[k, default: Path()].addLine(to: p) }
                    }
                    prev = p
                }
            }
            q.s += CGFloat(dt * speed)
            kept.append(q)
        }
        parcels = kept
    }

    /// Parcels released per lane per second at the fans' minimum speed, on a full-size drawing.
    private static let density = 7.0
    /// How strongly each wisp is drawn.
    private static let strength = 0.34

    private func newParcel(_ lane: Int, s: CGFloat) -> Parcel {
        Parcel(lane: lane, s: s, j: .random(in: -1...1), phase: .random(in: 0..<6.28), freq: 1.4 + .random(in: 0..<1.6),
               weight: .random(in: 0.7...1.3), temp: Self.ambient)
    }

    private func build(_ layout: BoardLayout) {
        kind = layout.kind
        parcels = []
        warm = false
        lanes = layout.air.map { route in
            var pts = [route.start]
            var from = route.start
            for c in route.curves { pts += cubicPoints(from, c.0, c.1, c.2, steps: 40); from = c.2 }
            let lut = Self.resample(pts)
            var i = 0
            while i < lut.y.count - 1, lut.y[i] > layout.fanInY { i += 1 }
            return Lane(route: route, lut: lut, fanAt: CGFloat(i) * 2)
        }
        spawn = lanes.map { _ in .random(in: 0..<1) }
    }

    /// A point and direction every 2 units along a polyline.
    private static func resample(_ pts: [CGPoint]) -> Lut {
        var cum: [CGFloat] = [0]
        for (a, b) in zip(pts, pts.dropFirst()) { cum.append(cum[cum.count - 1] + hypot(b.x - a.x, b.y - a.y)) }
        var lut = Lut()
        lut.length = cum[cum.count - 1]
        var j = 0
        var s: CGFloat = 0
        while s <= lut.length {
            while j < cum.count - 2, cum[j + 1] < s { j += 1 }
            let seg = max(cum[j + 1] - cum[j], 0.0001), u = (s - cum[j]) / seg
            lut.x.append(pts[j].x + (pts[j + 1].x - pts[j].x) * u)
            lut.y.append(pts[j].y + (pts[j + 1].y - pts[j].y) * u)
            s += 2
        }
        for i in 0..<lut.x.count {
            let a = max(0, i - 1), b = min(lut.x.count - 1, i + 1)
            let dx = lut.x[b] - lut.x[a], dy = lut.y[b] - lut.y[a], l = max(hypot(dx, dy), 0.0001)
            lut.tx.append(dx / l); lut.ty.append(dy / l)
        }
        return lut
    }

    // MARK: Drawing

    func paintFans(_ ctx: inout GraphicsContext, _ size: CGSize, geo: BoardGeometry) {
        var c = ctx
        _ = boardSpace(&c, size)
        c.concatenate(geo.boardTransform)
        for (i, (f, r)) in geo.layout.fans.enumerated() {
            let turn = (i < angle.count ? angle[i] : 0) * .pi / 180
            // The left fan spins the other way (owner, 2026-12-03), so its blades curve the other way too: a blade's
            // curve always sweeps back from its spin.
            let dir: Double = i == 0 ? -1 : 1
            let speed = i < rpm.count ? rpm[i] / 2300 : 0
            // Motion blur: the faster the fan, the more the blades smear behind themselves and the disc fills in.
            let smear = max(0, min(1, (speed - 1) / 2.2))
            if smear > 0 {
                let disc = Path(ellipseIn: CGRect(x: f.x - r * 0.92, y: f.y - r * 0.92, width: r * 1.84, height: r * 1.84))
                c.fill(disc, with: .color(BoardColours.white(0.05 * smear)))
            }
            let trail = 0.22 * smear
            for (ghost, alpha) in smear > 0 ? [(trail, 0.08), (trail * 0.66, 0.12), (trail * 0.33, 0.18), (0, 0.26 - 0.1 * smear)] : [(0, 0.26)] {
                var blades = Path()
                for b in 0..<11 {
                    let a = Double(b) * 2 * .pi / 11 + dir * (turn - ghost)
                    let p = { (ang: Double, rr: CGFloat) in CGPoint(x: f.x + CGFloat(cos(ang)) * rr, y: f.y + CGFloat(sin(ang)) * rr) }
                    blades.move(to: p(a, r * 0.32))
                    blades.addQuadCurve(to: p(a + dir * 0.62, r * 0.9), control: p(a + dir * 0.28, r * 0.66))
                }
                c.stroke(blades, with: .color(BoardColours.white(alpha)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            }
            let hub = Path(ellipseIn: CGRect(x: f.x - r * 0.3, y: f.y - r * 0.3, width: r * 0.6, height: r * 0.6))
            c.fill(hub, with: .color(BoardColours.hex(0x1B1E24)))
            c.stroke(hub, with: .color(BoardColours.white(0.34)), lineWidth: 1.4)
        }
    }

    func paintAir(_ ctx: inout GraphicsContext, _ size: CGSize, geo: BoardGeometry) {
        guard !strokes.isEmpty else { return }
        var layer = ctx
        layer.blendMode = .screen
        layer.addFilter(.blur(radius: 1.8))
        let strokes = strokes
        layer.drawLayer { l in
            _ = boardSpace(&l, size)
            l.concatenate(geo.boardTransform)
            l.blendMode = .plusLighter
            for (k, path) in strokes {
                l.stroke(path, with: .color(BoardColours.colour(Double(k.temp), Double(k.alpha) / 12)),
                         style: StrokeStyle(lineWidth: CGFloat(max(k.width, 1)), lineCap: .round))
            }
        }
    }
}
