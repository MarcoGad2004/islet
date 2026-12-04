import CoreGraphics
import Foundation
import IOKit

// The drawing behind the Temperature & Fans page's board card (owner, 2026-12-03: mock-up A, approved with its airflow
// at https://claude.ai/artifact/WQZkcYpKxwKrk9WZu3cGT9, frozen copy board-heatmap-approved-airflow-2026-12-03.html).
// Each layout is traced from iFixit's photos, a Creative Electron X-ray (Air) and Apple's repair manual (Pro), seen from
// above with the hinge at the top and the Mac's left on the left, in a 1000 x 700 frame. No text is drawn on it: the
// readings under it are the key, and hovering links the two.

/// Which drawing fits this Mac. Only MacBooks with Apple silicon get one; anything else keeps the plain tiles.
enum BoardKind: String, Sendable, Equatable {
    /// MacBook Air (M-series, fanless), 13″ and 15″.
    case air
    /// MacBook Pro 14″ and 16″ (two fans): the M1 Pro through M5 generations share this inside.
    case pro

    /// MacBook Pro 14″ with a base chip (M3 and later): one fan, on the left, and the board across the right.
    case proOneFan
    /// MacBook Neo (A-series, fanless).
    case neo
}

enum BoardGroup: String, Sendable, CaseIterable {
    case cpu, gpu, mem, ssd, pwr, rf, io, tb, bat, `case`, disp
}

struct BoardPart: Sendable, Identifiable {
    let id: String
    let group: BoardGroup
    let name: String
    /// For a dot (`radius` set): `origin` is its centre.
    let rect: CGRect
    var radius: CGFloat?
    /// Power stages: drawn as a grid of small parts.
    var grid: (Int, Int)?
    /// On the logic board (it scales with the board on the bigger size), not the battery or the case.
    var onBoard: Bool { group != .bat && group != .case }
}

struct BoardPort: Sendable {
    let name: String
    let y: CGFloat
    let height: CGFloat
    var isJack: Bool { name == "Headphones" }
}

/// One lane of air on a fan Mac: in through a side vent, across the battery, through a fan and its fin stack, out the
/// hinge vent. Cubic segments; `near` names the battery cells it crosses (it picks up a little of their heat).
struct AirRoute: Sendable {
    let fan: Int
    let start: CGPoint
    let curves: [(CGPoint, CGPoint, CGPoint)]
    let near: [String]
}

struct BoardLayout: Sendable {
    let kind: BoardKind
    /// The board's outline, as points along it (arcs already broken into short lines). `x` is remapped on the bigger
    /// size so its outer edges stay at the case edge.
    let outline: @Sendable (_ x: (CGFloat) -> CGFloat) -> [CGPoint]
    let bounds: CGRect
    let parts: [BoardPart]
    var trackpad: CGRect?
    var speakers: [CGRect] = []
    var package: CGRect?
    var plate: CGRect?
    var spreader: CGRect?
    var shield: CGRect?
    var fins: [CGRect] = []
    /// The heat pipe: points along it (fin stack to fin stack, dipping over the chip).
    var pipe: [CGPoint] = []
    var pipeWidth: CGFloat = 0
    var antenna: CGRect?
    var connectors: [CGRect] = []
    var screws: [CGPoint] = []
    var portsLeft: [BoardPort] = []
    var portsRight: [BoardPort] = []
    /// Centre and radius of each fan.
    var fans: [(CGPoint, CGFloat)] = []
    var air: [AirRoute] = []
    /// Where the lanes enter the fans (the stream narrows a little to here, then fans out across the fin stack).
    var fanInY: CGFloat = 345

    /// The frame drawn: the whole Mac, with a little room for the port openings and the exhaust.
    static let viewBox = CGRect(x: -24, y: -14, width: 1048, height: 728)
    /// The chassis.
    static let chassis = CGRect(x: 0, y: 0, width: 1000, height: 700)
    /// Bigger size: the same board sits a little smaller in the wider case and the cells grow toward it.
    static let bigScale: CGFloat = 0.93

    var sensorParts: [BoardPart] { parts }
}

// MARK: - Geometry helpers

private func R(_ id: String, _ g: BoardGroup, _ name: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> BoardPart {
    BoardPart(id: id, group: g, name: name, rect: CGRect(x: x, y: y, width: w, height: h))
}

private func rect(_ v: [CGFloat]) -> CGRect { CGRect(x: v[0], y: v[1], width: v[2], height: v[3]) }

private func cells(_ list: [[CGFloat]]) -> [BoardPart] {
    list.enumerated().map { i, c in R("bat\(i)", .bat, "Battery cell \(i + 1)", c[0], c[1], c[2], c[3]) }
}

private let palms: [BoardPart] = [
    BoardPart(id: "palmL", group: .case, name: "Left palm rest", rect: CGRect(x: 185, y: 640, width: 0, height: 0), radius: 13),
    BoardPart(id: "palmR", group: .case, name: "Right palm rest", rect: CGRect(x: 815, y: 640, width: 0, height: 0), radius: 13),
]

/// An arc as short lines, `from` to `to` in degrees (y points down, so 90° is below the centre).
private func arc(_ c: CGPoint, _ r: CGFloat, from a: CGFloat, to b: CGFloat, steps: Int = 24) -> [CGPoint] {
    (1...steps).map { i in
        let t = (a + (b - a) * CGFloat(i) / CGFloat(steps)) * .pi / 180
        return CGPoint(x: c.x + cos(t) * r, y: c.y + sin(t) * r)
    }
}

/// A path written as "H/V" steps from a start point.
private func steps(_ start: CGPoint, _ moves: [(Character, CGFloat)], _ x: (CGFloat) -> CGFloat) -> [CGPoint] {
    var p = CGPoint(x: x(start.x), y: start.y)
    var out = [p]
    for (c, v) in moves {
        p = c == "H" ? CGPoint(x: x(v), y: p.y) : CGPoint(x: p.x, y: v)
        out.append(p)
    }
    return out
}

// MARK: - The layouts

extension BoardLayout {
    /// `chip` decides the M3's missing right Thunderbolt port.
    static func layout(for kind: BoardKind, chip: String? = nil) -> BoardLayout {
        switch kind {
        case .pro: pro
        case .air: air
        case .neo: neo
        case .proOneFan: proOneFan(rightThunderbolt: !(chip?.hasPrefix("Apple M3") ?? false))
        }
    }

    /// MacBook Pro 14″/16″: the board runs along the front of both fans, with a tongue up the middle for the chip and
    /// legs up each side for the ports; the fans sit in its two arches. One flat heat pipe from fin stack to fin stack.
    static let pro: BoardLayout = {
        let parts: [BoardPart] = [
            R("memL", .mem, "Memory", 436, 216, 20, 80), R("memR", .mem, "Memory", 544, 216, 20, 80),
            R("cpuP", .cpu, "Performance cores", 460, 216, 80, 36), R("cpuE", .cpu, "Efficiency cores", 460, 256, 80, 12),
            R("gpu", .gpu, "Graphics", 460, 272, 80, 24),
            R("ssd1", .ssd, "Storage (NAND) 1", 461, 104, 78, 48), R("ssd2", .ssd, "Storage (NAND) 2", 348, 335, 78, 59),
            R("pmu", .pwr, "Power management", 452, 336, 76, 30),
            { var p = R("vrm", .pwr, "Power stages", 548, 336, 113, 50); p.grid = (5, 2); return p }(),
            R("wifi", .rf, "Wi-Fi & Bluetooth", 555, 120, 52, 40),
            R("ioL", .io, "MagSafe port", 30, 46, 44, 42), R("tbL", .tb, "Thunderbolt ports (left)", 30, 104, 44, 90),
            R("jack", .io, "Headphone jack", 30, 204, 44, 26),
            R("ioR", .io, "HDMI", 926, 46, 44, 42), R("tbR", .tb, "Thunderbolt port (right)", 926, 104, 44, 40),
            R("sd", .io, "SD card reader", 926, 156, 44, 86),
        ] + cells([[138, 420, 170, 130], [138, 556, 170, 130], [326, 420, 150, 266], [524, 420, 150, 266],
                   [692, 420, 170, 130], [692, 556, 170, 130]]) + palms

        // Five lanes per fan. Lower intakes reach further in, so the lanes never cross.
        var routes: [AirRoute] = []
        for (i, y) in ([425, 475, 525, 575, 625] as [CGFloat]).enumerated() {
            let k = CGFloat(i)
            let xf = 206 + k * 20, xn = 169 + k * 40, xo = 146 + k * 52
            let curves: [(CGPoint, CGPoint, CGPoint)] = [
                (CGPoint(x: (xf * 0.55).rounded(), y: y), CGPoint(x: xf, y: (y - (y - 345) * 0.45).rounded()), CGPoint(x: xf, y: 345)),
                (CGPoint(x: xf, y: 265), CGPoint(x: xn, y: 205), CGPoint(x: xn, y: 150)),
                (CGPoint(x: xn, y: 125), CGPoint(x: xn, y: 125), CGPoint(x: xn, y: 100)),
                (CGPoint(x: xn, y: 60), CGPoint(x: xo, y: 20), CGPoint(x: xo, y: -30)),
            ]
            let near = y < 550 ? ["bat0"] : ["bat1"]
            routes.append(AirRoute(fan: 0, start: CGPoint(x: -10, y: y), curves: curves, near: near))
            let m = { (p: CGPoint) in CGPoint(x: 1000 - p.x, y: p.y) }
            routes.append(AirRoute(fan: 1, start: CGPoint(x: 1010, y: y), curves: curves.map { (m($0.0), m($0.1), m($0.2)) },
                                   near: y < 550 ? ["bat4"] : ["bat5"]))
        }

        var pipe: [CGPoint] = [CGPoint(x: 150, y: 138), CGPoint(x: 330, y: 138)]
        pipe += cubicPoints(CGPoint(x: 330, y: 138), CGPoint(x: 400, y: 138), CGPoint(x: 420, y: 206), CGPoint(x: 500, y: 206))
        pipe += cubicPoints(CGPoint(x: 500, y: 206), CGPoint(x: 580, y: 206), CGPoint(x: 600, y: 138), CGPoint(x: 670, y: 138))
        pipe.append(CGPoint(x: 850, y: 138))

        var l = BoardLayout(kind: .pro, outline: { x in
            var p = steps(CGPoint(x: 24, y: 40), [("H", 138), ("V", 250)], x)
            p += arc(CGPoint(x: 246, y: 250), 108, from: 180, to: 0)
            p += steps(CGPoint(x: 354, y: 250), [("V", 99), ("H", 643), ("V", 250)], x).dropFirst()
            p += arc(CGPoint(x: 754, y: 250), 108, from: 180, to: 0)
            p += steps(CGPoint(x: 862, y: 250), [("V", 40), ("H", 976), ("V", 409), ("H", 24)], x).dropFirst()
            return p
        }, bounds: CGRect(x: 24, y: 40, width: 952, height: 369), parts: parts)
        l.trackpad = CGRect(x: 320, y: 470, width: 360, height: 215)
        l.speakers = [CGRect(x: 72, y: 420, width: 60, height: 262), CGRect(x: 868, y: 420, width: 60, height: 262)]
        l.package = rect([430, 210, 140, 92])
        l.plate = rect([420, 200, 160, 112])
        l.fins = [rect([153, 100, 192, 26]), rect([655, 100, 192, 26])]
        l.pipe = pipe
        l.pipeWidth = 24
        l.antenna = rect([150, 60, 700, 14])
        l.connectors = [[372, 100, 60, 10], [570, 100, 60, 10], [470, 396, 60, 10], [150, 392, 40, 10], [810, 392, 40, 10]].map(rect)
        l.screws = [[88, 400], [205, 386], [625, 400], [912, 400], [452, 172], [548, 172], [60, 256], [940, 256]].map { CGPoint(x: $0[0], y: $0[1]) }
        l.portsLeft = [BoardPort(name: "MagSafe", y: 50, height: 38), BoardPort(name: "Thunderbolt", y: 110, height: 28),
                       BoardPort(name: "Thunderbolt", y: 160, height: 28), BoardPort(name: "Headphones", y: 210, height: 18)]
        l.portsRight = [BoardPort(name: "HDMI", y: 50, height: 38), BoardPort(name: "Thunderbolt", y: 110, height: 28),
                        BoardPort(name: "SD card", y: 160, height: 77)]
        l.fans = [(CGPoint(x: 246, y: 250), 98), (CGPoint(x: 754, y: 250), 98)]
        l.air = routes
        return l
    }()

    /// MacBook Pro 14″ with a base M3/M4/M5: one fan on the Mac's left, MagSafe side; the logic board runs on across where
    /// the Pro and Max models have their right fan; one heat pipe from the chip to the left fin stack. Comes from iFixit's
    /// M3 fan guide whose photos are taken from underneath and so mirrored (its step 36 puts the left speaker's connector
    /// on the right of the board). The M3 has no right Thunderbolt port.
    static func proOneFan(rightThunderbolt: Bool) -> BoardLayout {
        let parts = pro.parts.map { p in
            if p.id == "ssd1" { return R("ssd1", .ssd, "Storage (NAND) 1", 690, 130, 78, 56) }
            if p.id == "ssd2" { return R("ssd2", .ssd, "Storage (NAND) 2", 782, 130, 78, 56) }
            return p
        }.filter { rightThunderbolt || $0.id != "tbR" }
        var l = BoardLayout(
            kind: .proOneFan,
            outline: { x in
                var p = steps(CGPoint(x: 24, y: 40), [("H", 138), ("V", 250)], x)
                p += arc(CGPoint(x: 246, y: 250), 108, from: 180, to: 0)
                p += steps(CGPoint(x: 354, y: 250), [("V", 99), ("H", 862), ("V", 40), ("H", 976), ("V", 409), ("H", 24)], x).dropFirst()
                return p
            },
            bounds: pro.bounds,
            parts: parts
        )
        l.trackpad = pro.trackpad
        l.speakers = pro.speakers
        l.package = pro.package
        l.plate = pro.plate
        l.pipeWidth = pro.pipeWidth
        l.antenna = pro.antenna
        l.screws = pro.screws
        l.portsLeft = pro.portsLeft
        l.fanInY = pro.fanInY
        l.air = pro.air.filter { $0.fan == 0 }
        l.fins = [rect([153, 100, 192, 26])]
        l.fans = [(CGPoint(x: 246, y: 250), 98)]
        l.pipe = [CGPoint(x: 150, y: 138), CGPoint(x: 330, y: 138)] + cubicPoints(CGPoint(x: 330, y: 138), CGPoint(x: 400, y: 138), CGPoint(x: 420, y: 206), CGPoint(x: 500, y: 206))
        l.connectors = pro.connectors.filter { $0.origin.x != 570 || $0.origin.y != 100 }
        l.portsRight = pro.portsRight.filter { rightThunderbolt || $0.name != "Thunderbolt" }
        return l
    }

    /// MacBook Air 13″/15″ (from the X-ray of the 15″): the board along the hinge under one spreader, the chip just left
    /// of centre, power toward the ports, speakers in slots at the hinge.
    static let air: BoardLayout = {
        let parts: [BoardPart] = [
            R("mem", .mem, "Memory", 424, 134, 52, 20), R("mem2", .mem, "Memory", 480, 134, 52, 20),
            R("cpuP", .cpu, "Performance cores", 424, 158, 52, 32), R("cpuE", .cpu, "Efficiency cores", 424, 194, 52, 20),
            R("gpu", .gpu, "Graphics", 480, 158, 52, 56),
            R("ssd1", .ssd, "Storage (NAND)", 556, 140, 62, 60), R("wifi", .rf, "Wi-Fi & Bluetooth", 846, 96, 46, 36),
            R("pmu", .pwr, "Power management", 632, 150, 50, 44),
            { var p = R("vrm", .pwr, "Power stages", 262, 140, 96, 72); p.grid = (3, 2); return p }(),
            R("ioL", .io, "MagSafe port", 14, 46, 40, 46), R("usbL", .io, "USB-C ports", 14, 104, 40, 90),
            R("jack", .io, "Headphone jack", 946, 44, 40, 30), R("usbc", .tb, "USB-C controllers", 100, 104, 40, 84),
        ] + cells([[40, 250, 455, 170], [505, 250, 455, 170], [40, 432, 300, 248], [660, 432, 300, 248]]) + palms
        var l = BoardLayout(kind: .air, outline: { x in
            steps(CGPoint(x: 81, y: 91), [("H", 360), ("V", 73), ("H", 658), ("V", 82), ("H", 901), ("V", 227), ("H", 81)], x)
        }, bounds: CGRect(x: 81, y: 73, width: 820, height: 154), parts: parts)
        l.trackpad = CGRect(x: 355, y: 470, width: 290, height: 215)
        l.speakers = [CGRect(x: 100, y: 18, width: 130, height: 46), CGRect(x: 770, y: 18, width: 130, height: 46)]
        l.package = rect([418, 128, 120, 92])
        l.spreader = rect([360, 92, 300, 140])
        l.connectors = [[380, 80, 60, 10], [470, 80, 60, 10], [480, 214, 50, 10], [700, 92, 44, 10]].map(rect)
        l.screws = [[94, 86], [888, 86], [94, 214], [888, 214], [650, 106]].map { CGPoint(x: $0[0], y: $0[1]) }
        l.portsLeft = [BoardPort(name: "MagSafe", y: 50, height: 38), BoardPort(name: "USB-C", y: 110, height: 28),
                       BoardPort(name: "USB-C", y: 160, height: 28)]
        l.portsRight = [BoardPort(name: "Headphones", y: 50, height: 18)]
        return l
    }()

    /// MacBook Neo: a long thin board along the hinge, everything under one shield; ports on the left.
    static let neo: BoardLayout = {
        let parts: [BoardPart] = [
            R("cpuP", .cpu, "Performance cores", 390, 38, 32, 54), R("cpuE", .cpu, "Efficiency cores", 390, 96, 32, 24),
            R("gpu", .gpu, "Graphics", 426, 38, 30, 82),
            R("pmu", .pwr, "Power management", 480, 62, 44, 48), R("chg", .pwr, "Battery charger", 554, 36, 37, 34),
            R("ssd1", .ssd, "Storage (NAND)", 691, 44, 72, 50), R("usbL", .io, "USB-C ports", 14, 46, 40, 86),
            R("jack", .io, "Headphone jack", 14, 144, 40, 30), R("ioL", .tb, "USB-C controllers", 175, 62, 40, 74),
            R("wifi", .rf, "Wi-Fi & Bluetooth", 820, 52, 60, 46),
        ] + cells([[50, 168, 446, 268], [504, 168, 446, 268]]) + palms
        var l = BoardLayout(kind: .neo, outline: { x in
            steps(CGPoint(x: 60, y: 33), [("H", 234), ("V", 25), ("H", 605), ("V", 33), ("H", 940), ("V", 136), ("H", 605),
                                          ("V", 142), ("H", 234), ("V", 136), ("H", 60)], x)
        }, bounds: CGRect(x: 60, y: 25, width: 880, height: 117), parts: parts)
        l.trackpad = CGRect(x: 322, y: 468, width: 356, height: 214)
        l.speakers = [CGRect(x: 40, y: 470, width: 262, height: 210), CGRect(x: 698, y: 470, width: 262, height: 210)]
        l.package = rect([384, 32, 78, 94])
        l.shield = rect([240, 29, 360, 109])
        l.screws = [[72, 46], [928, 46], [72, 122], [928, 122]].map { CGPoint(x: $0[0], y: $0[1]) }
        l.connectors = [[630, 110, 60, 10], [110, 60, 40, 10]].map(rect)
        l.portsLeft = [BoardPort(name: "USB-C", y: 50, height: 28), BoardPort(name: "USB-C", y: 100, height: 28),
                       BoardPort(name: "Headphones", y: 150, height: 18)]
        return l
    }()
}

/// Points along a cubic, without its start.
func cubicPoints(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, steps n: Int = 24) -> [CGPoint] {
    (1...n).map { i in
        let t = CGFloat(i) / CGFloat(n), u = 1 - t
        let x = u * u * u * a.x + 3 * u * u * t * b.x + 3 * u * t * t * c.x + t * t * t * d.x
        let y = u * u * u * a.y + 3 * u * u * t * b.y + 3 * u * t * t * c.y + t * t * t * d.y
        return CGPoint(x: x, y: y)
    }
}

// MARK: - The bigger size

/// On the 16″ Pro and the 15″ Air the board scales down a little in the wider case, its outer edges and the port parts
/// stay at the case edge, the port openings scale, and the battery cells grow deeper toward the board.
struct BoardGeometry: Sendable {
    let layout: BoardLayout
    let big: Bool
    var k: CGFloat { big ? BoardLayout.bigScale : 1 }

    /// The board layer's transform (about the centre line).
    var boardTransform: CGAffineTransform {
        big ? CGAffineTransform(translationX: 500, y: 0).scaledBy(x: k, y: k).translatedBy(x: -500, y: 0) : .identity
    }

    /// Undoes the board scale for an x at the case edge, so it lands back there.
    func edgeX(_ x: CGFloat) -> CGFloat { big && (x < 100 || x > 900) ? 500 + (x - 500) / k : x }

    var outline: [CGPoint] { layout.outline(edgeX) }

    /// A part where it's drawn (board parts before the board transform; cells and dots in the case's frame).
    func frame(_ p: BoardPart) -> CGRect {
        guard big, p.radius == nil else { return p.rect }
        if p.group == .bat {
            let cs = layout.parts.filter { $0.group == .bat }
            let top = cs.map(\.rect.minY).min() ?? 0, bottom = cs.map(\.rect.maxY).max() ?? 0
            let d = layout.bounds.maxY * (1 - k)
            let f = (bottom - (top - d)) / (bottom - top)
            return CGRect(x: p.rect.minX, y: bottom - (bottom - p.rect.minY) * f, width: p.rect.width, height: p.rect.height * f)
        }
        if p.rect.minX < 100 { return CGRect(x: 500 + (p.rect.minX - 500) / k, y: p.rect.minY, width: p.rect.width, height: p.rect.height) }
        if p.rect.maxX > 900 { return CGRect(x: 500 + (p.rect.maxX - 500) / k - p.rect.width, y: p.rect.minY, width: p.rect.width, height: p.rect.height) }
        return p.rect
    }

    /// A part's frame in the case's frame (board transform applied): for hit testing and glows.
    func caseFrame(_ p: BoardPart) -> CGRect {
        let f = frame(p)
        return p.onBoard && p.radius == nil ? f.applying(boardTransform) : f
    }
}

// MARK: - Which Mac this is

enum BoardDetect {
    /// The drawing for this Mac, or nil for one without a layout (Intel, desktops, the 13″ MacBook Pro with M1/M2).
    static func kind(chip: String?, fanCount: Int, hasBattery: Bool = laptop) -> BoardKind? {
        guard hasBattery, let chip, chip.hasPrefix("Apple") else { return nil }
        if chip.hasPrefix("Apple A") { return fanCount == 0 ? .neo : nil }
        switch fanCount {
        case 0: return .air
        case 1: return chip == "Apple M1" || chip == "Apple M2" ? nil : .proOneFan
        case 2: return .pro
        default: return nil
        }
    }

    /// The 16″ Pro and the 15″ Air: told apart by the built-in display's width (about 312 mm on a 14″ and 300 mm on a
    /// 13″, 355 mm on a 16″ and 340 mm on a 15″). Remembered, for when the lid is closed.
    static func isBig() -> Bool {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        if CGGetOnlineDisplayList(16, &ids, &count) == .success {
            for id in ids.prefix(Int(count)) where CGDisplayIsBuiltin(id) != 0 {
                let mm = CGDisplayScreenSize(id).width
                if mm > 100 {
                    let big = mm > 325
                    UserDefaults.standard.set(big, forKey: "boardHeatBig")
                    return big
                }
            }
        }
        return UserDefaults.standard.bool(forKey: "boardHeatBig")
    }

    /// Read once: neither can change while the app runs.
    static let laptop = hasInternalBattery()
    static let big = isBig()

    static func hasInternalBattery() -> Bool {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        defer { if s != 0 { IOObjectRelease(s) } }
        return s != 0
    }
}

// MARK: - Which sensor is which part

/// Read off an M4 Pro (Mac16,8) on 2026-12-03, idle and under a CPU load (RESEARCH.md "Board heat map sensors"). Other
/// Apple silicon MacBooks use the same prefixes; a part whose keys this Mac doesn't have stays grey and shows only its
/// name. Memory and the ports have no sensor of their own anywhere, so they're always grey.
enum BoardSensors {
    /// Reading name → the SMC keys averaged for it. Battery keys are kept one by one ("TB0T"…) for the cells.
    static func keys(from all: [String]) -> [String: [String]] {
        let has = Set(all)
        var out: [String: [String]] = [
            "cpuP": all.filter { $0.hasPrefix("Tp") },
            "cpuE": all.filter { $0.hasPrefix("Te") },
            "gpu": all.filter { $0.hasPrefix("Tg") },
            "ssd": ["TH0x"].filter(has.contains),
            "pmu": all.filter { $0.hasPrefix("TPD") },
            "vrm": ["TVD0", "TVV0"].filter(has.contains),
            "wifi": ["TW0P"].filter(has.contains),
            "palmL": ["TaLT", "TaLW"].filter(has.contains),
            "palmR": ["TaRT", "TaRW"].filter(has.contains),
        ]
        for k in batteryKeys(all) { out[k] = [k] }
        return out.filter { !$0.value.isEmpty }
    }

    /// `TB0T`, `TB1T`, `TB2T`…: one per battery sensor.
    static func batteryKeys(_ all: [String]) -> [String] {
        all.filter { $0.count == 4 && $0.hasPrefix("TB") && $0.hasSuffix("T") }.sorted()
    }

    static func readings(_ keys: [String: [String]], _ v: [String: Double]) -> [String: Double] {
        keys.compactMapValues { ThermalReader.mean($0, v) }
    }

    /// A part's temperature from a reading: the NAND parts share the one storage sensor, and the cells share the battery
    /// sensors in order (three sensors for six cells on a Pro: a pair each).
    static func temperature(of part: BoardPart, in layout: BoardLayout, _ r: [String: Double]) -> Double? {
        switch part.group {
        case .ssd: return r["ssd"]
        case .bat:
            let bats = r.keys.filter { $0.hasPrefix("TB") }.sorted()
            let cells = layout.parts.filter { $0.group == .bat }
            guard !bats.isEmpty, let i = cells.firstIndex(where: { $0.id == part.id }) else { return nil }
            return r[bats[min(bats.count - 1, i * bats.count / max(cells.count, 1))]]
        default: return r[part.id]
        }
    }
}
