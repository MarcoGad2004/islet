import SwiftUI

/// Charger ears (2.0, owner 2026-12-11, option A "Slide" picked 12-12): when a charger goes in, the battery and the
/// percentage slide out from under the notch with its edges as the wings open, and slide back under as they close,
/// instead of materializing in place. Mock-up: https://claude.ai/artifact/3kPtrnZYz2sazTiGouVydT
///
/// Each ear follows the shape's own width every frame (`IslandAnimator.metrics`), so it can't drift from the edge,
/// overshoot included, and is clipped to its wing beside the notch, so under the notch it's hidden on any display.
/// (The first build moved them with a transition that drew the content three times through masks; on the owner's Mac
/// the ears came out blank, so this follows the shape directly instead.)
enum EarSlide {
    /// How far in (points) an ear is while the shape is `sw` wide and its wings rest at `restWidth`.
    static func tucked(sw: CGFloat, restWidth: CGFloat, wing: CGFloat) -> CGFloat {
        min(max((restWidth - sw) / 2, 0), wing)
    }
}

extension AnyTransition {
    /// Leaving, the charger's wings stay as they are while the shape closes over them (the ears slide in with it, see
    /// `EarSlide`); then they go. A transition that changes nothing, held for as long as the close takes.
    static func earsLinger(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion { return .opacity.animation(.easeOut(duration: 0.2)) }
        return .asymmetric(insertion: .identity,
                           removal: .modifier(active: Linger(t: 1), identity: Linger(t: 0)).animation(.linear(duration: 0.45)))
    }
}

/// Animates nothing visible: it only keeps a leaving view on screen for the length of its animation.
private struct Linger: ViewModifier, Animatable {
    var t: Double
    nonisolated var animatableData: Double {
        get { t }
        set { t = newValue }
    }
    func body(content: Content) -> some View { content }
}
