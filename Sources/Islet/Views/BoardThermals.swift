import SwiftUI

/// The heat model behind the board drawing (owner, 2026-12-03: "use actual physics and thermodynamics"), anchored to the
/// live sensors and cheap enough to run every frame:
///
/// - **Parts** show their sensor's reading, but the sensors are read once a second, so between readings each part's
///   colour moves on toward the new value as a first-order lag (no jumps, no flicker). A first-order lag is also how a
///   lumped thermal mass answers a step: T' = (T_sensor − T) / τ.
/// - **The heat pipe** is a lumped RC line of `nodes` segments from fin stack to fin stack. Each node has a heat capacity
///   and conducts to its neighbours (a heat pipe's effective conductivity is very high, so it ends up nearly
///   isothermal, but heat still has to travel). Nodes over the chip are fed by it through the cold plate's thermal
///   resistance; nodes under the fins lose heat to the air by convection, with h growing with air speed as forced
///   convection does (h ∝ v^0.8) and a natural-convection floor when the fans are still. So when the chip warms, the pipe
///   warms first over the chip and the warmth spreads out to the fins over a few seconds, and faster fans pull the fin
///   ends cooler.
/// - **The air** (AirflowSim) trades heat with the fin node under it: a parcel crossing a cool fin stays cool.
@MainActor
final class BoardThermals {
    static let nodes = 48
    /// Conduction between neighbouring nodes over their heat capacity (per second, in node spacings²).
    private static let diffusion = 300.0
    /// Chip → pipe through the cold plate and its thermal paste (s), and the plate's drop (°C). The plate is copper and
    /// clamped right onto the chip, so the pipe over it runs only a few degrees under the chip: a red-hot chip makes a
    /// red-hot pipe (owner, 2026-12-04: "the pipes should get hot").
    private static let feedTime = 0.15
    private static let plateDrop = 2.5
    /// Convection from the fin nodes: hA/C at the fans' minimum speed, scaled by (air speed)^0.8. Small next to the
    /// pipe's own conduction, as on a real heat pipe: the fin ends run a few degrees under the middle (about 6°C at full
    /// fans, 3°C at the slowest).
    private static let finLoss = 0.07
    /// Everywhere else the pipe is wrapped in the case: a small loss.
    private static let otherLoss = 0.01
    /// Parts' colours following their sensors (s).
    private static let partLag = 0.8

    private(set) var shown: [String: Double] = [:]
    private(set) var pipe: [Double] = []
    private(set) var pipePoints: [CGPoint] = []
    private var feeds: [Bool] = []
    private var cools: [Bool] = []
    private var layoutKind: BoardKind?
    private var last: Double = 0
    /// The largest change in the last step, °C per second: tells when everything has settled.
    private var drift = 0.0

    /// Nothing visible is still changing, so the still drawing can stop redrawing every frame.
    func settled(_ targets: [String: Double]) -> Bool {
        drift < 0.05 && targets.allSatisfy { id, t in abs((shown[id] ?? t) - t) < 0.1 }
    }

    /// The fin stack's temperature at a point along it: what the air crossing there is warmed toward.
    func finTemperature(atX x: CGFloat) -> Double? {
        guard !pipe.isEmpty, cools.contains(true) else { return nil }
        var best = 0, gap = CGFloat.infinity
        for (i, p) in pipePoints.enumerated() where cools[i] {
            let d = abs(p.x - x)
            if d < gap { gap = d; best = i }
        }
        return pipe[best] - 3   // fin efficiency: the fins run a little cooler than the pipe they sit on
    }

    func step(now: Double, layout: BoardLayout, targets: [String: Double], fanSpeed: Double) {
        let dt = last == 0 ? 0 : min(0.1, max(0, now - last))
        last = now
        if layoutKind != layout.kind { build(layout) }
        var moved = 0.0
        // Parts: first-order lag toward each sensor's latest reading.
        let a = dt > 0 ? 1 - exp(-dt / Self.partLag) : 0
        for (id, t) in targets {
            guard let s = shown[id] else { shown[id] = t; continue }
            let v = s + (t - s) * a
            moved = max(moved, abs(v - s) / max(dt, 0.001))
            shown[id] = v
        }
        for id in shown.keys where targets[id] == nil { shown[id] = nil }
        guard !pipe.isEmpty, let chip = [targets["cpuP"], targets["gpu"]].compactMap({ $0 }).max() else {
            drift = dt > 0 ? moved : 0
            return
        }
        let source = chip - Self.plateDrop
        if pipe.allSatisfy({ $0 == 0 }) {
            // First look: start from the steady state for these readings rather than a cold pipe.
            pipe = Array(repeating: source, count: Self.nodes)
            for _ in 0..<12000 { integrate(1.0 / 1050, source: source, fanSpeed: fanSpeed) }
            drift = moved
            return
        }
        let before = pipe
        // Explicit steps, small enough to be stable for the diffusion (h · 2D < 1). Time runs as on the real Mac, only
        // a few times quicker than a real heat pipe's (owner: "still quick"): heat crosses to the fins in 2 to 3 seconds.
        let n = Int((dt * 1050).rounded(.up))
        for _ in 0..<n { integrate(dt / Double(max(n, 1)), source: source, fanSpeed: fanSpeed) }
        if dt > 0 {
            for i in 0..<pipe.count { moved = max(moved, abs(pipe[i] - before[i]) / dt) }
        }
        drift = moved
    }

    private func integrate(_ h: Double, source: Double, fanSpeed: Double) {
        let amb = AirflowSim.ambient
        let hFin = Self.finLoss * (0.25 + pow(max(fanSpeed, 0), 0.8))
        var next = pipe
        let n = pipe.count
        for i in 0..<n {
            let l = pipe[i > 0 ? i - 1 : i], r = pipe[i < n - 1 ? i + 1 : i]
            var d = Self.diffusion * (l + r - 2 * pipe[i])
            if feeds[i] { d += (source - pipe[i]) / Self.feedTime }
            d -= (cools[i] ? hFin : Self.otherLoss) * (pipe[i] - amb)
            next[i] = pipe[i] + h * d
        }
        pipe = next
    }

    private func build(_ layout: BoardLayout) {
        layoutKind = layout.kind
        pipePoints = Self.resample(layout.pipe, count: Self.nodes)
        pipe = pipePoints.isEmpty ? [] : Array(repeating: 0, count: pipePoints.count)
        // The whole cold plate feeds the pipe, not only the part right over the die.
        let chip = layout.plate ?? layout.package ?? .zero
        feeds = pipePoints.map { $0.x >= chip.minX && $0.x <= chip.maxX }
        cools = pipePoints.map { p in layout.fins.contains { p.x >= $0.minX && p.x <= $0.maxX } }
    }

    /// `count` evenly spaced points along a polyline.
    static func resample(_ pts: [CGPoint], count: Int) -> [CGPoint] {
        guard pts.count > 1 else { return [] }
        var cum: [CGFloat] = [0]
        for (a, b) in zip(pts, pts.dropFirst()) { cum.append(cum[cum.count - 1] + hypot(b.x - a.x, b.y - a.y)) }
        let total = cum[cum.count - 1]
        var out: [CGPoint] = []
        var j = 0
        for k in 0..<count {
            let s = total * (CGFloat(k) + 0.5) / CGFloat(count)
            while j < cum.count - 2, cum[j + 1] < s { j += 1 }
            let u = (s - cum[j]) / max(cum[j + 1] - cum[j], 0.0001)
            out.append(CGPoint(x: pts[j].x + (pts[j + 1].x - pts[j].x) * u, y: pts[j].y + (pts[j + 1].y - pts[j].y) * u))
        }
        return out
    }
}
