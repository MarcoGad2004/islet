import SwiftUI

/// Charger ears (2.0, owner 2026-12-11): when a charger goes in, the battery and the percentage come out from under the
/// notch with its edge as the wings open, and go back under it as they close, instead of materializing in place.
/// Mock-up: https://claude.ai/artifact/3kPtrnZYz2sazTiGouVydT
///
/// Each ear travels one wing's width on the same spring the shape's width uses (IslandAnimator `widthGrow` opening,
/// `widthShrink` closing), so it keeps pace with the edge both ways, overshoot included. It is drawn only outside the
/// camera housing, so under the notch it's hidden on any display.
enum EarTravel {
    /// Upright, sliding out from under the edge.
    case slide
    /// Turning like a wheel rolling off the edge (an ear's travel over this radius, in radians).
    case roll
    /// Hinged at the notch's edge, swinging out to face you as it clears it.
    case turn

    /// The one the app uses (owner's pick from the mock-up).
    static let current: EarTravel = .slide
    /// Rolling radius in points: about the ears' own half height, so they turn as a wheel of their size would.
    static let rollRadius: CGFloat = 9
}

extension AnyTransition {
    /// The wings' two ears coming out from under the notch and going back under it (see `EarTravel`). `wing` is one
    /// wing's width, `barHeight` the bar's (the notch's) height: below it (the hovered charger line) nothing travels.
    static func earsRoll(wing: CGFloat, barHeight: CGFloat, reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity.animation(.easeOut(duration: 0.2)) }
        let tucked = AnyTransition.modifier(active: EarsRoll(tucked: 1, wing: wing, barHeight: barHeight),
                                            identity: EarsRoll(tucked: 0, wing: wing, barHeight: barHeight))
        return .asymmetric(insertion: tucked.animation(.spring(response: 0.46, dampingFraction: 0.72)),
                           removal: tucked.animation(.spring(response: 0.34, dampingFraction: 0.94)))
    }
}

/// Draws the wings content as three pieces: each ear in its own slot, moved in toward the notch by `tucked` of a wing's
/// width, and the part below the bar unmoved. A transition can only move the view it's given as a whole, and the
/// ears go opposite ways, so each piece is the whole content masked to its slot.
private struct EarsRoll: ViewModifier, Animatable {
    /// 1: under the notch; 0: in place.
    var tucked: Double
    let wing: CGFloat
    let barHeight: CGFloat

    nonisolated var animatableData: Double {
        get { tucked }
        set { tucked = newValue }
    }

    func body(content: Content) -> some View {
        let d = CGFloat(tucked) * wing
        ZStack(alignment: .top) {
            ear(content, side: -1, d: d)
            ear(content, side: 1, d: d)
            content.mask { EarSlot(part: .below, wing: wing, barHeight: barHeight).fill(Color.black) }
        }
    }

    /// `side` -1 is the left ear, 1 the right; `d` how far in it is.
    private func ear(_ content: Content, side: CGFloat, d: CGFloat) -> some View {
        let wing = wing, bar = barHeight
        return content
            .visualEffect { v, proxy in
                // About the ear's own centre (the middle of its wing).
                let size = proxy.size
                let cx = side < 0 ? wing / 2 : size.width - wing / 2
                let anchor = UnitPoint(x: size.width > 0 ? cx / size.width : 0.5, y: size.height > 0 ? bar / 2 / size.height : 0)
                // Turning: hinged at the ear's side nearest the notch, it swings out to face you as it clears the edge.
                let e = min(max(d / max(wing * 0.55, 1), 0), 1), turn = e * e * (3 - 2 * e) * .pi / 2 * 0.94
                let hinge = UnitPoint(x: size.width > 0 ? (cx - side * 13) / size.width : 0.5, y: anchor.y)
                return v
                    // Rolling in toward the notch turns it the way a wheel would turn going that way.
                    .rotationEffect(.radians(EarTravel.current == .roll ? Double(-side * d / EarTravel.rollRadius) : 0), anchor: anchor)
                    .scaleEffect(x: EarTravel.current == .turn ? cos(turn) : 1, y: EarTravel.current == .turn ? 1 - 0.12 * sin(turn) : 1,
                                 anchor: hinge)
                    .opacity(EarTravel.current == .turn ? 1 - 0.6 * sin(turn) : 1)
            }
            .offset(x: -side * d)
            .mask { EarSlot(part: side < 0 ? .left : .right, wing: wing, barHeight: barHeight).fill(Color.black) }
    }
}

/// A piece of the wings content's frame: an ear's slot beside the notch, or everything below the bar.
private struct EarSlot: Shape {
    enum Part { case left, right, below }
    let part: Part
    let wing: CGFloat
    let barHeight: CGFloat

    func path(in rect: CGRect) -> Path {
        switch part {
        case .left: Path(CGRect(x: rect.minX, y: rect.minY, width: wing, height: barHeight))
        case .right: Path(CGRect(x: rect.maxX - wing, y: rect.minY, width: wing, height: barHeight))
        case .below: Path(CGRect(x: rect.minX, y: rect.minY + barHeight, width: rect.width, height: max(rect.height - barHeight, 0)))
        }
    }
}
