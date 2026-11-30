import SwiftUI

/// The expanded panel: one stage where every element has a place for each page, so switching pages glides the
/// sliders, names and cards to their new positions instead of swapping views (see ControlStage).
struct ExpandedView: View {
    let store: IslandStore
    /// Opened from quick info: everything but the pieces that glide in fades in a beat later.
    @State private var rest: Double = 1

    var body: some View {
        content
            .environment(\.quickInfoRest, rest)
            .onAppear {
                guard store.expandedFromQuickInfo else { return }
                rest = 0
                withAnimation(.easeOut(duration: 0.3).delay(0.16)) { rest = 1 }
            }
    }

    @ViewBuilder private var content: some View {
        if store.expandedPage == .messages, let c = store.messages?.open {
            ConversationView(store: store, conversation: c)
                .frame(width: CGFloat(IslandLayout.expandedWidth), height: store.expandedBodyHeight, alignment: .topLeading)
        } else if store.expandedPage == .inbox, let m = store.messages {
            InboxView(store: store, messages: m)
                .frame(width: CGFloat(IslandLayout.expandedWidth), height: store.expandedBodyHeight, alignment: .topLeading)
        } else if store.expandedPage == .notifications {
            NotificationList(store: store)
                .frame(width: CGFloat(IslandLayout.expandedWidth), height: store.expandedBodyHeight, alignment: .topLeading)
        } else {
            // Waiting notifications as a pill at the top; the page moves down under it (DESIGN.md "In the panel").
            VStack(spacing: 0) {
                if store.showsNotificationPill {
                    NotificationPill(store: store).opacity(rest)
                        .padding(.horizontal, 16).padding(.top, 12)
                        .frame(height: IslandLayout.notificationPillHeight, alignment: .bottom)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                page.frame(width: CGFloat(IslandLayout.expandedWidth), height: store.pageBodyHeight, alignment: .topLeading)
            }
            .frame(width: CGFloat(IslandLayout.expandedWidth), height: store.expandedBodyHeight, alignment: .topLeading)
            .animation(.easeOut(duration: 0.25), value: store.showsNotificationPill)
        }
    }

    @ViewBuilder private var page: some View {
        // Flush (DESIGN.md "Flush panel"): the page moves up and its header row goes on up into the band beside the
        // camera, above the notification pill when there is one.
        let lift = store.flushLift
        ControlStage(store: store, headerLift: lift > 0 && store.showsNotificationPill ? IslandLayout.notificationPillHeight : 0)
            .padding(16)
            .offset(y: -lift)
    }
}

/// The song's timeline (2.0): a thin line that swells to 8 pt on Swell as the pointer comes near (within 12 pt), holds
/// at 11 pt on Snappy while it's dragged, and settles back on Release when let go.
struct Scrubber: View {
    let media: MediaInfo
    var onSeek: (Double) -> Void
    @State private var dragging: Double?
    @State private var near = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var thickness: CGFloat { dragging != nil ? 11 : near ? 8 : 4 }
    private var thicknessAnimation: Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        if dragging != nil { return IsletSpring.snappy.animation }
        return near ? IsletSpring.swell.animation : IsletMotion.release
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let pos = dragging ?? media.position(at: ctx.date)
            HStack(spacing: 8) {
                Text(format(pos)).font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.tertiary)
                    .frame(width: 38, alignment: .leading)
                GeometryReader { geo in
                    let f = media.duration > 0 ? pos / media.duration : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.16))
                        Capsule().fill(IsletColor.label).frame(width: max(thickness, geo.size.width * f))
                    }
                    .frame(height: thickness)
                    .animation(thicknessAnimation, value: thickness)
                    .frame(height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in dragging = media.duration * min(max(v.location.x / geo.size.width, 0), 1) }
                        .onEnded { v in
                            onSeek(media.duration * min(max(v.location.x / geo.size.width, 0), 1))
                            dragging = nil
                        })
                }
                // The hover area reaches 12 pt above and below the line, so it swells before the pointer is on it.
                .frame(height: 24)
                .onContinuousHover { phase in
                    switch phase {
                    case .active: if !near { near = true }
                    case .ended: near = false
                    }
                }
                Text(format(media.duration)).font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.tertiary)
                    .frame(width: 38, alignment: .trailing)
            }
        }
    }

    private func format(_ s: Double) -> String {
        let t = Int(max(s, 0)); return "\(t / 60):\(String(format: "%02d", t % 60))"
    }
}

/// Opens Islet's settings from the expanded notch (the menu bar icon can be hidden).
struct SettingsGear: View {
    let store: IslandStore
    var body: some View {
        Button { store.collapse(); store.openSettings?() } label: {
            Image(systemName: "gearshape.fill").font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.isletSecondary).frame(width: 26, height: 26)
        }
        .buttonStyle(.isletPress).help("Settings")
    }
}
