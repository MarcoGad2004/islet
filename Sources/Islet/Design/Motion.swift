import SwiftUI

/// The six springs every animation in the app uses (docs/DESIGN.md "Design language", "Motion"). All are springs, so an
/// interrupted motion keeps its speed and turns around instead of restarting. Things arrive with a little bounce and
/// leave quickly without one. With Reduce Motion, use `IsletMotion.animation(_:reduceMotion:)`, which turns each into a
/// short cross-fade.
enum IsletSpring: CaseIterable, Sendable {
    /// Presses, hover, toggles, sliders, selection.
    case snappy
    /// Content arriving, icon pops, badges, cards.
    case bouncy
    /// The island bubbling out sideways into the wings.
    case island
    /// The chin: the body drops and widens together in one glide.
    case drop
    /// Page changes, resizing, the close into the notch.
    case smooth
    /// Anything leaving. Quick and clean, never bounces.
    case exit
    /// Something swelling under the pointer (the song's timeline thickening as the pointer nears).
    case swell
    /// Shared elements flying between Controls and a page (a title, an icon, a slider), and the quick peek's pieces.
    case glide

    /// SwiftUI's terms: response is the period in seconds, damping 1 means no overshoot.
    var response: Double {
        switch self {
        case .snappy: 0.26
        case .bouncy: 0.40
        case .island: 0.46
        case .drop: 0.38
        case .smooth: 0.38
        case .exit: 0.20
        case .swell: 0.32
        case .glide: 0.50
        }
    }

    var damping: Double {
        switch self {
        case .snappy: 0.86
        case .bouncy: 0.66
        case .island: 0.60
        case .drop: 0.86
        case .smooth: 1.0
        case .exit: 1.0
        case .swell: 0.52
        case .glide: 0.82
        }
    }

    var animation: Animation { .spring(response: response, dampingFraction: damping) }
}

enum IsletMotion {
    /// The spring, or a 0.2 s cross-fade with Reduce Motion.
    static func animation(_ spring: IsletSpring, reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeOut(duration: 0.2) : spring.animation
    }

    /// Release after a press: back past full size for a beat.
    static let release = Animation.spring(response: 0.34, dampingFraction: 0.5)
    /// A symbol popping in (a pause glyph, a toggle's icon).
    static let pop = Animation.spring(response: 0.36, dampingFraction: 0.5)

    /// When island content starts arriving after the shape starts moving: while it's still opening, not after.
    static let contentDelayWings = 0.10
    static let contentDelayBody = 0.14
    /// Between pieces arriving one after another (left to right, top to bottom).
    static let stagger = 0.03
}

// MARK: - Materialize

/// Content arriving like the iPhone's Dynamic Island: from 90% size with a light blur that clears, on Bouncy.
private struct MaterializeModifier: ViewModifier {
    let active: Bool
    let anchor: UnitPoint
    func body(content: Content) -> some View {
        content
            .scaleEffect(active ? 0.9 : 1, anchor: anchor)
            .blur(radius: active ? 6 : 0)
            .opacity(active ? 0 : 1)
    }
}

/// Leaving: down to 85% with a little blur, on Exit.
private struct DematerializeModifier: ViewModifier {
    let active: Bool
    let anchor: UnitPoint
    let scale: CGFloat
    func body(content: Content) -> some View {
        content
            .scaleEffect(active ? scale : 1, anchor: anchor)
            .blur(radius: active ? 4 : 0)
            .opacity(active ? 0 : 1)
    }
}

extension AnyTransition {
    /// Island content in and out (DESIGN.md "Materialize"). `delay` holds the arrival until the shape is about half
    /// way out; `exitScale` is how far it draws in as it leaves (0.82 for wings drawing in toward the notch).
    static func materialize(delay: Double = 0, anchor: UnitPoint = .center, exitScale: CGFloat = 0.85,
                            reduceMotion: Bool = false) -> AnyTransition {
        if reduceMotion {
            return .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(delay)),
                               removal: .opacity.animation(.easeOut(duration: 0.12)))
        }
        return .asymmetric(
            insertion: .modifier(active: MaterializeModifier(active: true, anchor: anchor),
                                 identity: MaterializeModifier(active: false, anchor: anchor))
                .animation(IsletSpring.bouncy.animation.delay(delay)),
            removal: .modifier(active: DematerializeModifier(active: true, anchor: anchor, scale: exitScale),
                               identity: DematerializeModifier(active: false, anchor: anchor, scale: exitScale))
                .animation(IsletSpring.exit.animation))
    }
}

extension AnyTransition {
    /// Leaving only: down to `exitScale` with a little blur, on Exit (a quick fade with Reduce Motion).
    static func dematerialize(anchor: UnitPoint = .center, exitScale: CGFloat = 0.85, reduceMotion: Bool = false) -> AnyTransition {
        if reduceMotion { return .opacity.animation(.easeOut(duration: 0.12)) }
        return .modifier(active: DematerializeModifier(active: true, anchor: anchor, scale: exitScale),
                         identity: DematerializeModifier(active: false, anchor: anchor, scale: exitScale))
            .animation(IsletSpring.exit.animation)
    }
}

extension View {
    /// One piece of island content arriving `index` places after the first (30 ms apart).
    func materializes(_ index: Int = 0, after delay: Double, anchor: UnitPoint = .center,
                      reduceMotion: Bool = false) -> some View {
        transition(.materialize(delay: delay + Double(index) * IsletMotion.stagger, anchor: anchor,
                                reduceMotion: reduceMotion))
    }
}

// MARK: - Press

/// Everything clickable: lightens under the pointer, presses in to 96% on Snappy and springs back past full size when
/// released. `shape` is the area that lightens; pass `fill: false` for buttons that draw their own background.
struct IsletPressStyle<S: Shape>: ButtonStyle {
    var shape: S
    var scale: CGFloat = 0.96
    var veil = true

    func makeBody(configuration: Configuration) -> some View {
        IsletPressBody(configuration: configuration, shape: shape, scale: scale, veil: veil)
    }
}

extension ButtonStyle where Self == IsletPressStyle<Rectangle> {
    /// A plain button that presses in and springs back, with no hover veil (it draws its own hover, if any).
    static var isletPress: IsletPressStyle<Rectangle> { IsletPressStyle(shape: Rectangle(), veil: false) }
}

/// The veil's shape is also the hit area; without a veil the label's own shape is.
private struct HitShape<S: Shape>: ViewModifier {
    let shape: S
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.contentShape(shape) } else { content }
    }
}

private struct IsletPressBody<S: Shape>: View {
    let configuration: ButtonStyleConfiguration
    let shape: S
    let scale: CGFloat
    let veil: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pressed = configuration.isPressed
        configuration.label
            .overlay {
                if veil {
                    shape.fill(Color.white.opacity(pressed ? 0.10 : hovering && enabled ? 0.05 : 0))
                        .allowsHitTesting(false)
                }
            }
            .modifier(HitShape(shape: shape, on: veil))
            .scaleEffect(pressed && !reduceMotion ? scale : 1)
            .animation(pressed ? IsletSpring.snappy.animation : IsletMotion.release, value: pressed)
            .onHover { over in withAnimation(IsletSpring.snappy.animation) { hovering = over } }
    }
}

// MARK: - Symbol hover and press

/// What a symbol does once when its control is pressed (2.0: the SF Symbol effect plays after the press).
enum IsletSymbolEffect: Sendable {
    case bounce, wiggle, pulse, variableColor, none
}

/// A round or tile control whose SF Symbol reacts: under the pointer the fill steps up and the symbol grows to 108%;
/// pressed, the control goes to 96%, and on release the symbol plays its effect once. Rejected in review: any light
/// that follows the pointer (not OEM+).
struct IsletSymbolPress<S: Shape>: ButtonStyle {
    var shape: S
    var effect: IsletSymbolEffect = .bounce

    func makeBody(configuration: Configuration) -> some View {
        IsletSymbolPressBody(configuration: configuration, shape: shape, effect: effect)
    }
}

/// Lets a label find out whether its control is under the pointer (`isletHovering`), to grow its symbol.
private struct IsletHoveringKey: EnvironmentKey { static let defaultValue = false }
/// Counts releases, so a symbol can run its effect once per press (`.symbolEffect(.bounce, value:)`).
private struct IsletReleasesKey: EnvironmentKey { static let defaultValue = 0 }
private struct IsletSymbolEffectKey: EnvironmentKey { static let defaultValue = IsletSymbolEffect.none }

extension EnvironmentValues {
    var isletHovering: Bool {
        get { self[IsletHoveringKey.self] }
        set { self[IsletHoveringKey.self] = newValue }
    }
    var isletReleases: Int {
        get { self[IsletReleasesKey.self] }
        set { self[IsletReleasesKey.self] = newValue }
    }
    var isletSymbolEffect: IsletSymbolEffect {
        get { self[IsletSymbolEffectKey.self] }
        set { self[IsletSymbolEffectKey.self] = newValue }
    }
}

private struct IsletSymbolPressBody<S: Shape>: View {
    let configuration: ButtonStyleConfiguration
    let shape: S
    let effect: IsletSymbolEffect
    @State private var hovering = false
    @State private var releases = 0
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pressed = configuration.isPressed
        configuration.label
            .environment(\.isletHovering, hovering && enabled)
            .environment(\.isletReleases, releases)
            .environment(\.isletSymbolEffect, reduceMotion ? .none : effect)
            .overlay {
                shape.fill(Color.white.opacity(pressed ? 0.10 : hovering && enabled ? 0.05 : 0)).allowsHitTesting(false)
            }
            .contentShape(shape)
            .scaleEffect(pressed && !reduceMotion ? 0.96 : 1)
            .animation(pressed ? IsletSpring.snappy.animation : IsletMotion.release, value: pressed)
            .onHover { over in withAnimation(IsletSpring.snappy.animation) { hovering = over } }
            .onChange(of: pressed) { _, now in if !now { releases += 1 } }
    }
}

/// The symbol inside an `IsletSymbolPress` control: 108% under the pointer, its effect once per release.
struct IsletSymbol: View {
    let name: String
    var size: CGFloat = 13
    var weight: Font.Weight = .semibold
    @Environment(\.isletHovering) private var hovering
    @Environment(\.isletReleases) private var releases
    @Environment(\.isletSymbolEffect) private var effect

    var body: some View {
        let image = Image(systemName: name).font(.system(size: size, weight: weight))
            .scaleEffect(hovering ? 1.08 : 1)
            .animation(IsletSpring.snappy.animation, value: hovering)
        switch effect {
        case .bounce: image.symbolEffect(.bounce, value: releases)
        case .pulse: image.symbolEffect(.pulse, value: releases)
        case .variableColor: image.symbolEffect(.variableColor.iterative, value: releases)
        case .wiggle: image.modifier(IsletWiggle(trigger: releases))
        case .none: image
        }
    }
}

/// macOS 14 has no `.wiggle` symbol effect (it arrived in 15): a short rock on Bouncy instead.
private struct IsletWiggle: ViewModifier {
    let trigger: Int
    @State private var angle: Double = 0
    func body(content: Content) -> some View {
        content.rotationEffect(.degrees(angle))
            .onChange(of: trigger) {
                withAnimation(IsletSpring.snappy.animation) { angle = 12 }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                    withAnimation(IsletSpring.bouncy.animation) { angle = 0 }
                }
            }
    }
}
