import SwiftUI

/// Reveal (2.0 motion engine, owner 2026-12-02): how island content appears as the notch opens. Content doesn't wait for
/// a timer; each piece arrives when the shape has made room for it, measured each frame against where the shape will
/// be a moment from now (`IslandAnimator.lookahead`). The order follows the shape by itself: what's nearest the notch
/// gets room first, and an opening that is interrupted or slowed keeps the order right. Mock-up:
/// https://claude.ai/artifact/PbgG2whT9xg513HgdNwhgE
///
/// Leaving is the other half and stays a transition: everything leaves together on Exit, drawing in toward the notch
/// (`AnyTransition.revealing`), so no edge passes through it.
enum RevealRole: Sendable {
    /// Exists on both sides of a change and moves there instead of fading (quick info's pieces, the cover).
    case anchor
    /// The main content: arrives as soon as it fits.
    case primary
    /// Supporting rows and tiles: a little more room first.
    case secondary
    /// Footers, sliders, hints: the most room, so they come last.
    case detail

    /// Points of clearance the shape must leave around the piece before it arrives.
    var need: CGFloat {
        switch self {
        case .anchor: 2
        case .primary: 3
        case .secondary: 8
        case .detail: 14
        }
    }
}

enum Reveal {
    /// The island's coordinate space: the panel, with the shape centred at the top.
    static let space = "islet.island"

    /// How much room `m` leaves around `slot` (points; below zero, an edge cuts through it). `slot` is in the island's
    /// space, whose width is `spaceWidth` (the shape is centred in it).
    static func room(_ m: IslandMetrics, slot: CGRect, spaceWidth: CGFloat) -> CGFloat {
        let cx = spaceWidth / 2
        let top = slot.minY - m.y, bottom = slot.maxY - m.y
        let reach = max(abs(slot.minX - cx), abs(slot.maxX - cx))
        let bodyWidth = max(m.bw, m.sw), sh = m.sh, end = m.sh + max(m.bh, 0)
        var r: Double
        if bottom <= sh + 0.5 {
            r = min(m.sw / 2 - reach, sh - bottom)
        } else {
            let half = top < sh ? min(m.sw, bodyWidth) / 2 : bodyWidth / 2
            r = min(half - reach, end - bottom)
        }
        // The bottom corners are round: a piece tucked into one needs the curve to clear it too.
        let br = min(max(m.br, 0), bodyWidth / 2, max(m.bh, 0) + sh)
        if bottom > sh && br > 0 {
            let ccx = bodyWidth / 2 - br, ccy = end - br
            if reach > ccx && bottom > ccy { r = min(r, br - hypot(reach - ccx, bottom - ccy)) }
        }
        return CGFloat(r)
    }

    /// Whether a piece with this role fits. `band` limits the check to the piece's top band (a whole page arriving
    /// with the body still opening below it, as its pieces are clipped by the shape anyway).
    static func fits(_ m: IslandMetrics, frame: CGRect, role: RevealRole, band: CGFloat?, spaceWidth: CGFloat) -> Bool {
        var slot = frame
        if let band, slot.height > band { slot.size.height = band }
        return room(m, slot: slot, spaceWidth: spaceWidth) >= role.need
    }
}

extension EnvironmentValues {
    /// The island's animator while content is inside the island; elsewhere content shows at once.
    @Entry var isletAnimator: IslandAnimator? = nil
    /// The island space's width (the panel's).
    @Entry var isletSpaceWidth: CGFloat = 0
}

extension View {
    /// Arrives when the island has room for it (see `Reveal`). Outside the island it simply shows.
    func reveal(_ role: RevealRole = .primary, band: CGFloat? = nil, enabled: Bool = true) -> some View {
        modifier(RevealModifier(role: role, band: band, enabled: enabled))
    }
}

extension AnyTransition {
    /// For content that reveals itself (`.reveal`): no insertion of its own; leaving, it draws in toward the notch on
    /// Exit (`exitScale` 0.82 for wings pulling in past it).
    static func revealing(exitScale: CGFloat = 0.85, reduceMotion: Bool = false) -> AnyTransition {
        .asymmetric(insertion: .identity, removal: .dematerialize(exitScale: exitScale, reduceMotion: reduceMotion))
    }
}

private struct RevealModifier: ViewModifier {
    let role: RevealRole
    let band: CGFloat?
    let enabled: Bool
    @Environment(\.isletAnimator) private var animator
    @Environment(\.isletSpaceWidth) private var spaceWidth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var frame: CGRect = .null

    private var waiting: Bool { enabled && animator != nil && !shown }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Reveal.space)) } action: { frame = $0 }
            .modifier(Materialized(hidden: waiting, reduceMotion: reduceMotion))
            .background {
                if waiting, let animator, !frame.isNull {
                    RevealWatch(animator: animator, frame: frame, role: role, band: band, spaceWidth: spaceWidth) { arrive() }
                }
            }
            // Only an arrival waits: a piece that mounted without waiting (outside the island, or turned off) stays shown
            // whatever changes later.
            .onAppear { if !waiting { shown = true } }
            // A piece that never fits (laid out wider than the shape it's in) still arrives, a beat later.
            .task(id: waiting) {
                guard waiting else { return }
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                arrive()
            }
    }

    private func arrive() {
        guard !shown else { return }
        withAnimation(IsletMotion.animation(.bouncy, reduceMotion: reduceMotion)) { shown = true }
    }
}

/// Reads the shape's lookahead each frame while its piece waits, and calls `arrive` once it fits. It's only in the view
/// tree while waiting, so a shown piece costs nothing per frame.
private struct RevealWatch: View {
    let animator: IslandAnimator
    let frame: CGRect
    let role: RevealRole
    let band: CGFloat?
    let spaceWidth: CGFloat
    let arrive: () -> Void

    var body: some View {
        let fits = Reveal.fits(animator.lookahead, frame: frame, role: role, band: band, spaceWidth: spaceWidth)
        Color.clear
            .allowsHitTesting(false)
            .onChange(of: fits, initial: true) { _, now in if now { arrive() } }
    }
}

/// Materialize's look as a state (DESIGN.md "Materialize"): hidden is 90% with a light blur and no opacity.
private struct Materialized: ViewModifier {
    let hidden: Bool
    let reduceMotion: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(hidden && !reduceMotion ? 0.9 : 1, anchor: .top)
            .blur(radius: hidden && !reduceMotion ? 6 : 0)
            .opacity(hidden ? 0 : 1)
    }
}
