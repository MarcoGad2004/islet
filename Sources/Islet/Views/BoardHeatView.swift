import SwiftUI

// The board card on the Temperature & Fans page (owner, 2026-12-03, mock-up A with its airflow): a drawing of this Mac's
// insides with every part that has a sensor coloured by its temperature, the air drawn flowing through it on a Mac with
// fans, and the CPU, GPU and SSD readings under it as its key. Hovering a part names it and lights its reading; hovering
// a reading lights its parts. Layouts and sensors: BoardLayouts.swift.

/// What the pointer is over.
enum BoardHover: Equatable {
    case part(String)
    /// Something without a sensor: a fan, the fins, a speaker…
    case thing(String)
    /// A reading under the drawing.
    case group(BoardGroup)
}

// MARK: - Colours (the mock-up's Spectrum palette)

enum BoardColours {
    private static let stops: [(Double, (Double, Double, Double))] = [
        (24, (47, 111, 222)), (34, (64, 180, 245)), (44, (90, 214, 200)), (54, (255, 214, 10)),
        (66, (255, 159, 10)), (80, (255, 69, 58)), (95, (255, 45, 85)),
    ]

    static func rgb(_ t: Double) -> (Double, Double, Double) {
        guard t > stops[0].0 else { return stops[0].1 }
        for i in 1..<stops.count where t <= stops[i].0 {
            let (a, ca) = stops[i - 1], (b, cb) = stops[i]
            let f = (t - a) / (b - a)
            return (ca.0 + (cb.0 - ca.0) * f, ca.1 + (cb.1 - ca.1) * f, ca.2 + (cb.2 - ca.2) * f)
        }
        return stops[stops.count - 1].1
    }

    static func colour(_ t: Double, _ alpha: Double = 1) -> Color {
        let c = rgb(t)
        return Color(.sRGB, red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, opacity: alpha)
    }

    static func white(_ a: Double) -> Color { Color(.sRGB, white: 1, opacity: a) }
    static func hex(_ v: UInt32) -> Color {
        Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

// MARK: - The card

struct BoardHeatCard: View {
    let stats: MacStats
    let kind: BoardKind
    let big: Bool
    /// Tapping the readings opens the explanation under the card (tooltips don't show in the panels).
    let explain: () -> Void

    @State private var hover: BoardHover?
    /// The hottest each part has been since the page opened.
    @State private var hottest: [String: Double] = [:]
    @State private var air = AirflowSim()
    @State private var thermals = BoardThermals()
    /// Each part's reading with the second-to-second jitter taken out (`smooth`).
    @State private var smoothed: [String: Double] = [:]
    /// The opening: the drawing starts grey and each part fades to its colour as its reading comes in, a moment apart,
    /// while the fans spin up from still and the air flows in from the vents (owner, 2026-12-03).
    @State private var opened = Date.timeIntervalSinceReferenceDate
    /// When each part's first reading arrived after opening.
    @State private var seen: [String: Double] = [:]
    @State private var introDone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var layout: BoardLayout { BoardLayout.layout(for: kind, chip: stats.specs?.chip) }

    var body: some View {
        let t = stats.snapshot.thermal
        // The drawing follows the smoothed readings; a part not yet smoothed (just appeared) uses its raw one.
        let temps = partTemps(t).merging(smoothed.filter { partTemps(t)[$0.key] != nil }) { _, s in s }
        VStack(alignment: .leading, spacing: 8) {
            BoardDrawing(layout: layout, big: big, chip: stats.specs?.chip, temps: temps, fans: stats.snapshot.fans.map(\.rpm), air: air, thermals: thermals,
                         highlight: highlight, reveal: reduceMotion ? nil : BoardReveal(opened: opened, seen: seen, layout: layout),
                         introDone: introDone || reduceMotion, visible: stats.panelOpen, hover: $hover)
                .aspectRatio(BoardLayout.viewBox.width / BoardLayout.viewBox.height, contentMode: .fit)
                .accessibilityElement()
                .accessibilityLabel("Inside this Mac, coloured by temperature")
            // No "Hottest" line under the readings (owner, 2026-12-07): while the pointer is on a part, its name and
            // reading take the readings' place instead, so the card never changes height.
            // (A reading itself under the pointer keeps the row, which highlights its parts.)
            let onDrawing: Bool = { if case .group = hover { return false }; return hover != nil }()
            ZStack(alignment: .leading) {
                readings(t).opacity(onDrawing ? 0 : 1).allowsHitTesting(!onDrawing)
                if onDrawing {
                    Text(caption(temps, t))
                        .font(.system(size: 12)).foregroundStyle(IsletInk.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: onDrawing)
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        .background(FanPlatter())
        .onAppear {
            opened = Date.timeIntervalSinceReferenceDate
            seen = [:]
            introDone = false
            air.restart()
        }
        // The opening runs until the last part to get a reading has faded in.
        .task(id: seen.count) {
            let last = (seen.values.max() ?? opened) + BoardReveal.stagger * Double(layout.parts.count) + BoardReveal.fade
            try? await Task.sleep(for: .seconds(max(0.3, last - Date.timeIntervalSinceReferenceDate) + 0.1))
            if !Task.isCancelled, seen.count >= partTemps(stats.snapshot.thermal).count { introDone = true }
        }
        .onChange(of: stats.snapshot.date, initial: true) { _, _ in
            let now = Date.timeIntervalSinceReferenceDate
            for id in partTemps(stats.snapshot.thermal).keys where seen[id] == nil { seen[id] = now }
            for (id, v) in partTemps(stats.snapshot.thermal) {
                smoothed[id] = Self.smooth(smoothed[id], v)
                hottest[id] = max(hottest[id] ?? v, v)
            }
        }
    }

    /// The parts lit by the current hover: one part, or every part of a reading.
    private var highlight: Set<String>? {
        switch hover {
        case .part(let id): [id]
        case .group(let g): Set(layout.parts.filter { $0.group == g }.map(\.id))
        default: nil
        }
    }

    private func partTemps(_ t: ThermalSample) -> [String: Double] {
        var out: [String: Double] = [:]
        for p in layout.parts {
            // The chip's parts follow the same figures as the readings, so the key and the drawing agree.
            let v: Double? = switch p.id {
            case "gpu": t.gpuAverage ?? t.board["gpu"]
            default: BoardSensors.temperature(of: p, in: layout, t.board)
            }
            if let v, v >= 10, v < 130 { out[p.id] = v }
        }
        return out
    }

    // The key: CPU, GPU and SSD, each with its colour.
    private func readings(_ t: ThermalSample) -> some View {
        let groups: [(BoardGroup, String, Double?)] = [(.cpu, "CPU", t.cpuAverage), (.gpu, "GPU", t.gpuAverage), (.ssd, "SSD", t.ssd)]
        let lit: BoardGroup? = switch hover {
        case .group(let g): g
        case .part(let id): layout.parts.first { $0.id == id }?.group
        default: nil
        }
        // Never "182…": when "182 °F" three times over doesn't fit the card, the row drops the unit letter ("182°", as
        // Weather does). A plain tap explains.
        return ViewThatFits(in: .horizontal) {
            readingsRow(groups, lit, short: false)
            readingsRow(groups, lit, short: true)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: explain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Explain", explain)
        .accessibilityHint("Explains the readings")
    }

    private func readingsRow(_ groups: [(BoardGroup, String, Double?)], _ lit: BoardGroup?, short: Bool) -> some View {
        HStack(spacing: short ? 8 : 10) {
            ForEach(groups.filter { $0.2 != nil || $0.0 != .ssd }, id: \.1) { g, name, v in
                HStack(spacing: 5) {
                    Circle().fill(v.map { AnyShapeStyle(BoardColours.colour($0)) } ?? AnyShapeStyle(IsletInk.tertiary)).frame(width: 7, height: 7)
                    Text(name).foregroundStyle(IsletInk.secondary)
                    Text(short ? Self.shortTemperature(v) : MacStatsFormat.temperature(v)).fontWeight(.semibold).monospacedDigit()
                        .foregroundStyle(IsletInk.primary)
                }
                .font(.system(size: 12))
                .lineLimit(1)
                // The full row only counts as fitting at its natural width. The short one is the last resort: it may
                // shrink a little rather than ask for more than the card has (which pushed the card past the panel).
                .modifier(ReadingFit(fixed: !short))
                .opacity(lit == nil || lit == g ? 1 : 0.45)
                .onContinuousHover { phase in
                    if case .active = phase { hover = .group(g) } else if hover == .group(g) { hover = nil }
                }
            }
            Spacer(minLength: 0)
        }
    }

    private struct ReadingFit: ViewModifier {
        let fixed: Bool
        func body(content: Content) -> some View {
            if fixed { content.fixedSize() } else { content.minimumScaleFactor(0.75) }
        }
    }

    /// "182°" from "182 °F": the unit letter goes, the degree sign stays.
    static func shortTemperature(_ v: Double?) -> String {
        MacStatsFormat.temperature(v).replacingOccurrences(of: #"\s*°\s*[CF]"#, with: "°", options: .regularExpression)
    }

    private func caption(_ temps: [String: Double], _ t: ThermalSample) -> String {
        let fmt = MacStatsFormat.temperature
        switch hover {
        case .part(let id):
            guard let p = layout.parts.first(where: { $0.id == id }) else { return "" }
            guard let v = temps[id] else { return p.name }
            return "\(p.name) · \(fmt(v))" + (hottest[id].map { " · hottest \(fmt($0))" } ?? "")
        case .group(let g):
            let list = layout.parts.filter { $0.group == g }.compactMap { p in temps[p.id].map { (p.name, $0) } }
            var seen = Set<String>()
            return list.filter { seen.insert($0.0).inserted }.map { "\($0.0) \(Self.short(fmt($0.1)))" }.joined(separator: " · ")
        case .thing(let name):
            if name.hasSuffix(" fan") || name == "Fan" {
                let i = name.hasPrefix("Right") ? 1 : 0
                let fans = stats.snapshot.fans
                guard i < fans.count else { return name }
                return fans[i].rpm < 1 ? "\(name) · stopped" : "\(name) · \(Self.rpm(fans[i].rpm)) rpm"
            }
            if name.lowercased().hasSuffix("heat sink fins"), let e = air.exhaust(name.hasPrefix("Right") ? 1 : 0) {
                return "\(name) · air out about \(fmt(e))"
            }
            return name
        case nil:
            return " "
        }
    }

    /// The sensors wander by a degree or so from one second to the next. A small change is averaged in slowly (about
    /// four readings), so that jitter doesn't flicker the colours; a big one is real and goes through almost at once.
    static func smooth(_ old: Double?, _ new: Double) -> Double {
        guard let old else { return new }
        let jump = abs(new - old)
        let a = 0.25 + 0.6 * max(0, min(1, (jump - 1.5) / 6))
        return old + (new - old) * a
    }

    /// "171°" from "171°F".
    static func short(_ s: String) -> String { s.replacingOccurrences(of: "°F", with: "°").replacingOccurrences(of: "°C", with: "°") }

    static func rpm(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        return f.string(from: NSNumber(value: v.rounded())) ?? "\(Int(v))"
    }
}

// MARK: - The drawing

private struct BoardDrawing: View {
    let layout: BoardLayout
    let big: Bool
    let chip: String?
    let temps: [String: Double]
    let fans: [Double]
    let air: AirflowSim
    let thermals: BoardThermals
    let highlight: Set<String>?
    /// nil: no opening (Reduce Motion).
    let reveal: BoardReveal?
    let introDone: Bool
    /// The panel is on screen: nothing animates (or costs anything) while it's closed.
    let visible: Bool
    @Binding var hover: BoardHover?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var geo: BoardGeometry { BoardGeometry(layout: layout, big: big) }
    /// The fans' speed as a multiple of their minimum (about 2,300 rpm): air speed, for convection.
    private var fanSpeed: Double { fans.isEmpty ? 0 : fans.reduce(0, +) / Double(fans.count) / 2300 }

    var body: some View {
        GeometryReader { g in drawing(g.size) }
    }

    private func drawing(_ size: CGSize) -> some View {
        ZStack {
            // The still drawing redraws every frame only while something on it is changing: the opening, a part's colour
            // moving to a new reading, heat travelling along the pipe.
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !visible || (introDone && thermals.settled(temps)))) { tl in
                Canvas { ctx, size in
                    let now = tl.date.timeIntervalSinceReferenceDate
                    thermals.step(now: now, layout: layout, targets: temps, fanSpeed: fanSpeed)
                    BoardPainter(geo: geo, temps: thermals.shown, highlight: highlight,
                                 shown: { id in introDone ? 1 : reveal?.amount(id, now) ?? 1 },
                                 pipe: Array(zip(thermals.pipePoints, thermals.pipe))).paint(&ctx, size)
                }
            }
            if !layout.fans.isEmpty {
                // The fans and the air: redrawn every frame, so they're a layer of their own over the still drawing.
                // Stopped while the panel is closed, and once the fans are still and the air has settled.
                TimelineView(.animation(minimumInterval: 1.0 / 30,
                                        paused: reduceMotion || !visible || (fans.allSatisfy { $0 < 1 } && air.settled))) { tl in
                    Canvas { ctx, size in
                        let now = tl.date.timeIntervalSinceReferenceDate
                        air.step(now: now, geo: geo, temps: temps, fans: fans, size: size, animate: !reduceMotion, thermals: thermals)
                        air.paintFans(&ctx, size, geo: geo)
                        if !reduceMotion { air.paintAir(&ctx, size, geo: geo) }
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let p): hover = hitTest(p, size)
            case .ended: if case .group = hover {} else { hover = nil }
            }
        }
    }

    private func hitTest(_ p: CGPoint, _ size: CGSize) -> BoardHover? {
        guard size.width > 0 else { return nil }
        let vb = BoardLayout.viewBox, s = size.width / vb.width
        let q = CGPoint(x: p.x / s + vb.minX, y: p.y / s + vb.minY)
        let bt = geo.boardTransform
        // Parts first (the smallest on top), then everything else.
        for part in layout.parts.sorted(by: { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }) {
            if let r = part.radius {
                if hypot(q.x - part.rect.minX, q.y - part.rect.minY) <= r + 8 { return .part(part.id) }
            } else if geo.caseFrame(part).insetBy(dx: -2, dy: -2).contains(q) {
                return .part(part.id)
            }
        }
        for (i, f) in layout.fans.enumerated() {
            let c = f.0.applying(bt)
            if hypot(q.x - c.x, q.y - c.y) <= f.1 * geo.k { return .thing(layout.fans.count == 1 ? "Fan" : (i == 0 ? "Left fan" : "Right fan")) }
        }
        for (i, r) in layout.fins.enumerated() where r.applying(bt).contains(q) {
            return .thing(layout.fins.count == 1 ? "Heat sink fins" : (i == 0 ? "Left heat sink fins" : "Right heat sink fins"))
        }
        if !layout.pipe.isEmpty, Self.near(q, layout.pipe.map { $0.applying(bt) }, within: layout.pipeWidth / 2 * geo.k) {
            return .thing("Heat pipe")
        }
        let things: [(CGRect?, String, Bool)] = [
            (layout.package, "\(chipName) chip", true), (layout.plate, "Heat sink", true), (layout.spreader, "Heat spreader", true),
            (layout.shield, "Shield over the chips", true), (layout.antenna, "Antenna bar", true), (layout.trackpad, "Trackpad", false),
        ]
        for (r, name, onBoard) in things {
            if let r, (onBoard ? r.applying(bt) : r).contains(q) { return .thing(name) }
        }
        for (i, r) in layout.speakers.enumerated() where r.contains(q) { return .thing(i == 0 ? "Left speaker" : "Right speaker") }
        for (side, ports) in [(0, layout.portsLeft), (1, layout.portsRight)] {
            for port in ports {
                let y = port.y * geo.k, h = port.height * geo.k
                let r = CGRect(x: side == 0 ? -12 : 988, y: y - 2, width: 24, height: h + 4)
                if r.contains(q) { return .thing(port.isJack ? "Headphone jack" : "\(port.name) port") }
            }
        }
        return nil
    }

    private var chipName: String {
        chip.map { $0.replacingOccurrences(of: "Apple ", with: "") } ?? "Apple"
    }

    static func near(_ q: CGPoint, _ line: [CGPoint], within d: CGFloat) -> Bool {
        zip(line, line.dropFirst()).contains { a, b in
            let ab = CGPoint(x: b.x - a.x, y: b.y - a.y), aq = CGPoint(x: q.x - a.x, y: q.y - a.y)
            let len = ab.x * ab.x + ab.y * ab.y
            let t = len > 0 ? max(0, min(1, (aq.x * ab.x + aq.y * ab.y) / len)) : 0
            return hypot(q.x - (a.x + ab.x * t), q.y - (a.y + ab.y * t)) <= d
        }
    }
}

/// Maps the 1000 x 700 frame (plus the view box's margins) onto the view.
func boardSpace(_ ctx: inout GraphicsContext, _ size: CGSize) -> CGFloat {
    let vb = BoardLayout.viewBox, s = size.width / vb.width
    ctx.scaleBy(x: s, y: s)
    ctx.translateBy(x: -vb.minX, y: -vb.minY)
    return s
}

/// The still drawing: case, speakers and ports, the heat glow, then the board and its parts on top.
private struct BoardPainter {
    let geo: BoardGeometry
    let temps: [String: Double]
    let highlight: Set<String>?
    /// How far a part has faded from grey to its colour (the opening): 0 to 1.
    var shown: (String) -> Double = { _ in 1 }
    /// The heat pipe's nodes and their temperatures (BoardThermals).
    var pipe: [(CGPoint, Double)] = []
    var layout: BoardLayout { geo.layout }

    private let line = BoardColours.white(0.34), faint = BoardColours.white(0.14)

    private func dimmed(_ id: String) -> Bool { highlight.map { !$0.contains(id) } ?? false }

    func paint(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let units = BoardLayout.viewBox.width / max(size.width, 1)
        // Strokes as the mock-up drew them: a little heavier than one unit, so they hold up at the panel's size.
        let sw = { (v: CGFloat) in v * max(1, units / 2.4) }
        var c = ctx
        _ = boardSpace(&c, size)

        // The case, trackpad, speakers and port openings.
        let chassis = Path(roundedRect: BoardLayout.chassis, cornerRadius: 46)
        c.fill(chassis, with: .color(BoardColours.hex(0x16171C)))
        c.stroke(chassis, with: .color(BoardColours.white(0.2)), lineWidth: sw(2))
        if let tp = layout.trackpad {
            c.stroke(Path(roundedRect: tp, cornerRadius: 18), with: .color(faint), style: StrokeStyle(lineWidth: sw(1.4), dash: [7, 6]))
        }
        for r in layout.speakers {
            c.fill(Path(roundedRect: r, cornerRadius: 14), with: .color(BoardColours.white(0.03)))
            c.stroke(Path(roundedRect: r, cornerRadius: 14), with: .color(faint), lineWidth: sw(1.3))
            var dots = Path()
            var y = r.minY + 16
            while y < r.maxY - 8 {
                var x = r.minX + 16
                while x < r.maxX - 8 { dots.addEllipse(in: CGRect(x: x - 2.2, y: y - 2.2, width: 4.4, height: 4.4)); x += 14 }
                y += 14
            }
            c.fill(dots, with: .color(BoardColours.white(0.12)))
        }
        for (left, ports) in [(true, layout.portsLeft), (false, layout.portsRight)] {
            for port in ports {
                let y = port.y * geo.k, h = port.height * geo.k
                let r = port.isJack ? CGRect(x: left ? -9 : 991, y: y, width: h, height: h) : CGRect(x: left ? -7 : 993, y: y, width: 14, height: h)
                let p = port.isJack ? Path(ellipseIn: r) : Path(roundedRect: r, cornerRadius: 5)
                c.fill(p, with: .color(BoardColours.hex(0x2B2F37)))
                c.stroke(p, with: .color(line), lineWidth: sw(1.2))
            }
        }

        // The heat glow, blurred, kept inside the case, under the board.
        var glow = ctx
        glow.addFilter(.blur(radius: 24 / units))
        glow.drawLayer { g in
            _ = boardSpace(&g, size)
            g.clip(to: chassis)
            for p in layout.parts {
                guard let t = temps[p.id] else { continue }
                let f = geo.caseFrame(p)
                let centre = p.radius != nil ? p.rect.origin : CGPoint(x: f.midX, y: f.midY)
                let rx = p.radius != nil ? 40 : f.width * 0.6 + 12 * (p.onBoard ? geo.k : 1)
                let ry = p.radius != nil ? 40 : f.height * 0.6 + 12 * (p.onBoard ? geo.k : 1)
                var a = max(0.05, min(0.9, (t - 27) / 45)) * shown(p.id)
                if dimmed(p.id) { a *= 0.1 }
                g.fill(Path(ellipseIn: CGRect(x: centre.x - rx, y: centre.y - ry, width: rx * 2, height: ry * 2)),
                       with: .color(BoardColours.colour(t, a)))
            }
        }

        // The cells and palm rests sit in the case.
        for p in layout.parts where !p.onBoard { part(&c, p, sw) }

        // The board layer (a little smaller on the bigger size).
        var b = c
        b.concatenate(geo.boardTransform)
        var outline = Path()
        outline.addLines(geo.outline)
        outline.closeSubpath()
        b.fill(outline, with: .color(BoardColours.hex(0x1F232A)))
        b.stroke(outline, with: .color(BoardColours.white(0.4)), style: StrokeStyle(lineWidth: sw(1.5), lineJoin: .round))
        if let r = layout.shield {
            b.fill(Path(roundedRect: r, cornerRadius: 6), with: .color(BoardColours.white(0.03)))
            b.stroke(Path(roundedRect: r, cornerRadius: 6), with: .color(BoardColours.white(0.22)), lineWidth: sw(1.2))
        }
        for r in layout.connectors {
            b.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(BoardColours.hex(0x2C3038)))
            b.stroke(Path(roundedRect: r, cornerRadius: 2), with: .color(BoardColours.white(0.2)), lineWidth: sw(1))
        }
        for p in layout.screws {
            b.stroke(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)), with: .color(BoardColours.white(0.3)), lineWidth: sw(1.3))
            b.fill(Path(ellipseIn: CGRect(x: p.x - 2.4, y: p.y - 2.4, width: 4.8, height: 4.8)), with: .color(BoardColours.white(0.3)))
        }
        if let r = layout.antenna {
            b.fill(Path(roundedRect: r, cornerRadius: r.height / 2), with: .color(BoardColours.white(0.04)))
            b.stroke(Path(roundedRect: r, cornerRadius: r.height / 2), with: .color(faint), lineWidth: sw(1.2))
        }
        for r in layout.fins {
            b.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(BoardColours.hex(0x23262D)))
            b.stroke(Path(roundedRect: r, cornerRadius: 4), with: .color(line), lineWidth: sw(1.2))
            var fins = Path()
            var x = r.minX + 6
            while x < r.maxX - 2 { fins.move(to: CGPoint(x: x, y: r.minY + 4)); fins.addLine(to: CGPoint(x: x, y: r.maxY - 4)); x += 7 }
            b.stroke(fins, with: .color(BoardColours.white(0.13)), lineWidth: 1.6)
        }
        for (f, r) in layout.fans {
            let disc = Path(ellipseIn: CGRect(x: f.x - r, y: f.y - r, width: r * 2, height: r * 2))
            b.fill(disc, with: .color(BoardColours.white(0.025)))
            b.stroke(disc, with: .color(line), lineWidth: 1.6)
            // Exhaust arrows at the hinge vent.
            var arrows = Path()
            for x in [f.x - 40, f.x + 40] {
                arrows.move(to: CGPoint(x: x, y: 92)); arrows.addLine(to: CGPoint(x: x, y: 62))
                arrows.move(to: CGPoint(x: x - 7, y: 71)); arrows.addLine(to: CGPoint(x: x, y: 62)); arrows.addLine(to: CGPoint(x: x + 7, y: 71))
            }
            b.stroke(arrows, with: .color(BoardColours.white(0.32)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
        }
        if !layout.pipe.isEmpty {
            var pipe = Path()
            pipe.addLines(layout.pipe)
            let sk = shown("cpuP")
            b.stroke(pipe, with: .color(BoardColours.white(0.15 * (1 - sk))), style: StrokeStyle(lineWidth: layout.pipeWidth, lineCap: .round, lineJoin: .round))
            // Each node in its own colour, so warmth can be seen travelling from the chip out to the fins. Drawn opaque in
            // a layer that's then faded, so the joins between nodes don't show.
            let nodes = self.pipe
            var layer = b
            layer.opacity = 0.92 * sk
            layer.drawLayer { l in
                for (i, (p, t)) in nodes.enumerated() {
                    var seg = Path()
                    // From halfway to the previous node (or the pipe's own end) to halfway to the next.
                    let a = i > 0 ? CGPoint(x: (nodes[i - 1].0.x + p.x) / 2, y: (nodes[i - 1].0.y + p.y) / 2) : layout.pipe[0]
                    let z = i < nodes.count - 1 ? CGPoint(x: (nodes[i + 1].0.x + p.x) / 2, y: (nodes[i + 1].0.y + p.y) / 2)
                                                : layout.pipe[layout.pipe.count - 1]
                    seg.move(to: a)
                    seg.addLine(to: p)
                    seg.addLine(to: z)
                    l.stroke(seg, with: .color(BoardColours.colour(t)),
                             style: StrokeStyle(lineWidth: layout.pipeWidth, lineCap: i == 0 || i == nodes.count - 1 ? .round : .butt, lineJoin: .round))
                }
            }
        }
        if let r = layout.plate {
            b.stroke(Path(roundedRect: r, cornerRadius: 16), with: .color(BoardColours.white(0.26)), lineWidth: sw(1.3))
        }
        if let r = layout.spreader {
            b.fill(Path(roundedRect: r, cornerRadius: 14), with: .color(BoardColours.white(0.025)))
            b.stroke(Path(roundedRect: r, cornerRadius: 14), with: .color(BoardColours.white(0.2)), style: StrokeStyle(lineWidth: sw(1.2), dash: [8, 6]))
        }
        if let r = layout.package {
            b.fill(Path(roundedRect: r, cornerRadius: 7), with: .color(BoardColours.hex(0x2A2E36)))
            b.stroke(Path(roundedRect: r, cornerRadius: 7), with: .color(BoardColours.white(0.5)), lineWidth: sw(1.5))
        }
        for p in layout.parts where p.onBoard { part(&b, p, sw) }
    }

    /// One part: filled with its temperature's colour, or left grey when this Mac has no sensor for it.
    private func part(_ c: inout GraphicsContext, _ p: BoardPart, _ sw: (CGFloat) -> CGFloat) {
        let t = temps[p.id]
        var layer = c
        if dimmed(p.id) { layer.opacity = 0.22 }
        if let r = p.radius {
            let circle = Path(ellipseIn: CGRect(x: p.rect.minX - r, y: p.rect.minY - r, width: r * 2, height: r * 2))
            layer.fill(circle, with: .color(BoardColours.white(0.15)))
            if let t { layer.fill(circle, with: .color(BoardColours.colour(t, shown(p.id)))) }
            layer.stroke(circle, with: .color(BoardColours.white(0.55)), lineWidth: 2)
            layer.fill(Path(ellipseIn: CGRect(x: p.rect.minX - 3.5, y: p.rect.minY - 3.5, width: 7, height: 7)), with: .color(.white))
            return
        }
        let f = geo.frame(p)
        // Grey until the reading has faded in (and for good, on a part with no sensor).
        let k = t == nil ? 0 : shown(p.id)
        let grey = BoardColours.white(0.06 * (1 - k))
        let colour = t.map { BoardColours.colour($0, 0.42 * k) } ?? .clear
        let stroke = BoardColours.white(0.28 + 0.14 * k)
        if let (cols, rows) = p.grid {
            let gw = (f.width - CGFloat(cols - 1) * 12) / CGFloat(cols), gh = (f.height - CGFloat(rows - 1) * 12) / CGFloat(rows)
            for i in 0..<cols {
                for j in 0..<rows {
                    let r = Path(roundedRect: CGRect(x: f.minX + CGFloat(i) * (gw + 12), y: f.minY + CGFloat(j) * (gh + 12), width: gw, height: gh), cornerRadius: 3)
                    layer.fill(r, with: .color(grey)); layer.fill(r, with: .color(colour))
                    layer.stroke(r, with: .color(stroke), lineWidth: sw(1.2))
                }
            }
            return
        }
        let radius: CGFloat = p.group == .bat ? 12 : [BoardGroup.cpu, .gpu, .mem].contains(p.group) ? 3 : 4
        let shape = Path(roundedRect: f, cornerRadius: radius)
        layer.fill(shape, with: .color(grey)); layer.fill(shape, with: .color(colour))
        layer.stroke(shape, with: .color(stroke), lineWidth: sw(1.2))
        if p.group == .bat {
            layer.fill(Path(roundedRect: CGRect(x: f.midX - 14, y: f.minY + 6, width: 28, height: 7), cornerRadius: 2), with: .color(BoardColours.white(0.14)))
        }
    }
}

/// The opening's timing: parts fade in one after another, from the chip outward, each as soon as its reading is in.
struct BoardReveal {
    let opened: Double
    let seen: [String: Double]
    let layout: BoardLayout
    static let stagger = 0.035
    static let fade = 0.45

    func amount(_ id: String, _ now: Double) -> Double {
        guard let at = seen[id] else { return 0 }
        let centre = layout.package.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: 500, y: 200)
        let order = layout.parts.sorted {
            hypot($0.rect.midX - centre.x, $0.rect.midY - centre.y) < hypot($1.rect.midX - centre.x, $1.rect.midY - centre.y)
        }.firstIndex { $0.id == id } ?? 0
        let start = max(opened + 0.15 + BoardReveal.stagger * Double(order), at)
        let u = max(0, min(1, (now - start) / BoardReveal.fade))
        return u * u * (3 - 2 * u)
    }
}
