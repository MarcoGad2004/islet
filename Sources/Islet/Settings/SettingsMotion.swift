import SwiftUI

/// A page of Settings arrives the 2.0 way (DESIGN.md "Settings"): it rises 6 pt and fades in on Smooth, so switching
/// pages in the sidebar feels like one surface rather than a swap. Reduce Motion keeps only the fade.
struct SettingsPageArrival: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 6)
            .onAppear {
                withAnimation(reduceMotion ? .easeOut(duration: 0.2) : IsletSpring.smooth.animation) { shown = true }
            }
    }
}

/// A small picture of the top of the screen on the Notch page. It plays the island swelling out and settling back
/// whenever one of the page's settings changes, so you see what the choice does (2.0 prototype, "Notch").
struct NotchPreview: View {
    let hasNotch: Bool
    let style: String
    /// Bumped by the page whenever a setting changes; each bump plays the swell once.
    let trigger: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swollen = false
    @State private var playTask: Task<Void, Never>?

    private var notchless: NotchlessStyle { NotchlessStyle(rawValue: style) ?? .bezel }
    private var shown: Bool { hasNotch || notchless != .off }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color(hex: 0x3A4A6B), Color(hex: 0x1C2233)], startPoint: .top, endPoint: .bottom)
                Rectangle().fill(.black.opacity(0.28)).frame(height: 18)
                if !hasNotch {
                    // The menu bar icon the island drops from in that style.
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(.white.opacity(0.85))
                        .frame(width: 14, height: 8)
                        .position(x: w - 46, y: 9)
                }
                if shown { island(width: w) }
            }
        }
        .frame(height: 96)
        .clipShape(RoundedRectangle(cornerRadius: IsletRadius.sm, style: .continuous))
        .overlay(alignment: .bottom) {
            Text("Plays when you change something").font(.caption).foregroundStyle(.white.opacity(0.7)).padding(.bottom, 8)
        }
        .accessibilityHidden(true)
        .onAppear { play(after: 0.4) }
        .onChange(of: trigger) { play(after: 0.05) }
        .onDisappear { playTask?.cancel() }
    }

    @ViewBuilder private func island(width: CGFloat) -> some View {
        let fromIcon = !hasNotch && notchless == .menuBar
        let w: CGFloat = swollen ? 170 : (hasNotch ? 110 : 0)
        let h: CGFloat = swollen ? 36 : (hasNotch ? 18 : 0)
        let r: CGFloat = swollen ? 13 : 7
        UnevenRoundedRectangle(bottomLeadingRadius: r, bottomTrailingRadius: r, style: .continuous)
            .fill(.black)
            .frame(width: max(w, 1), height: max(h, 1))
            .opacity(w == 0 ? 0 : 1)
            .position(x: fromIcon ? width - 46 - (swollen ? 70 : 0) : width / 2, y: (fromIcon ? 18 : 0) + h / 2)
    }

    private func play(after delay: Double) {
        playTask?.cancel()
        guard shown else { return }
        playTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : IsletSpring.island.animation) { swollen = true }
            try? await Task.sleep(for: .seconds(1.1))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : IsletSpring.smooth.animation) { swollen = false }
        }
    }
}
