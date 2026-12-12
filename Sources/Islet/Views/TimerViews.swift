import SwiftUI

/// The timer in the notch (2.0, DESIGN.md "Timer"), drawn like the iPhone's in the Dynamic Island: an orange ring that
/// empties on the left, the time left in orange on the right; Pause and Cancel under them on hover; Stop and Repeat
/// when it rings.

/// The ring: orange for what's left over a dim track. Ringing, a full ring that pulses.
struct TimerRing: View {
    let state: TimerState
    var size: CGFloat = 18

    var body: some View {
        Group {
            if state.done {
                Image(systemName: "timer").font(.system(size: size * 0.82, weight: .semibold)).foregroundStyle(IsletColor.orange)
                    .symbolEffect(.pulse, isActive: true)
            } else if state.running, let endsAt = state.endsAt {
                // Once a second, on the second, the ring moves smoothly to the next mark.
                TimelineView(.periodic(from: endsAt.addingTimeInterval(-state.left().rounded(.up)), by: 1)) { ctx in
                    ring(state.fraction(at: ctx.date.addingTimeInterval(1)))
                        .animation(.linear(duration: 1), value: ctx.date)
                }
            } else {
                ring(state.fraction())
            }
        }
        .frame(width: size, height: size)
    }

    private func ring(_ f: Double) -> some View {
        let line = max(2.5, size * 0.17)
        return ZStack {
            Circle().stroke(IsletColor.orange.opacity(0.28), lineWidth: line)
            Circle().trim(from: 0, to: f)
                .stroke(IsletColor.orange.opacity(state.paused ? 0.55 : 1), style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // Mirrored, so the end of what's left sweeps clockwise back toward 12 o'clock as it empties.
                .scaleEffect(x: -1, y: 1)
        }
        .padding(line / 2)
    }
}

/// The time left: "9:59", counting down by itself while it runs; dimmed while paused; "0:00" ringing.
struct TimerCountdown: View {
    let state: TimerState
    var size: CGFloat = 14

    var body: some View {
        Group {
            if state.running, let endsAt = state.endsAt, endsAt > Date() {
                Text(timerInterval: Date()...endsAt, countsDown: true, showsHours: true)
            } else {
                Text(TimerDuration.clock(state.left()))
            }
        }
        .font(.system(size: size, weight: .semibold)).monospacedDigit()
        .foregroundStyle(state.paused ? IsletColor.orange.opacity(0.6) : IsletColor.orange)
        .lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// Round buttons, as the iPhone's Live Activity: Pause/Resume in orange, Cancel (and Stop) in grey.
struct TimerButtons: View {
    let state: TimerState
    var size: CGFloat = 28

    var body: some View {
        HStack(spacing: 8) {
            if state.done {
                pill("Repeat", primary: false) { TimerCenter.shared.again() }
                pill("Stop", primary: true) { TimerCenter.shared.cancel() }
            } else {
                round(state.paused ? "play.fill" : "pause.fill", tint: IsletColor.orange, label: state.paused ? "Resume" : "Pause") {
                    TimerCenter.shared.togglePause()
                }
                round("xmark", tint: IsletColor.label, label: "Cancel") { TimerCenter.shared.cancel() }
            }
        }
    }

    private func round(_ symbol: String, tint: Color, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(tint)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(Circle().fill(tint == IsletColor.orange ? IsletColor.orange.opacity(0.24) : Color.white.opacity(0.16)))
                .contentShape(Circle())
        }
        .buttonStyle(.isletPress)
        .accessibilityLabel(label)
    }

    private func pill(_ title: String, primary: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(IsletFont.caption).fontWeight(.semibold)
                .foregroundStyle(primary ? Color.black : IsletColor.label)
                .padding(.horizontal, 14).frame(height: 26)
                .background(Capsule().fill(primary ? IsletColor.orange : Color.white.opacity(0.16)))
                .contentShape(Capsule())
        }
        .buttonStyle(.isletPress)
    }
}

/// The body under the wings, hovered or ringing: the buttons on the left, the timer's name on the right.
struct TimerBody: View {
    let state: TimerState

    var body: some View {
        HStack(spacing: 8) {
            TimerButtons(state: state)
            Spacer(minLength: 6)
            Text(state.done ? "Timer done" : state.paused ? "Paused" : state.name.capitalizedFirst)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(state.done ? IsletColor.orange : IsletColor.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
                .contentTransition(.opacity)
        }
        .animation(IsletSpring.smooth.animation, value: state)
    }
}

/// The chin, when the wings don't fit: ring, the name, the time left, and the buttons (there's no hover body here).
struct TimerChin: View {
    let state: TimerState

    var body: some View {
        HStack(spacing: 10) {
            TimerRing(state: state, size: 18)
            if state.done {
                Text("Timer done").font(.system(size: 13, weight: .semibold)).foregroundStyle(IsletColor.orange)
                Spacer(minLength: 4)
                TimerButtons(state: state)
            } else {
                TimerCountdown(state: state, size: 13)
                Spacer(minLength: 4)
                TimerButtons(state: state, size: 24)
            }
        }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
