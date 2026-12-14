import SwiftUI

/// Content of the wings (60 pt either side of the notch) and the chin (300 x 36 body under the stem).
struct CompactContentView: View {
    @Environment(\.quickInfoNamespace) private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let content: IslandContent
    let store: IslandStore
    let wings: Bool
    /// The lock-screen bar is a little taller than the notch.
    var lockBar = false
    /// Volume/brightness in the wide bar: the step bar sits in a short body under the wings.
    var levelBody = false
    /// Lock screen waiting for Command+Shift: the sentence sits in a short body under the wings.
    var hintBody = false
    /// Wi-Fi / Bluetooth events: wings wide enough for a name.
    var eventBar = false

    /// The chin's height: a notification's text makes it taller.
    private var chinHeight: CGFloat {
        if case .notification(let n) = content { return NotificationText.chinBody(n, more: store.notificationCount >= 3) }
        if case .progress = content, store.showsPasswordHint { return IslandLayout.chinHeight + IslandLayout.passwordHintLine }
        return IslandLayout.chinHeight
    }

    /// The charger's ears slide with the shape's edge (Views/EarsRoll.swift); not on the lock screen or the event bar.
    private var slidesEars: Bool {
        guard case .charge = content, !lockBar, !eventBar, !reduceMotion else { return false }
        return true
    }

    var body: some View {
        let nw = store.geometry?.width ?? 190, nh = store.geometry?.height ?? 34
        let barH = lockBar ? nh + IslandLayout.lockBarExtra : nh
        let wingW: CGFloat = eventBar ? CGFloat(IslandLayout.eventWing) : 60
        Group {
            if wings {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        // ZStack + clear keeps an empty wing at full width (an EmptyView would be dropped from the row).
                        if slidesEars {
                            // Charger ears (2.0): they slide out from under the notch with the edge, and back.
                            let d = EarSlide.tucked(sw: CGFloat(store.animator.metrics.sw), restWidth: nw + 2 * wingW, wing: wingW)
                            ZStack { Color.clear; left.offset(x: d) }.frame(width: wingW, height: barH).clipped()
                            Spacer().frame(width: nw)
                            ZStack { Color.clear; right.offset(x: -d) }.frame(width: wingW, height: barH).clipped()
                        } else {
                            ZStack { Color.clear; left }.frame(width: wingW, height: barH)
                            Spacer().frame(width: nw)
                            ZStack { Color.clear; right }.frame(width: wingW, height: barH)
                        }
                    }
                    .frame(width: nw + 2 * wingW, height: barH)
                    if levelBody, case .progress(let p) = content, let f = p.fraction {
                        // An update: the step and the bar for the whole job, under the wings.
                        HStack(spacing: 10) {
                            Text(p.state == .done && p.actionLabel != nil ? "\(p.text) · \(p.actionLabel!) ›" : p.text)
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(progressTextColor(p))
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .monospacedDigit().contentTransition(rolls(p) ? .identity : .opacity).animation(rolls(p) ? nil : .easeInOut(duration: 0.2), value: p.text)
                            Spacer(minLength: 4)
                            UpdateBar(fraction: f, done: p.state == .done, failed: isFailed(p), width: 84)
                        }
                        .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset,
                               height: IslandLayout.levelBodyHeight).offset(y: -1)
                    } else if levelBody, case .progress(let p) = content, let s = liveSpeed(p) {
                        // A speed test's running figures under the wings: only the numbers roll.
                        SpeedFiguresText(download: s.download, upload: s.upload, uploading: s.uploading, ping: nil)
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(progressTextColor(p))
                            .minimumScaleFactor(0.75)
                            .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset,
                                   height: IslandLayout.levelBodyHeight).offset(y: -1)
                    } else if levelBody, case .progress(let p) = content {
                        // The step, then the result, under the wings.
                        Text(p.state == .done && p.actionLabel != nil ? "\(p.text) · \(p.actionLabel!) ›" : p.text)
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(progressTextColor(p))
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .monospacedDigit().contentTransition(rolls(p) ? .identity : .opacity).animation(rolls(p) ? nil : .easeInOut(duration: 0.2), value: p.text)
                            .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset,
                                   height: IslandLayout.levelBodyHeight).offset(y: -1)
                    }
                    if levelBody, case .progress = content, store.showsPasswordHint {
                        // A join that needs the password, a second in: the notch can take it (2.0).
                        passwordHint
                            .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset,
                                   height: IslandLayout.passwordHintLine).offset(y: -5)
                    }
                    if levelBody, case .media = content {
                        // Hovered media: the song's name in the body; it rolls on a skip or previous swipe.
                        MediaTitleLane(store: store, fontSize: 12, spacing: 110)
                            .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset,
                                   height: IslandLayout.levelBodyHeight).offset(y: -1)
                            .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.1)),
                                                    removal: .opacity.animation(.easeOut(duration: 0.1))))
                    }
                    if levelBody, case .timer(let t) = content {
                        // Hovered or ringing: Pause and Cancel (or Repeat and Stop), and its name.
                        TimerBody(state: t)
                            .frame(width: nw + IslandLayout.wingsExtra - 2 * (IslandLayout.levelSideInset - 6),
                                   height: IslandLayout.timerBodyHeight).offset(y: -2)
                            .transition(.materialize(delay: IsletMotion.contentDelayBody))
                    }
                    if levelBody, case .notification(let n) = content {
                        // A notification: "Title · message" under the wings; the newest fades across.
                        NotificationLine(item: n, size: 12, lines: NotificationText.compactLines)
                            .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset,
                                   height: NotificationText.barBody(n, notchWidth: nw), alignment: .leading).offset(y: -1)
                            .id(n.id).transition(.opacity.animation(.easeOut(duration: 0.2)))
                    }
                    if levelBody, case .charge(let c) = content, c.offersLowPower {
                        // The 20% alert: Turn On Low Power under the wings (the whole island is the button).
                        HStack(spacing: 8) {
                            Text("Low battery").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.isletRedText)
                            Spacer(minLength: 4)
                            lowPowerPill
                        }
                        .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset,
                               height: IslandLayout.levelBodyHeight).offset(y: -1)
                    }
                    if levelBody, case .charge(let c) = content, c.kind == .held {
                        // Hovered: what the rule is doing (Charging rules, 2.0).
                        HStack(spacing: 8) {
                            Text("Holding at \(c.limit ?? c.percent)%").foregroundStyle(IsletColor.label)
                            Spacer(minLength: 4)
                            Text(c.fullBy.map { "Full by \($0.formatted(date: .omitted, time: .shortened))" } ?? "\(c.rule ?? "Charging") rule")
                                .foregroundStyle(IsletColor.secondary)
                        }
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset,
                               height: IslandLayout.levelBodyHeight).offset(y: -1)
                    }
                    if levelBody, case .charge(let c) = content, !c.offersLowPower, c.kind != .held, let sum = store.chargerSummary {
                        // Hovered while plugged in: the charger, then when it'll be charged.
                        HStack(spacing: 8) {
                            Text(sum.leftText).foregroundStyle(sum.slow ? IsletColor.yellow : IsletColor.label)
                            Spacer(minLength: 4)
                            Text(sum.rightText).foregroundStyle(IsletColor.secondary)
                        }
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset,
                               height: IslandLayout.levelBodyHeight).offset(y: -1)
                        .transition(.materialize(delay: IsletMotion.contentDelayBody))
                    }
                    if levelBody, case .event(let e) = content, e.more2 != nil || !e.buttons.isEmpty {
                        // Two lines and buttons (the low-space alert): Headline, then Caption, then the buttons.
                        VStack(spacing: 4) {
                            Text(e.more ?? e.title).font(IsletFont.headline).foregroundStyle(IsletColor.label)
                            if let l2 = e.more2 {
                                Text(l2).font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
                            }
                            if !e.buttons.isEmpty {
                                HStack(spacing: 8) {
                                    ForEach(e.buttons, id: \.id) { b in
                                        Button { store.pressEventButton(b.id) } label: {
                                            Text(b.title).font(IsletFont.caption).fontWeight(.semibold)
                                                .foregroundStyle(b.primary ? Color.white : IsletColor.label)
                                                .padding(.horizontal, 12).frame(height: 24)
                                                .background(Capsule().fill(b.primary ? IsletColor.blue : IsletColor.fill))
                                                .contentShape(Capsule())
                                        }
                                        .buttonStyle(.isletPress)
                                    }
                                }
                                .padding(.top, 4)
                            }
                        }
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset)
                        .padding(.top, 4)
                        .transition(.materialize(delay: IsletMotion.contentDelayBody))
                    } else if levelBody, case .event(let e) = content {
                        // Personal Hotspot: the phone's name under the wings. Hovered with more: the name and the line.
                        (Text(e.title).foregroundStyle(Color.isletText)
                            + Text(e.kind != .hotspot && e.more != nil ? "  \(e.more!)" : "").foregroundStyle(IsletColor.secondary))
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .transition(.materialize(delay: IsletMotion.contentDelayBody))
                            .frame(width: nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset,
                                   height: IslandLayout.levelBodyHeight).offset(y: -1)
                    }
                    if levelBody, case .level(let l) = content {
                        // 16 steps spanning the bar with the same side inset as the icon and number above.
                        let inner = nw + IslandLayout.wingsExtra - 2 * IslandLayout.levelSideInset
                        LevelBar(level: l, stepWidth: (inner - 15 * 3) / 16)
                            .levelPiece("bar", ns)
                            .frame(width: inner, height: IslandLayout.levelBodyHeight).offset(y: 1)
                    }
                    if hintBody {
                        Text(store.lockHintPaused ? "Face Unlock paused · Type your password" : "Press ⌘ + ⇧ to use Face Unlock")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.isletText)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(width: nw + IslandLayout.wingsExtra - 2 * 12, height: IslandLayout.lockHintBodyHeight)
                            .offset(y: -2)
                            .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.2)),
                                                    removal: .opacity.animation(.easeOut(duration: 0.12))))
                    }
                }
                .frame(width: nw + 2 * wingW)
            } else {
                chin
                    .padding(.horizontal, 16)
                    .frame(width: IslandLayout.chinWidth, height: chinHeight)
                    .padding(.top, nh)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MARK: Wings

    @ViewBuilder private var left: some View {
        switch content {
        case .shazam: EmptyView() // ShazamView draws its own
        case .earbuds, .accessory: EmptyView() // EarbudsView and AccessoryAlertView draw their own
        case .media:
            if let m = store.media {
                MediaSlot(store: store, forward: false) {
                    ArtworkView(image: m.artwork, size: 22, radius: 6, playing: m.playing, compact: true, slide: store.coverSlide)
                        .opacity(store.morphFromPeek == nil ? 1 : 0)
                }
            }
        case .charge(let c): chargeIcon(c)
        case .timer(let t):
            TimerRing(state: t).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, IslandLayout.levelSideInset)
        case .unlock(let start): CheckPop(start: appears(start)).offset(x: -IslandLayout.checkInset)
        case .level(let l):
            LevelIcon(level: l)
                .frame(width: 18).levelPiece("icon", ns).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, IslandLayout.levelSideInset - 2)
        case .locked:
            if store.lockHint && !hintBody && store.lockHintPaused {
                // Paused: a yellow warning in place of the keys, which would do nothing.
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.isletYellow)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, IslandLayout.lockEdgeGap)
                    .transition(.opacity.animation(.easeOut(duration: 0.2)))
            } else if store.lockHint && !hintBody {
                Text("⌘⇧").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.isletSecondary)
                    .fixedSize()
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, IslandLayout.lockEdgeGap)
                    .transition(.opacity.animation(.easeOut(duration: 0.2)))
            }
        case .event(let e):
            PopIcon(name: e.icon, color: eventTint(e))
                .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, IslandLayout.levelSideInset)
        case .progress(let p) where p.speed != nil && isWorking(p):
            // A speed test: a gauge whose needle shows the speed being measured (2.0).
            SpeedGauge(phase: p.speed!).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, IslandLayout.levelSideInset)
        case .progress(let p):
            progressIcon(p).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, IslandLayout.levelSideInset)
        case .notification(let n):
            NotificationIcon(item: n, size: 22).id(n.id).transition(.opacity.animation(.easeOut(duration: 0.2)))
        }
    }

    @ViewBuilder private var right: some View {
        switch content {
        case .shazam: EmptyView() // ShazamView draws its own
        case .earbuds, .accessory: EmptyView() // EarbudsView and AccessoryAlertView draw their own
        case .media:
            if let m = store.media {
                MediaSlot(store: store, forward: true) { SourceIcon(bundleID: m.bundleID, size: 20, playing: m.playing) }
            }
        case .charge(let c):
            ChargeNumber(event: c)
        case .timer(let t):
            TimerCountdown(state: t).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, IslandLayout.levelSideInset - 4)
        case .unlock(let start): PadlockView(start: appears(start)).offset(x: IslandLayout.lockInset)
        case .locked: PadlockView(start: nil).offset(x: IslandLayout.lockInset)
        case .level(let l):
            RollingNumber(value: l.shown, off: l.muted).foregroundStyle(Color.isletText)
                .frame(width: 30, alignment: .trailing).levelPiece("number", ns)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, IslandLayout.levelSideInset)
        case .progress(let p) where p.fraction != nil:
            // An update: the bar below turns into the check, so the wing only spins while it works.
            if case .working = p.state {
                ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 16, height: 16)
                    .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, IslandLayout.levelSideInset)
            }
        case .progress(let p) where isWorking(p) && p.speed?.ping != nil:
            // A speed test: the ping in the right ear once it's measured.
            VStack(spacing: 0) {
                CountingText(value: p.speed!.ping!.rounded(), style: .integer(suffix: ""))
                    .font(IsletFont.numbers(IsletFont.headline)).foregroundStyle(IsletColor.label)
                    .animation(IsletSpring.smooth.animation, value: p.speed!.ping!)
                Text("ms").font(.system(size: 9, weight: .medium)).foregroundStyle(IsletColor.secondary)
            }
            .transition(.materialize())
            .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, IslandLayout.levelSideInset)
        case .progress(let p):
            progressMark(p).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, IslandLayout.levelSideInset)
        case .event(let e) where levelBody && e.kind != .hotspot:
            // Hovered for more: a check (or the free space) in the wing, the name and line in the body.
            Group {
                if e.kind == .disk {
                    Text(e.title).font(IsletFont.headline).foregroundStyle(eventTint(e)).lineLimit(1).fixedSize()
                } else {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(IsletColor.green)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, IslandLayout.levelSideInset)
            .transition(.materialize())
        case .event(let e) where levelBody:
            // The wing is too narrow for a word: the phone's cellular link, with the name in the body below.
            PopIcon(name: "cellularbars", color: eventTint(e))
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, IslandLayout.levelSideInset)
        case .notification(let n):
            HStack(spacing: 6) {
                // From the iPhone with the app's own icon in the left wing: an iPhone glyph says where it came from.
                if n.fromIPhone, n.icon == nil, IPhoneAppIcons.shared.icon(for: n.app) != nil {
                    Image(systemName: "iphone").font(.system(size: 13, weight: .semibold)).foregroundStyle(IsletColor.secondary)
                        .transition(.materialize())
                }
                moreLabel
            }
            .animation(IsletSpring.bouncy.animation, value: IPhoneAppIcons.shared.icons.count)
        case .event(let e):
            Text(e.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(e.kind == .disk ? eventTint(e) : Color.isletText)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, IslandLayout.levelSideInset)
        }
    }

    // MARK: Chin

    @ViewBuilder private var chin: some View {
        switch content {
        case .shazam: EmptyView() // ShazamView draws its own
        case .earbuds, .accessory: EmptyView() // EarbudsView and AccessoryAlertView draw their own
        case .media:
            if let m = store.media {
                HStack(spacing: 10) {
                    MediaSlot(store: store, forward: false) {
                        ArtworkView(image: m.artwork, size: 22, radius: 6, playing: m.playing, compact: true, slide: store.coverSlide)
                            .opacity(store.morphFromPeek == nil ? 1 : 0)
                    }
                    MediaTitleLane(store: store, fontSize: 13, spacing: 100)
                        .opacity(m.playing ? 1 : 0.6).animation(IsletSpring.smooth.animation, value: m.playing)
                    MediaSlot(store: store, forward: true) { SourceIcon(bundleID: m.bundleID, size: 20, playing: m.playing) }
                }
            }
        case .charge(let c):
            HStack(spacing: 10) {
                chargeIcon(c)
                // With the button there's no room for the words too; the red battery and number say it.
                if !c.offersLowPower {
                    Text(chargeLabel(c)).font(.system(size: 13, weight: .semibold)).foregroundStyle(c.kind == .low ? Color.isletRedText : Color.isletText)
                }
                Spacer(minLength: 4)
                if c.offersLowPower { lowPowerPill }
                ChargeNumber(event: c)
            }
        case .level(let l):
            HStack(spacing: 10) {
                LevelIcon(level: l).frame(width: 18)
                    .levelPiece("icon", ns)
                LevelBar(level: l).levelPiece("bar", ns)
                Spacer(minLength: 2)
                RollingNumber(value: l.shown, off: l.muted).foregroundStyle(Color.isletText)
                    .frame(width: 30, alignment: .trailing).levelPiece("number", ns)
            }
        case .event(let e):
            HStack(spacing: 10) {
                PopIcon(name: e.icon, color: eventTint(e)).frame(width: 18)
                Text(e.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.isletText).lineLimit(1)
                Spacer(minLength: 4)
                Text(e.detail).font(.system(size: 13, weight: .semibold)).foregroundStyle(eventTint(e))
            }
        case .progress(let p):
          VStack(spacing: 2) {
            HStack(spacing: 10) {
                progressIcon(p).frame(width: 18)
                if let s = liveSpeed(p) {
                    SpeedFiguresText(download: s.download, upload: s.upload, uploading: s.uploading, ping: s.ping)
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(progressTextColor(p))
                        .minimumScaleFactor(0.8)
                } else {
                    Text(p.text).font(.system(size: 13, weight: .semibold)).foregroundStyle(progressTextColor(p))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .monospacedDigit().contentTransition(rolls(p) ? .identity : .opacity).animation(rolls(p) ? nil : .easeInOut(duration: 0.2), value: p.text)
                }
                Spacer(minLength: 4)
                if let f = p.fraction {
                    if p.state == .done, let label = p.actionLabel { actionPill(label) }
                    UpdateBar(fraction: f, done: p.state == .done, failed: isFailed(p), width: 64)
                } else {
                    progressMark(p)
                }
            }
            if store.showsPasswordHint { passwordHint }
          }
        case .notification(let n):
            HStack(alignment: .top, spacing: 10) {
                NotificationIcon(item: n, size: 20)
                NotificationLine(item: n, size: 13, lines: NotificationText.compactLines).frame(maxWidth: .infinity, alignment: .leading)
                moreLabel
            }
            .id(n.id).transition(.opacity.animation(.easeOut(duration: 0.2)))
        case .timer(let t):
            TimerChin(state: t)
        case .locked:
            PadlockView(start: nil)
        case .unlock(let start):
            HStack(spacing: 10) {
                PadlockView(start: appears(start))
                TimelineView(.animation) { ctx in
                    let a = min(max((ctx.date.timeIntervalSince(appears(start)) - 0.8) / 0.3, 0), 1)
                    Text("Unlocked").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.isletGreen).opacity(a)
                }
            }
        }
    }

    // MARK: Helpers

    /// Three or more notifications: "N more" in the right wing or at the end of the chin.
    @ViewBuilder private var moreLabel: some View {
        if store.notificationCount >= 3 {
            Text("\(store.notificationCount - 1) more").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Color.isletSecondary).lineLimit(1).fixedSize()
                .contentTransition(.identity)
                .transition(.opacity.combined(with: .offset(y: -4)).animation(.easeOut(duration: 0.25)))
        }
    }

    /// When this content has faded in: the animation's own clock starts then, so the closed lock is seen.
    /// Wings content fades in after 0.12 s, body shapes after 0.36 s (DESIGN.md "Motion").
    private func appears(_ start: Date) -> Date { start.addingTimeInterval(wings ? 0.12 : 0.36) }

    private func eventTint(_ e: IslandEvent) -> Color {
        return switch e.kind {
        case .wifi: .isletCyan
        case .hotspot: .isletGreen
        case .disk: e.tint ?? IsletColor.orange
        }
    }

    // MARK: Connection progress

    /// "Hover to enter the password", under a join that needs it (2.0).
    private var passwordHint: some View {
        Text("Hover to enter the password").font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
            .lineLimit(1).minimumScaleFactor(0.85)
            .transition(.materialize())
    }

    private func progressTint(_ p: ConnectionProgress) -> Color {
        switch p.state {
        case .failed: .isletRed
        case .done, .working: p.tint ?? (p.hotspot ? .isletGreen : .isletCyan)
        }
    }

    /// Only a count (the download's percent) rolls its digits; a new step cross-fades.
    private func rolls(_ p: ConnectionProgress) -> Bool { p.text.hasSuffix("%") }

    /// A speed test with figures to show (before the first, "Testing speed…" shows as text).
    private func liveSpeed(_ p: ConnectionProgress) -> SpeedPhase? {
        guard case .working = p.state, let s = p.speed, s.download > 0 else { return nil }
        return s
    }

    private func isFailed(_ p: ConnectionProgress) -> Bool { if case .failed = p.state { true } else { false } }
    private func isWorking(_ p: ConnectionProgress) -> Bool { if case .working = p.state { true } else { false } }

    private func actionPill(_ label: String) -> some View {
        Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.isletText)
            .padding(.horizontal, 9).frame(height: 22).background(Capsule().fill(Color.white.opacity(0.16)))
            .fixedSize().transition(.opacity.animation(.easeOut(duration: 0.25)))
    }

    private func progressTextColor(_ p: ConnectionProgress) -> Color {
        if case .failed = p.state { return .isletRedText }
        return .isletText
    }

    /// The network's icon, breathing while it works.
    private func progressIcon(_ p: ConnectionProgress) -> some View {
        let working = if case .working = p.state { true } else { false }
        return Image(systemName: p.icon ?? (p.hotspot ? "personalhotspot" : "wifi"))
            .font(.system(size: 14, weight: .semibold)).foregroundStyle(progressTint(p))
            .symbolEffect(.pulse, options: .repeating, isActive: working)
            .animation(.easeOut(duration: 0.25), value: p.state)
    }

    /// A spinner while it works, then a check or a cross that pops in. In the chin, a result that can be clicked shows
    /// its button instead of the check.
    @ViewBuilder private func progressMark(_ p: ConnectionProgress) -> some View {
        switch p.state {
        case .working: ProgressView().controlSize(.small).scaleEffect(0.8).frame(width: 16, height: 16)
        case .done where !wings && p.actionLabel != nil:
            actionPill(p.actionLabel!)
        case .done: PopIcon(name: "checkmark.circle.fill", color: .isletGreen, delay: 0)
        case .failed: PopIcon(name: "xmark.circle.fill", color: .isletRed, delay: 0)
        }
    }

    /// The battery filling with the bolt springing in on top (or draining, for low battery); see ChargeAnimation.
    private func chargeIcon(_ c: ChargeEvent) -> some View { ChargeBattery(event: c) }

    /// The 20% alert's button, in Low Power's yellow.
    private var lowPowerPill: some View {
        Text("Turn On Low Power").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.isletYellow)
            .padding(.horizontal, 9).frame(height: 22).background(Capsule().fill(Color.isletYellow.opacity(0.18)))
            .fixedSize()
    }

    private func chargeLabel(_ c: ChargeEvent) -> String {
        switch c.kind {
        case .full: return "Fully charged"
        case .low: return "Low battery"
        case .held:
            // "Holding · Home", or Overnight's "Full by 7:00 AM".
            if let by = c.fullBy { return "Full by \(by.formatted(date: .omitted, time: .shortened))" }
            return "Holding · \(c.rule ?? "Charging rule")"
        case .connected:
            guard let m = c.minutesToFull else { return "Charging" }
            return "Charging · \(m / 60):\(String(format: "%02d", m % 60)) to full"
        }
    }

}

/// The speed test's running figures, "↓ 71.9 Mbps  ↑ 16.2 Mbps  323 ms", built from pieces so only the numbers roll
/// as they change; the arrows and units stay put. Each part comes in as it's measured (the ping, then the upload):
/// it fades and slides in from the right while the line makes room.
struct SpeedFiguresText: View {
    var download: Double
    var upload: Double
    var uploading: Bool
    var ping: Double?

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("↓ ")
                number(download, .mbps)
                Text(" Mbps")
            }
            .transition(Self.arrive)
            if uploading {
                HStack(spacing: 0) {
                    Text("  ↑ ")
                    if upload > 0 {
                        HStack(spacing: 0) {
                            number(upload, .mbps)
                            Text(" Mbps")
                        }
                        .transition(Self.arrive)
                    } else {
                        Text("…").transition(.opacity)
                    }
                }
                .transition(Self.arrive)
            }
            if let ping {
                HStack(spacing: 0) {
                    Text("  ")
                    number(ping.rounded(), .integer(suffix: ""))
                    Text(" ms")
                }
                .transition(Self.arrive)
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: uploading)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: upload > 0)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: ping == nil)
    }

    /// A part arriving: fades and slides in from the right.
    private static let arrive = AnyTransition.asymmetric(
        insertion: .opacity.combined(with: .offset(x: 10)).combined(with: .scale(scale: 0.9, anchor: .leading)),
        removal: .opacity)

    /// Counts through each figure to the new reading (no rolling digits).
    private func number(_ value: Double, _ style: CountingText.Style) -> some View {
        CountingText(value: value, style: style).animation(IsletSpring.smooth.animation, value: value)
    }
}

/// The speed test's gauge in the left wing (2.0): an arc that fills and a needle that swings with the run, blue through
/// the download and purple through the upload, on the same curve as the glow bar.
struct SpeedGauge: View {
    let phase: SpeedPhase

    /// Where the needle points for a speed: a log scale from 0 to 1 Gbps, the way speed test dials read, so 10, 100 and
    /// 1000 Mbps sit a third of the way apart (owner, 2026-12-01: the dial shows the speed measured, not the run's progress).
    static func reading(_ mbps: Double) -> Double { min(max(log10(1 + max(mbps, 0)) / log10(1001), 0), 1) }

    var body: some View {
        let color: Color = phase.uploading ? .speedUpload : .speedDownload
        let value = Self.reading(phase.uploading ? phase.upload : phase.download)
        ZStack {
            GaugeArc(to: 1).stroke(.white.opacity(0.25), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            GaugeArc(to: value).stroke(color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            GaugeNeedle(at: value).stroke(.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            GaugeNeedle(at: value, hub: true).fill(.white)
        }
        .frame(width: 22, height: 19)
        // The needle swings to each new reading on Swell, and back to zero when the upload starts.
        .animation(IsletSpring.swell.animation, value: value)
        .animation(IsletSpring.smooth.animation, value: phase.uploading)
    }
}

/// The dial's arc, 240° from lower left, drawn up to `to` (0...1).
private struct GaugeArc: Shape {
    var to: Double
    var animatableData: Double { get { to } set { to = newValue } }
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.height * 0.62), r = rect.width / 2 - 1.5
        return Path { p in p.addArc(center: c, radius: r, startAngle: .degrees(150), endAngle: .degrees(150 + 240 * max(to, 0.001)), clockwise: false) }
    }
}

/// The dial's needle at `at` (0...1), or with `hub` its round centre.
private struct GaugeNeedle: Shape {
    var at: Double
    var hub = false
    var animatableData: Double { get { at } set { at = newValue } }
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.height * 0.62), r = rect.width / 2 - 1.5
        if hub { return Path(ellipseIn: CGRect(x: c.x - 2, y: c.y - 2, width: 4, height: 4)) }
        let a = Angle.degrees(150 + 240 * at).radians
        var p = Path(); p.move(to: c)
        p.addLine(to: CGPoint(x: c.x + (r - 3) * cos(a), y: c.y + (r - 3) * sin(a)))
        return p
    }
}

/// A speed test running: a glowing bar along the notch's bottom edge, filling like a speed test's gauge. Blue through
/// the download (the first half), purple through the upload (the second); the colour cross-fades as it changes.
struct SpeedGlowBar: View {
    let phase: SpeedPhase
    let width: CGFloat

    var body: some View {
        let color: Color = phase.uploading ? .speedUpload : .speedDownload
        TimelineView(.animation) { ctx in
            // Eases toward the end of its half and waits there until the next phase starts.
            let t = max(ctx.date.timeIntervalSince(phase.since), 0) / SpeedTest.phaseSeconds
            let part = 0.96 * (1 - exp(-2.2 * t))
            let fill = (phase.uploading ? 0.5 : 0) + 0.5 * part
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule().fill(LinearGradient(colors: [color.opacity(0.55), color], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(width * fill, 3))
                    .shadow(color: color.opacity(0.8), radius: 4)
                    .shadow(color: color.opacity(0.4), radius: 9)
            }
            .frame(width: width, height: 3)
        }
        .animation(.easeInOut(duration: 0.4), value: phase.uploading)
    }
}

/// Icon that pops in from scale 0 with overshoot, 0.4 s.
struct PopIcon: View {
    var name: String
    var color: Color
    /// Waits for the shape to settle; 0 when the shape is already out (a result replacing a spinner).
    var delay: Double = 0.36
    @State private var on = false
    var body: some View {
        Image(systemName: name).font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
            .scaleEffect(on ? 1 : 0)
            .onAppear { withAnimation(.spring(response: 0.4, dampingFraction: 0.55).delay(delay)) { on = true } }
    }
}
