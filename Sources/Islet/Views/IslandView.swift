import SwiftUI

/// The island: one black shape that morphs between presentations. Content views arrive with each feature.
struct IslandView: View {
    let store: IslandStore
    @AppStorage(GlassLook.key) private var glassLook = true
    /// Quick info's pieces and the panel's share it, so they glide from one to the other (DESIGN.md "Quick info").
    @Namespace private var quickInfo

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Content materializes (DESIGN.md "Design language"): from 90% with a clearing blur on Bouncy. 2.0 motion engine:
    /// not after a fixed delay but when the shape has made room for it (`.reveal`, Design/Reveal.swift); this is the
    /// leaving half, on Exit. (Callers still pass 1.7.6's delays; they no longer time anything.)
    private func fade(_ delay: Double = 0.36) -> AnyTransition {
        .revealing(reduceMotion: reduceMotion)
    }

    /// Wings content: leaving, it draws in toward the notch with the wings (to 82%) as it fades on Exit, so nothing is
    /// left over the glass strip or the desktop while the shape pulls in past it.
    private func wingsFade(_ delay: Double) -> AnyTransition {
        .revealing(exitScale: 0.82, reduceMotion: reduceMotion)
    }

    /// A whole presentation's content arriving: once the top of it fits in the shape (the rest is clipped by the shape
    /// while the body is still opening below).
    private static let band: CGFloat = 48

    /// The level moving from the row under the unlock to its own place: one spring for every piece.
    static let glide = Animation.spring(response: 0.42, dampingFraction: 0.86)

    /// Charger ears (2.0): the battery and the percentage come out from under the notch with the wings and go back
    /// under it (Views/EarsRoll.swift), in the wings and in the hovered bar that grows under them.
    private func earsRoll(_ content: IslandContent, _ pres: Presentation) -> Bool {
        guard case .charge = content, pres == .wings || pres == .levelWings else { return false }
        return true
    }

    private func levelGlide(_ content: IslandContent?) -> Bool {
        guard store.levelLeftTray, case .level? = content else { return false }
        return true
    }

    var body: some View {
        let m = store.animator.metrics
        let pres = store.presentation
        let nh = store.geometry?.height ?? 34
        let floating = store.geometry?.floating == true
        // Floating, the panel and enrolment start a small margin into the card instead of below the notch.
        let top = floating ? IslandLayout.floatingContentTop : nh
        let shape = floating ? AnyShape(CardShape(m: m)) : AnyShape(IslandShape(m: m))
        let content = store.content
        // Hovering something that's showing swells the shape; the content grows with it on the same spring, so its
        // padding stays even. (The dormant notch's peek has no content.)
        let swell = store.animator.hoverSwell
        let unswollen = max(m.sw - swell.sw, m.bw - swell.bw)
        let swellScale = unswollen > 1 ? m.width / unswollen : 1
        // Bezel mode's floating card keeps its black drop (its neck is drawn by thresholding black).
        let glass = glassLook && !floating
        // The hint's body grows and folds under the lock bar without remounting the padlock.
        // Media keeps its views from the wings into the hovered wide bar, so only the name below fades in.
        let mediaBar: Bool = if case .media? = content, pres == .levelWings { true } else { false }
        // The low-battery alert's Low Power button grows a body under the same wings: the battery and number stay put.
        let chargeBar: Bool = if case .charge? = content, pres == .levelWings { true } else { false }
        // The timer keeps its ring and time from the wings into the hovered wide bar; only the buttons come in.
        let timerBar: Bool = if case .timer? = content, pres == .levelWings { true } else { false }
        let searching = pres == .expanded && store.expandedPage == .search
        let key = store.base == .scan ? "scan" : "\(pres == .lockHint ? .lockWings : mediaBar || chargeBar || timerBar ? .wings : pres)-\(content?.kind ?? "-")"
        ZStack(alignment: .top) {
            if floating { BezelBackdrop(m: m) }
            else if glass {
                GlassIsland(m: m, notchHeight: nh, tint: store.showsMediaPeek ? store.peekColors : nil,
                            smoke: searching ? 0.3 : GlassLook.smoke)
            }
            else { IslandShape(m: m).fill(Color.black) }
            // Content fades in once the shape has mostly settled (0.36 s) and out quickly (0.12 s).
            Group {
                if store.base == .scan, let scan = store.scan {
                    // Stays mounted through the fold into the wide bar (the shape changes, the content doesn't).
                    ScanView(model: scan, notchWidth: store.geometry?.width ?? 190, notchHeight: nh)
                        .zIndex(1)
                        .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.12))))
                } else {
                switch pres {
                case .enrol:
                    if let e = store.enrolment {
                        EnrolView(model: e).frame(width: 380, height: 214).padding(.top, top).reveal(band: Self.band).transition(fade())
                    }
                case .scan:
                    EmptyView()
                case .expanded:
                    if searching {
                        // Search brings in its own parts: the field early, the results as the shape settles.
                        SearchView(store: store, model: store.search, bodyWidth: m.bw).padding(.top, top)
                            .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.12))))
                    } else {
                        // From quick info its pieces glide in, so the panel itself doesn't fade (the rest of it does).
                        ExpandedView(store: store).padding(.top, top)
                            .reveal(band: Self.band, enabled: !store.expandedFromQuickInfo)
                            // From quick info its pieces glide into place, so nothing inside waits for room either.
                            .environment(\.isletAnimator, store.expandedFromQuickInfo ? nil : store.animator)
                            .transition(store.expandedFromQuickInfo
                                        ? .asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.12)))
                                        : fade())
                    }
                case .notification:
                    if case .notification(let n)? = content {
                        NotificationCard(store: store, item: n).reveal(band: Self.band).transition(fade(0.2))
                    }
                case .wings, .lockWings, .lockHint, .levelWings, .eventWings, .chin:
                    if let c = content {
                        CompactContentView(content: c, store: store, wings: pres != .chin, lockBar: pres == .lockWings || pres == .lockHint,
                                           levelBody: pres == .levelWings, hintBody: pres == .lockHint, eventBar: pres == .eventWings)
                            .reveal(band: Self.band, enabled: !levelGlide(content) && !earsRoll(c, pres))
                            .id(key).transition(levelGlide(content) ? .asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.1)))
                                                : earsRoll(c, pres) ? .earsRoll(wing: 60, barHeight: nh, reduceMotion: reduceMotion)
                                                : pres == .chin ? fade(0.36) : wingsFade(pres == .levelWings || pres == .lockHint ? 0.2 : 0.12))
                        // A speed test: its glow bar fills along the bottom edge, inside the corners.
                        if case .progress(let p) = c, let phase = p.speed {
                            SpeedGlowBar(phase: phase, width: max(CGFloat(m.bw - 2 * max(m.br, 12) - 8), 40))
                                .padding(.top, CGFloat(m.height) - 7)
                                .frame(maxWidth: .infinity, alignment: .top)
                                .transition(.opacity.animation(.easeOut(duration: 0.25)))
                                .allowsHitTesting(false)
                        }
                    }
                case .earbuds:
                    if case .earbuds(let e)? = content {
                        EarbudsView(store: store, reading: e)
                            .reveal(band: Self.band).transition(.revealing(reduceMotion: reduceMotion))
                    } else if case .accessory(let a)? = content {
                        AccessoryAlertView(store: store, alert: a)
                            .reveal(band: Self.band).transition(.revealing(reduceMotion: reduceMotion))
                    }
                case .passwordCard:
                    if let prompt = store.passwordPrompt {
                        WiFiPasswordCard(store: store, prompt: prompt)
                            .reveal(band: Self.band).transition(.revealing(reduceMotion: reduceMotion))
                    }
                case .shazam:
                    if case .shazam(let s)? = content {
                        // Pulled in, the mark is already where it listens: nothing fades in.
                        ShazamView(store: store, state: s)
                            .transition(.asymmetric(
                                insertion: s.pulled ? .identity : .materialize(delay: 0.08, reduceMotion: reduceMotion),
                                removal: .opacity.combined(with: .scale(scale: 0.85)).animation(.easeOut(duration: 0.14))))
                    }
                case .quickBar, .quickChin:
                    // Shazam being pulled in, or a skip swipe over hidden music, pushes quick info out of the way.
                    let away = max(store.shazamPull?.reach ?? 0, store.skip.map { $0.dir == 0 ? 0 : SkipState.clamp($0.progress * 1.6) } ?? 0)
                    ZStack(alignment: .top) {
                        QuickInfoView(store: store, bar: pres == .quickBar)
                            .opacity(1 - away)
                            .blur(radius: 3 * away)
                        // Music playing but swiped away: its glow sits along the bottom edge (DESIGN.md "Media peek").
                        if store.showsMediaPeek {
                            MediaPeekView(store: store, glass: glass, height: m.height, notchHeight: nh, glowWidth: 120)
                        }
                    }
                    .transition(.asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.2).delay(pres == .quickBar ? 0.06 : 0.12)),
                        removal: .opacity.animation(.easeOut(duration: 0.1))))
                case .peek, .closed:
                    if floating && pres == .peek, let g = store.geometry {
                        // The orb: an arrow at the tip of the drop, for the swipe down.
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.isletTertiary)
                            .frame(width: 30, height: 30).padding(.top, g.floatTop)
                            .transition(.opacity.animation(.easeOut(duration: 0.2).delay(0.15)))
                    } else if store.showsMediaPeek {
                        MediaPeekView(store: store, glass: glass, height: m.height, notchHeight: nh)
                    }
                }
                }
            }
            // Opening from quick info, the pieces glide on the shape's spring.
            .animation(store.expandedFromQuickInfo && pres == .expanded ? .spring(response: 0.5, dampingFraction: 0.82)
                       : levelGlide(content) ? Self.glide : .easeOut(duration: 0.3), value: key)
            .environment(\.quickInfoNamespace, quickInfo)
            .scaleEffect(swellScale, anchor: .top)
            // Floating, everything above sits at the card's top, wherever it is on its way.
            .offset(y: floating && pres != .peek ? m.y : 0)
            .frame(width: NotchGeometry.panelWidth, height: store.geometry?.panelHeight ?? 300, alignment: .top)
            // Two or more notifications: the next one tucked under, a strip just inside the deeper bottom edge.
            .overlay(alignment: .top) {
                let stacked: Bool = if case .notification? = content, store.notificationCount > 1, pres != .expanded { true } else { false }
                Capsule().fill(Color(hex: 0x3A3A3C))
                    .frame(width: max(m.width - 64, 0), height: 3)
                    .offset(y: m.y + m.height - 7)
                    .opacity(stacked ? 1 : 0)
                    .animation(.easeOut(duration: 0.2).delay(stacked ? 0.2 : 0), value: stacked)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .top) {
                // The level row grown under the unlock, the lock bar or the scan.
                if let l = store.levelTray {
                    LevelTray(level: l, width: min(m.width, (store.geometry?.width ?? 190) + IslandLayout.wingsExtra), ns: quickInfo)
                        .offset(y: (floating ? m.y : 0) + m.height - IslandLayout.levelTrayHeight)
                        .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.12)),
                                                // Handing over to the level on its own, the pieces glide; the row
                                                // fades as they arrive.
                                                removal: store.level != nil ? .opacity.animation(.easeIn(duration: 0.3))
                                                                            : .opacity.animation(.easeOut(duration: 0.12))))
                        .allowsHitTesting(false)
                }
            }
            .animation(store.level != nil ? Self.glide : .easeOut(duration: 0.2), value: store.levelTray == nil)
            .overlay(alignment: .top) {
                // Shazam being dragged in from the side, ahead of the island it's making room in (clipped by it).
                if let pull = store.shazamPull, let g = store.geometry {
                    ShazamPullView(pull: pull, home: ShazamView.markHome(fromRight: pull.dir == -1, wings: store.wingsFit,
                                                                         nw: g.width, nh: g.height))
                        .offset(y: floating ? m.y : 0)
                }
            }
            .clipShape(shape)
            // Flush on the controls, the camera's own area opens Settings (no gear there).
            .overlay(alignment: .top) {
                if store.notchOpensSettings, let g = store.geometry {
                    Color.clear
                        .frame(width: g.width, height: g.height)
                        .contentShape(Rectangle())
                        .onHover { inside in withAnimation(.easeOut(duration: 0.2)) { store.settingsHover = inside } }
                        .onTapGesture {
                            store.settingsHover = false
                            store.collapse()
                            store.openSettings?()
                        }
                        .onDisappear { store.settingsHover = false }
                }
            }
            // Hidden media swiped back: the peek's colour gathers into the artwork.
            if let start = store.morphFromPeek, case .media? = content {
                let nw = store.geometry?.width ?? 190
                let to = pres == .chin ? CGPoint(x: -(IslandLayout.chinWidth / 2 - 16 - 11), y: nh + IslandLayout.chinHeight / 2)
                                       : CGPoint(x: -(nw / 2 + 30), y: nh / 2)
                PeekMorph(store: store, start: start, glass: glass, centerX: NotchGeometry.panelWidth / 2, notchWidth: nw,
                          notchHeight: nh, to: to, scale: swellScale)
                    .frame(width: NotchGeometry.panelWidth, height: store.geometry?.panelHeight ?? 300, alignment: .top)
                    .clipShape(shape)
            }
        }
        // Leaning with a skip swipe: the whole island gives a little toward the fingers (the store widens the shape).
        .offset(x: CGFloat(store.skipLean) * 0.75)
        .environment(\.isletGlass, glass)
        // Reveal: content inside measures itself in the island's space and checks the shape's lookahead for room.
        .environment(\.isletAnimator, store.animator)
        .environment(\.isletSpaceWidth, NotchGeometry.panelWidth)
        .coordinateSpace(.named(Reveal.space))
        .contentShape(shape)
        .onTapGesture { store.click() }
        .frame(width: NotchGeometry.panelWidth,
               height: store.geometry?.panelHeight ?? 300,
               alignment: .top)
    }
}

/// Volume or brightness under whatever is showing: the icon, the step bar and the number, as in the wide bar.
private struct LevelTray: View {
    let level: LevelState
    let width: CGFloat
    var ns: Namespace.ID?

    var body: some View {
        let inset = IslandLayout.levelSideInset
        HStack(spacing: 10) {
            LevelIcon(level: level).frame(width: 18)
                .levelPiece("icon", ns)
            LevelBar(level: level, stepWidth: max(3, (width - 2 * inset - 18 - 30 - 20 - 15 * 3) / 16))
                .levelPiece("bar", ns)
            RollingNumber(value: level.shown, off: level.muted).foregroundStyle(Color.isletText)
                .frame(width: 30, alignment: .trailing)
                .levelPiece("number", ns)
        }
        .padding(.horizontal, inset)
        .frame(width: width, height: IslandLayout.levelTrayHeight - 6)
    }
}
