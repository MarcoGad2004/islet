import AppKit
import LocalAuthentication
import SwiftUI

/// The Touch ID tile (2.0, owner 2026-12-05/06): on the lock screen, a small glass tile with Apple's Touch ID symbol
/// sits on the bottom edge of the built-in display, centred over the Touch ID key, so you can see the Mac can be
/// opened with your finger. A Touch ID unlock fills the print green from the centre out, then a ring draws round it,
/// spins like a bubble and a check draws inside (`SuccessGlyph`, the same finish as Face Unlock), while the notch
/// plays the shared unlock. Shown only when Touch ID can unlock this Mac right now.
/// Approved mock-up: https://claude.ai/artifact/Nb6Yi6cSd44XvF3qGTMBZQ
@MainActor
final class TouchIDCorner {
    @Observable @MainActor
    final class Model {
        enum Phase: Equatable { case idle, reading, matched(Date), missed(Date) }
        var shown = false
        var phase: Phase = .idle
        /// When the tile last appeared: its idle cue (ridge ripple, chevron nod) keeps time from here.
        var shownAt = Date()
    }

    /// The tile's frame (points), measured on the 14-inch MacBook Pro from the owner's screenshot (2026-12-05): the
    /// key's centre is ~102 pt in from the right edge; the 16-inch keeps the same keyboard, so the same inset.
    static let keyInset: CGFloat = 102
    static let panelSize = CGSize(width: 120, height: 130)
    /// The print fills green over this long (centre out), then `SuccessGlyph.Timing.touch` runs.
    static let fill = 0.38
    /// After the check lands the tile waits this long, then slips away (Balanced, owner's pick).
    static let hold = 0.3
    static var matchLength: Double { fill + SuccessGlyph.Timing.touch.tick.at + SuccessGlyph.Timing.touch.tick.length + hold }

    let model = Model()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    /// Touch ID is set up and its sensor can be reached: false with no Touch ID, no enrolled finger, or the lid
    /// closed (the key isn't under the screen then).
    static var touchIDReady: Bool {
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    /// Shows or hides the idle tile. Hiding is immediate unless a match is playing.
    func setShown(_ show: Bool) {
        if show {
            guard Self.touchIDReady, let screen = Self.builtInScreen else { return setShown(false) }
            hideTask?.cancel(); hideTask = nil
            place(on: screen)
            if !model.shown {
                model.phase = .idle
                model.shownAt = Date()
                withAnimation(IsletSpring.bouncy.animation.delay(0.6)) { model.shown = true }
            }
        } else {
            if case .matched = model.phase { return } // let the match finish; it hides itself
            withAnimation(IsletSpring.exit.animation) { model.shown = false }
            scheduleOrderOut(after: 0.4)
        }
    }

    /// The Mac just opened. If Touch ID opened it, `matched()` arrives within `grace` seconds (from the log);
    /// otherwise the tile slips away.
    func unlocked(grace: Double) {
        if case .matched = model.phase { return }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(grace))
            guard let self, !Task.isCancelled else { return }
            if case .matched = self.model.phase { return }
            withAnimation(IsletSpring.exit.animation) { self.model.shown = false }
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled, !self.model.shown else { return }
            self.model.phase = .idle
            self.panel?.orderOut(nil)
        }
    }

    /// A finger has landed (only when the system reports it).
    func reading() {
        guard model.shown, model.phase == .idle else { return }
        model.phase = .reading
    }

    /// The finger didn't match: the print flashes red and the tile shakes.
    func missed() {
        guard model.shown else { return }
        model.phase = .missed(Date())
        Task { try? await Task.sleep(for: .seconds(1.0)); if case .missed = model.phase { model.phase = .idle } }
    }

    /// Touch ID opened the Mac: play the print and the circled check, then slip away.
    func matched() {
        guard model.shown else { return }
        model.phase = .matched(Date())
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.matchLength))
            guard let self, !Task.isCancelled else { return }
            withAnimation(IsletSpring.exit.animation) { self.model.shown = false }
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            self.model.phase = .idle
            self.panel?.orderOut(nil)
        }
    }

    private func scheduleOrderOut(after seconds: Double) {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, !self.model.shown else { return }
            self.panel?.orderOut(nil)
        }
    }

    private func place(on screen: NSScreen) {
        let s = Self.panelSize
        let frame = NSRect(x: screen.frame.maxX - Self.keyInset - s.width / 2, y: screen.frame.minY, width: s.width, height: s.height)
        if panel == nil {
            let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.level = FaceGlow.level
            p.canBecomeVisibleWithoutLogin = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.isReleasedWhenClosed = false
            p.hidesOnDeactivate = false
            p.ignoresMouseEvents = true
            p.contentView = NSHostingView(rootView: TouchIDTileView(model: model))
            panel = p
        }
        guard let panel else { return }
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        if !panel.isVisible {
            panel.orderFrontRegardless()
            SkyLightSpace.shared.attach(panel) // over the lock screen, under the island
        }
    }

    private static var builtInScreen: NSScreen? {
        NSScreen.screens.first { s in
            (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false
        }
    }
}

/// The tile itself: "Touch ID" above a 68 pt glass square holding the print, a small chevron pointing at the key.
struct TouchIDTileView: View {
    let model: TouchIDCorner.Model

    var body: some View {
        TimelineView(.animation(paused: !model.shown)) { ctx in
            let now = ctx.date
            let matchedAt: Date? = { if case .matched(let d) = model.phase { d } else { nil } }()
            let missedAt: Date? = { if case .missed(let d) = model.phase { d } else { nil } }()
            let sinceMatch = matchedAt.map { now.timeIntervalSince($0) } ?? -1
            let sinceSuccess = sinceMatch - TouchIDCorner.fill
            // Idle cue every 3.6 s: a ripple through the ridges, then the chevron nods toward the key.
            let idle = model.phase == .idle
            let cycle = now.timeIntervalSince(model.shownAt).truncatingRemainder(dividingBy: 3.6)
            let nod = idle ? sin(Self.ease((cycle - 0.45) / 0.5) * .pi) : 0
            let ripple = idle ? 0.6 + 0.4 * sin(Self.ease(cycle / 0.5) * .pi) : 1
            let green = sinceMatch < 0 ? 0 : sinceMatch / TouchIDCorner.fill // 0...1 as the fill spreads out
            let printFade = sinceSuccess < 0 ? 1 : 1 - Self.ease(sinceSuccess / 0.2)

            VStack(spacing: 6) {
                Text("Touch ID")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(red: 28 / 255, green: 28 / 255, blue: 32 / 255).opacity(0.62))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                    ZStack {
                        Image(systemName: "touchid").font(.system(size: 38, weight: .regular))
                            .foregroundStyle(missedAt != nil ? Color.isletRed : (model.phase == .reading ? Color(hex: 0xFF375F) : .white))
                            .opacity(ripple)
                        // The green fill spreads from the centre of the print.
                        Image(systemName: "touchid").font(.system(size: 38, weight: .regular))
                            .foregroundStyle(Color.isletGreen)
                            .mask(RadialGradient(colors: [.black, .black, .clear], center: .center,
                                                 startRadius: 0, endRadius: max(0.1, 34 * green)))
                            .opacity(green > 0 ? 1 : 0)
                    }
                    .opacity(printFade)
                    .scaleEffect(0.6 + 0.4 * printFade)
                    if let matchedAt {
                        SuccessGlyph(start: matchedAt.addingTimeInterval(TouchIDCorner.fill), timing: .touch, size: 46, lineWidth: 6.5)
                    }
                }
                .frame(width: 68, height: 68)
                .modifier(ShakeEffect(shakes: missedAt == nil ? 0 : min(1, now.timeIntervalSince(missedAt!) / 0.45)))
                Image(systemName: "chevron.compact.down").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .offset(y: 3 * nod)
                    .opacity(idle ? 0.55 + 0.45 * nod : 0)
            }
            .padding(.bottom, 8)
        }
        .frame(width: TouchIDCorner.panelSize.width, height: TouchIDCorner.panelSize.height, alignment: .bottom)
        .opacity(model.shown ? 1 : 0)
        .scaleEffect(model.shown ? 1 : 0.92, anchor: .bottom)
        .offset(y: model.shown ? 0 : 14)
        .blur(radius: model.shown ? 0 : 8)
    }

    private static func ease(_ x: Double) -> Double { let c = min(max(x, 0), 1); return c * c * (3 - 2 * c) }
}
