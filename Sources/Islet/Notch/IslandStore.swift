import AppKit
import SwiftUI

/// Single source of truth for what the island shows (ARCHITECTURE.md layer 5).
/// Modules publish events and state; priority is: face scan > unlock animation > volume/brightness >
/// charging/battery > media. Short events cover media and hand back when they end.
@MainActor @Observable
final class IslandStore {
    private(set) var geometry: NotchGeometry?
    /// Enrolment, the lock-screen scan and debug shapes. Enrol and scan override everything.
    private(set) var base: Presentation?
    private(set) var expanded = false
    private(set) var expandedPage = ExpandedPage.displaySound { didSet { if expandedPage != oldValue { forgetPanelFit() } } }
    /// The open detail of the Control Center page. Wi-Fi and Bluetooth make the panel taller.
    private(set) var controlDetail: ControlDetail? { didSet { if controlDetail != oldValue { controlItem = nil; forgetPanelFit() } } }
    /// The item open inside the Wi-Fi or Bluetooth page (2.0): a network's SSID or a device's address, shown on its own
    /// page; nil for the list. Changing or closing the page clears it.
    private(set) var controlItem: String? { didSet { if controlItem != oldValue { forgetPanelFit() } } }
    private(set) var pointerInside = false
    private(set) var paused = false
    /// Set by the app; the gear in the expanded view calls it.
    @ObservationIgnored var openSettings: (() -> Void)?

    // Content sources
    private(set) var charge: ChargeEvent?
    private(set) var level: LevelState?
    private(set) var unlockStart: Date?
    private(set) var media: MediaInfo?
    private(set) var mediaHidden = false
    /// Media takes the notch only while it plays and for 30 s after a pause; the item itself is kept for the
    /// mini player in the expanded panel.
    private(set) var mediaFresh = false
    /// The app in front. Media from it stays out of the notch: you're already in the player.
    private(set) var frontBundleID: String?
    /// A two-finger swipe left or right over media: skip or previous, following the fingers (SkipGesture.swift).
    private(set) var skip: SkipState?
    @ObservationIgnored private var skipSpring: ValueSpring?
    @ObservationIgnored private var skipHandSpring: ValueSpring?
    @ObservationIgnored private var skipWait: Task<Void, Never>?
    @ObservationIgnored private var skipLeanSpring: ValueSpring?
    @ObservationIgnored private var skipLast: (t: CFTimeInterval, p: Double)?
    /// The island leaning toward a skip swipe, in points (- left): it gives like a band as the fingers pull, and
    /// springs back from their speed when they lift (2.0, owner 2026-12-02). The whole island moves by 0.75 of it and
    /// widens by 0.9 of it, so the side the fingers pull toward stretches most.
    private(set) var skipLean = 0.0
    /// The way the last skip went (+1 next, -1 previous) for a few seconds after it lands, so the new cover slides in
    /// from that side like a carousel when the player sends it.
    private(set) var coverSlide = 0
    @ObservationIgnored private var coverSlideTask: Task<Void, Never>?
    /// Finger travel that pulls the neighbouring song half way in (the commit point). The pull resists more the
    /// further it goes, like stretching a band: progress = 1 - 1 / (1 + travel / skipDistance), so the content leads
    /// the fingers a little at first and trails them more and more toward the commit point; it never gets all the way
    /// in under the fingers (the landing spring does that).
    static let skipDistance: Double = 135
    /// Swiping hidden media back: the peek's colour gathers into the artwork (`PeekMorph`), so the real artwork
    /// waits until it has.
    private(set) var morphFromPeek: Date?
    @ObservationIgnored private var morphTask: Task<Void, Never>?
    private(set) var wingsFit = false
    private(set) var eventWingsFit = false
    private(set) var event: IslandEvent?
    /// The AirPods case that's open beside the Mac, and whether its card was sent away for this opening.
    private(set) var earbuds: EarbudsReading?
    @ObservationIgnored private var earbudsDismissed = false
    @ObservationIgnored private var earbudsTask: Task<Void, Never>?
    /// This opening's 25 s have started (until the lid closes), so a case that moves off and back doesn't restart them.
    @ObservationIgnored private var earbudsTiming = false
    static let earbudsSeconds: Double = 25
    private(set) var accessory: AccessoryAlert?
    @ObservationIgnored private var accessoryTask: Task<Void, Never>?
    /// Shazam listening or showing what it found (DESIGN.md "Shazam").
    private(set) var shazam: ShazamState?
    @ObservationIgnored private let shazamListener = ShazamListener()
    @ObservationIgnored private var shazamTask: Task<Void, Never>?
    /// Two fingers dragging Shazam in from the side over the idle notch (DESIGN.md "Shazam", "Pulling it in").
    private(set) var shazamPull: ShazamPull?
    @ObservationIgnored private var pullSpring: ValueSpring?
    /// Finger travel that pulls the mark half way, its commit point. Like the skip, the pull resists more the further
    /// it goes: progress = 1 - 1 / (1 + travel / shazamPullDistance).
    static let shazamPullDistance: Double = 120
    /// Two fingers up or down over Shazam listening: stopping it follows them (DESIGN.md "Shazam", "Stopping it").
    private(set) var shazamDrag: ShazamDrag?
    @ObservationIgnored private var dragSpring: ValueSpring?
    static let shazamDragDistance: Double = 90
    /// A two-finger swipe up or down following the fingers (2.0): the island stretches open or folds in as they move,
    /// and it acts only on lift, past half way or flicked (DESIGN.md "Gestures", "Tracked up and down").
    private(set) var liveSwipe: LiveSwipe?
    @ObservationIgnored private var liveSpring: ValueSpring?
    /// Finger travel to the commit point (half way): progress = 1 - 1 / (1 + travel / swipeDistance).
    static let swipeDistance: Double = 85
    private(set) var progress: ConnectionProgress?
    @ObservationIgnored private var progressTask: Task<Void, Never>?
    @ObservationIgnored private var progressAction: (() -> Void)?
    /// A join that needs the password, a second in: "Hover to enter the password" under the error (2.0).
    private(set) var passwordHint = false
    @ObservationIgnored private var passwordHintTask: Task<Void, Never>?
    /// The password card, open (2.0): the failed join hovered. It has the keyboard while it shows.
    private(set) var passwordPrompt: WiFiPasswordPrompt?
    @ObservationIgnored private var passwordLeaveTask: Task<Void, Never>?
    /// The Mac is locked with the screen on: the island shows the closed padlock in the wings.
    private(set) var lockScreen = false
    /// On the lock screen, the scan waits for Command+Shift: "⌘⇧" in the left wing, and now and then the wide bar
    /// grows a short body that spells it out (`lockHintFull`).
    private(set) var lockHint = false
    private(set) var lockHintFull = false
    /// Banners taken into the notch (DESIGN.md "Notifications"), newest first. They stack while they keep arriving and
    /// all go together 5 s after the last one (or from the list, one by one).
    /// whether a swipe down opened the taller card.
    private(set) var notifications: [NotificationItem] = []
    var notification: NotificationItem? { notifications.first }
    var notificationCount: Int { notifications.count }
    @ObservationIgnored private var notificationTask: Task<Void, Never>?
    /// The banner's own Show / Close, and the card running out (NotificationWatcher).
    @ObservationIgnored var notificationShow: ((NotificationItem) -> Void)?
    @ObservationIgnored var notificationClose: ((NotificationItem) -> Void)?
    @ObservationIgnored var notificationExpired: ((NotificationItem) -> Void)?
    /// One of the banner's own buttons (Approve, Deny, Remind Me…), by name.
    @ObservationIgnored var notificationAction: ((NotificationItem, String) -> Void)?
    static let notificationSeconds: Double = 5
    static let notificationAfterHover: Double = 3
    var enrolment: EnrolmentModel?
    var scan: ScanModel?

    // Modules the expanded panel reads from.
    var power: PowerMonitor?
    var levels: LevelsController?
    var updater: Updater?
    var wifi: WiFiController?
    var bluetooth: BluetoothController?
    var display: DisplayToggles?
    var airdrop: AirDropController?
    var sidecar: SidecarController?
    var mediaMonitor: MediaMonitor?
    var messages: MessagesStore?
    /// Search in the notch (DESIGN.md "Search").
    let search = SearchModel()
    /// The page the notification list was opened from (the pill), to go back to.
    @ObservationIgnored private var notificationReturnPage: ExpandedPage?
    /// The row of the notification list that's open: its whole message and its buttons (DESIGN.md "The list").
    private(set) var openNotificationID: UUID?
    /// Search took over the open panel (a letter typed there), so the shape is already out.
    private(set) var searchFromPanel = false
    /// Lists scrolling in the panel, where they are (top-left window points) and whether they're at either end
    /// (DESIGN.md "Gestures", "Over a list").
    /// A slider in the open panel under this point (top-left window points), for two fingers to move it.
    func slider(at p: CGPoint) -> PanelSliders.Slider? {
        guard expanded else { return nil }
        return PanelSliders.shared.slider(at: p)
    }

    func scrollRegion(at p: CGPoint) -> PanelScrollRegions.Region? {
        guard expanded else { return nil }
        return PanelScrollRegions.shared.region(at: p)
    }

    let animator = IslandAnimator()
    @ObservationIgnored var onExpandedChange: ((Bool) -> Void)?
    /// Decides wings vs chin (menu bar width check). nil or false means chin.
    @ObservationIgnored var layoutCheck: (() -> Bool)?
    @ObservationIgnored var eventLayoutCheck: (() -> Bool)?
    /// The menu bar has room for the panel itself (DESIGN.md "Flush panel").
    @ObservationIgnored var panelLayoutCheck: (() -> Bool)?
    /// The panel opened flush with the top, with no stem. Decided as it opens and kept until it opens again, so it
    /// never changes shape under the pointer.
    private(set) var flushPanel = false
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var leaveTask: Task<Void, Never>?
    @ObservationIgnored private var chargeTask: Task<Void, Never>?
    @ObservationIgnored private var levelTask: Task<Void, Never>?
    /// When the panel last opened or closed. Connection notices are passive: none while the panel is open or just
    /// after, when what connected is most likely what the user just picked there.
    @ObservationIgnored private var lastInUse = Date.distantPast
    static let quietAfterUse: TimeInterval = 6
    @ObservationIgnored private var unlockTask: Task<Void, Never>?
    @ObservationIgnored private var mediaStaleTask: Task<Void, Never>?
    @ObservationIgnored private var lockHintTask: Task<Void, Never>?

    // MARK: Derived

    var mediaVisible: Bool { media != nil && mediaFresh && !mediaHidden && media?.bundleID != frontBundleID }
    /// The expanded panel shows the media page only for actively playing media.
    var mediaPlaying: Bool { media?.playing == true }

    /// 300 pt for the Wi-Fi and Bluetooth lists, 216 pt otherwise; the shape animates between them.
    var expandedBodyHeight: CGFloat {
        pageBodyHeight + (showsNotificationPill ? IslandLayout.notificationPillHeight : 0)
    }

    /// Flush, the controls' header row sits in the band beside the camera, so their page moves up by this much and
    /// the panel is that much shorter. Other pages keep their layout under the band.
    /// Flush, the pointer is behind the camera, which opens Settings when clicked: the controls' header row fades and
    /// "Click to open ⚙ Settings" shows on each side of it (DESIGN.md "Flush panel").
    var settingsHover = false

    /// Where the camera's area opens Settings: the panel is open flush on the controls (or one of their pages).
    var notchOpensSettings: Bool {
        expanded && flushLift > 0 && geometry?.mode == .notch
            && (expandedPage == .displaySound || expandedPage == .media)
    }

    var flushLift: CGFloat {
        guard flushPanel, [.media, .displaySound].contains(expandedPage), let g = geometry else { return 0 }
        return g.height / 2 + 29 // the header (26 tall, 16 below the band) centred in the band instead
    }

    /// Waiting notifications show as a pill at the top of the panel's own pages (DESIGN.md "Notifications", "In the panel").
    var showsNotificationPill: Bool {
        expanded && !notifications.isEmpty && [.media, .displaySound].contains(expandedPage)
    }

    /// The page itself, under the pill: its own height, grown or shrunk to fit what's in it (`reportPanelFit`), up to
    /// 60% of the screen. Search sizes itself.
    var pageBodyHeight: CGFloat {
        let base = basePageBodyHeight
        guard expandedPage != .search, pageFitKey == currentPageKey, pageFit != 0 else { return base }
        let top = geometry?.maxBodyHeight ?? IslandLayout.expandedListBodyHeight
        return min(max(base + pageFit, min(base, IslandLayout.minFittedBodyHeight)), max(base, top))
    }

    // MARK: Pages fit their content (2.0, owner 2026-12-03)

    /// How much taller (or shorter) than its own height the open page wants to be, and the page that was measured.
    private var pageFit: CGFloat = 0
    private var pageFitKey = ""
    /// Which page is open, down to the item inside it (a network's page, a device's).
    private var currentPageKey: String { "\(expandedPage)|\(controlDetail.map { "\($0)" } ?? "-")|\(controlItem ?? "-")" }

    /// A page's list measured itself: `content` is everything in it, `visible` the height it was given. The panel
    /// grows or shrinks by the difference, so the page shows all of it and scrolls only past the limit. The page is
    /// laid out again at the new height, which then measures the same, so it settles in one step.
    func reportPanelFit(content: CGFloat, visible: CGFloat) {
        // Nothing laid out yet (a list between scans, a page still arriving) is no reason to fold the panel up.
        guard expanded, expandedPage != .search, content >= 1, visible >= 0 else { return }
        let key = currentPageKey
        if key != pageFitKey { pageFitKey = key; pageFit = 0 }
        let delta = (content - visible).rounded()
        guard abs(delta) > 1 else { return }
        let base = basePageBodyHeight
        let top = geometry?.maxBodyHeight ?? IslandLayout.expandedListBodyHeight
        let shown = pageBodyHeight
        // Already at the limit and still more: it scrolls. Already as short as it gets: it stays.
        let next = min(max(shown + delta, min(base, IslandLayout.minFittedBodyHeight)), max(base, top))
        guard abs(next - shown) > 1 else { return }
        pageFit = next - base
        refresh()
    }

    /// A page's fit is only good while it shows: one opened again starts from its own height and measures itself
    /// afresh (a page kept mounted, like the Wi-Fi list, would otherwise come back at a stale height and never
    /// re-measure, since its content didn't change).
    private func forgetPanelFit() { pageFit = 0; pageFitKey = "" }

    /// Each page's own height, before fitting.
    private var basePageBodyHeight: CGFloat {
        if expandedPage == .notifications {
            return NotificationList.height(rows: notifications.count, open: notifications.first { $0.id == openNotificationID })
        }
        if expandedPage == .messages || expandedPage == .inbox { return IslandLayout.messagesBodyHeight }
        if expandedPage == .search { return search.bodyHeight }
        guard expandedPage == .displaySound else { return IslandLayout.expandedBodyHeight }
        switch controlDetail {
        case .wifi?, .bluetooth?, .sound?: return IslandLayout.expandedListBodyHeight
        case .display?:
            // Extended brightness on: its card goes under the slider.
            let xdr = (levels?.brightnessExtra ?? 0) > 0 ? IslandLayout.xdrCardRow : 0
            return (levels?.keyboardAvailable == true ? IslandLayout.expandedDisplayBodyHeight : IslandLayout.expandedBodyHeight) + xdr
        case .battery?: return IslandLayout.expandedBatteryBodyHeight
        case .update?: return updater.map { UpdatePage.bodyHeight($0.releaseNotes) } ?? IslandLayout.expandedBodyHeight
        case nil: return IslandLayout.controlsBodyHeight
        default: return IslandLayout.expandedBodyHeight
        }
    }

    /// Bezel mode (no notch): a card floating on screen can't stay up all the time, so the constant ones (music while
    /// it plays, the padlock while locked) are left out; only what comes and goes shows.
    private var floating: Bool { geometry?.floating == true }

    var content: IslandContent? {
        if let unlockStart { return .unlock(start: unlockStart) }
        if lockScreen && (!floating || (lockHint && lockHintFull)) { return .locked } // floating: only the ⌘⇧ reminder
        if let level { return .level(level) }
        if let notification { return .notification(notification) }
        if let shazam { return .shazam(shazam) }
        if let earbuds { return .earbuds(earbuds) }
        if let accessory { return .accessory(accessory) }
        if let progress { return .progress(progress) }
        if let event { return .event(event) }
        if let charge { return .charge(charge) }
        if mediaVisible && !floating { return .media }
        return nil
    }

    private var compactLayout: Presentation { wingsFit ? .wings : .chin }

    /// Volume or brightness changed while something that outranks it is showing (the unlock, the lock screen, the
    /// face scan): instead of the change going unseen, the island grows a row under what's showing for the level
    /// (DESIGN.md "Volume and brightness").
    /// The level just left the row under the unlock (or the lock bar, or the scan) for a place of its own: its icon,
    /// bar and number glide across instead of fading out and back in.
    private(set) var levelLeftTray = false
    @ObservationIgnored private var hadTray = false

    var levelTray: LevelState? {
        guard let level, !expanded, !paused else { return nil }
        if base == .enrol { return nil }
        if base == .scan { return level }
        switch content {
        case .unlock?, .locked?: return level
        default: return nil
        }
    }

    var presentation: Presentation {
        // Enrolment and the face scan can't be interrupted by hover or clicks.
        if let b = base, b == .enrol || b == .scan {
            // Once the check starts flying, the scan folds up into the wide bar, which then holds the check
            // (left) and the opening padlock (right) for a moment.
            if b == .scan, scan?.flown == true { return .lockWings }
            return b
        }
        if expanded { return .expanded }
        if passwordPrompt != nil, !lockScreen { return .passwordCard }
        if let c = content {
            if case .level = c { return wingsFit ? .levelWings : .chin } // wide bar with the step bar below when it fits
            if case .locked = c { return lockHint && lockHintFull ? .lockHint : .lockWings } // no menus here: always the wide bar
            if case .unlock = c { return wingsFit ? .lockWings : .chin }
            if case .progress = c { return wingsFit ? .levelWings : .chin } // the step goes in the body
            if case .event(let e) = c, e.kind == .hotspot { return wingsFit ? .levelWings : .chin } // the name goes in the body
            // Hovered with more to say (2.0 "hover for more"): the wide bar with the name and the line in its body.
            if case .event(let e) = c, pointerInside, e.more != nil, wingsFit { return .levelWings }
            if case .event = c { return eventWingsFit ? .eventWings : .chin } // names need the wide bar or the chin
            if case .charge(let ch) = c, ch.offersLowPower { return wingsFit ? .levelWings : .chin } // the button goes in the body
            // Plugged in and hovered (2.0): the charger's line in the body under the wings.
            if case .charge(let ch) = c, ch.kind == .connected, pointerInside, wingsFit, chargerSummary != nil { return .levelWings }
            // A charging rule holding, hovered: what it's doing in the body (Charging rules, 2.0).
            if case .charge(let ch) = c, ch.kind == .held, pointerInside, wingsFit { return .levelWings }
            if case .earbuds = c { return .earbuds }
            if case .accessory = c { return .earbuds } // the same card
            if case .shazam = c { return .shazam } // sized in targetMetrics: the bar, the chin, or the song's card
            // Hovered: the card. Otherwise the wide bar with the text in its body, or the chin.
            if case .notification = c { return pointerInside ? .notification : (wingsFit ? .levelWings : .chin) }
            // Media under the pointer (or mid-swipe): the wide bar, with the song's name in its body.
            if case .media = c, wingsFit, geometry?.mode == .notch, pointerInside || skip != nil { return .levelWings }
            return compactLayout
        }
        if let base { return base }
        if pointerInside, quickInfo { return wingsFit ? .quickBar : .quickChin }
        return pointerInside ? .peek : .closed
    }

    // MARK: Quick info (DESIGN.md "Quick info")

    static let quickInfoKey = "quickInfoOnHover"
    /// The pointer has rested on an idle notch: it shows the time, battery, Wi-Fi and Bluetooth.
    private(set) var quickInfo = false
    /// The panel opened from quick info: its pieces glide into their places instead of fading in.
    private(set) var expandedFromQuickInfo = false

    /// Nothing else would show under the pointer: no content, the notch itself. Hidden music doesn't stop it (owner,
    /// 2026-11-25): its peek glow shows at the bottom of quick info.
    private var quickInfoAllowed: Bool {
        guard UserDefaults.standard.object(forKey: Self.quickInfoKey) as? Bool ?? true else { return false }
        guard let g = geometry, g.mode == .notch, !paused, !expanded, base == nil, content == nil else { return false }
        return true
    }

    /// The panel closing ends its hotspot browsing, unless quick info already came up under the pointer and shows the
    /// hotspot's phone: the panel's page disappears after its fade, by when quick info has asked for the same browsing,
    /// and stopping it then would take the phone's signal and battery away until the next hover. Its own minute runs on.
    func stopPanelHotspotBrowsing() {
        if quickInfo, wifi?.hotspot == true { wifi?.browseHotspots(); return }
        wifi?.stopBrowsingHotspots()
    }

    /// The pointer over an idle notch shows it at once, in place of the peek (owner, 2026-11-21: a quick peek).
    private func updateQuickInfo() {
        if pointerInside && quickInfoAllowed {
            guard !quickInfo else { return }
            wifi?.refresh(); bluetooth?.refresh()
            // On a phone's hotspot: look for the phone, for its signal and battery beside the network's name.
            if wifi?.hotspot == true { wifi?.browseHotspots() }
            quickInfo = true
        } else if !pointerInside {
            quickInfo = false
        }
    }

    /// Media swiped away and the pointer over the notch: the peek takes the album's colours (DESIGN.md "Media peek").
    var showsMediaPeek: Bool {
        geometry?.mode == .notch && mediaHidden && media != nil && mediaFresh && pointerInside && content == nil
            && !expanded && base == nil
    }

    /// The peek's colours, from the artwork.
    var peekColors: [Color] { ArtworkPalette.colors(media?.artwork) }

    // MARK: Geometry and layout

    func setGeometry(_ g: NotchGeometry?) {
        geometry = g
        animator.floating = g?.floating == true
        animator.screenFrame = g?.screenFrame
        animator.notch = g.flatMap { $0.mode == .notch ? (Double($0.width), Double($0.height)) : nil }
        recomputeLayout()
        if let m = targetMetrics() { animator.snap(to: m) }
    }

    /// The front app or the Space changed. The menu bar width check (Accessibility calls into the new front app) only runs
    /// while something is showing or hovered, and a moment later, once the new menu bar has been laid out; while the
    /// island is idle it is only marked out of date and measured when something next needs it.
    func appSwitched(_ bundleID: String?, space: Bool = false) {
        LayoutChecker.invalidate()
        if !space { setFrontApp(bundleID) }
        layoutStale = true
        layoutTask?.cancel()
        guard content != nil || pointerInside || base != nil else { return }
        layoutTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.recomputeLayout()
        }
    }
    @ObservationIgnored private var layoutTask: Task<Void, Never>?
    /// An app switch left the width check unrun (nothing was showing).
    @ObservationIgnored private var layoutStale = false

    private func recomputeLayoutIfStale() { if layoutStale { recomputeLayout() } }

    /// Re-run the menu bar width check (app switch, event start, display change).
    func recomputeLayout(force: Bool = false) {
        layoutStale = false
        let fits = layoutCheck?() ?? false
        let eventFits = eventLayoutCheck?() ?? false
        guard force || fits != wingsFit || eventFits != eventWingsFit else { return }
        wingsFit = fits
        eventWingsFit = eventFits
        if !force { refresh() }
    }

    private func targetMetrics() -> IslandMetrics? {
        guard let g = geometry else { return nil }
        var m = presentation.metrics(notchWidth: g.width, notchHeight: g.height, bodyHeight: Double(expandedBodyHeight))
        if presentation == .expanded, flushPanel {
            // No stem: the panel's own width from the top edge down, its top corners flaring into the edge.
            m.sw = IslandLayout.expandedWidth
            m.bw = m.sw
            m.bh = Double(expandedBodyHeight - flushLift)
            m.tr = 0
            m.ic = 0
        }
        if case .notification(let n)? = content, presentation != .expanded {
            // Two or more: a little deeper, for the one tucked under it. The card makes room for the banner's buttons.
            // The text decides the height, up to a limit: the island grows downward so it needn't be hovered to be read.
            switch presentation {
            case .notification:
                // The card widens for its buttons and long text (2.0, owner 2026-12-01), and its height follows that width.
                let w = NotificationText.cardWidth(n, reply: canReply(n), buttons: notificationHasButtons(n))
                m.bw = Double(w)
                m.bh = Double(NotificationText.cardBody(n, width: w))
            case .levelWings: m.bh = Double(NotificationText.barBody(n, notchWidth: g.width))
            case .chin: m.bh = Double(NotificationText.chinBody(n, more: notifications.count >= 3))
            default: break
            }
            if notifications.count > 1 { m.bh += Double(IslandLayout.notificationStackDepth) }
            if presentation == .notification, notificationHasButtons(n) { m.bh += Double(IslandLayout.notificationActionsHeight) }
        }
        if case .event(let e)? = content, presentation == .levelWings, e.kind != .hotspot { m.bh = e.moreHeight }
        if presentation == .passwordCard, passwordPrompt?.network.enterprise == true { m.bh += IslandLayout.passwordCardUsernameRow }
        if showsPasswordHint, presentation == .levelWings || presentation == .chin { m.bh += IslandLayout.passwordHintLine }
        if presentation == .quickChin, !QuickInfoView.showsBluetooth(self) { m.bh -= IslandLayout.quickChinLine }
        if presentation == .quickBar, QuickInfoView.showsBluetooth(self) { m.bh += IslandLayout.quickBarLine }
        if case .shazam(let s)? = content, presentation == .shazam {
            typealias L = IslandLayout
            if s.song != nil {
                m = IslandMetrics(sw: Double(g.width), sh: Double(g.height), bw: L.shazamCardWidth, bh: L.shazamCardHeight, tr: 16, br: 22, ic: 10)
            } else if !wingsFit {
                m = Presentation.chin.metrics(notchWidth: g.width, notchHeight: g.height)
            }
        }
        if levelTray != nil {
            // At least the wide bar's width, so the level row has the room it has on its own.
            let w = Double(g.width) + IslandLayout.wingsExtra
            if m.sw >= m.bw { m.sw = max(m.sw, w); m.bw = m.sw } // the wide bar; the chin keeps its own width
            m.bh += Double(IslandLayout.levelTrayHeight)
            m.br = max(m.br, 18)
        }
        switch g.mode {
        case .notch: return m
        case .menuBar: return Self.underMenuBar(m, presentation)
        case .bezel: return Self.floating(m, presentation, floatTop: Double(g.floatTop))
        }
    }

    /// Bezel mode: a card as wide as its body floating `floatTop` down (10 pt under the menu bar), tucked above the
    /// top edge when idle, and the orb, a drop hanging from the edge down to that height, while the pointer is in the
    /// strip under the camera (`.peek`).
    static func floating(_ m: IslandMetrics, _ p: Presentation, floatTop: Double) -> IslandMetrics {
        switch p {
        case .closed: return IslandMetrics(sw: 46, sh: 22, bw: 46, bh: 0, tr: 0, br: 11, ic: 0, y: -40)
        case .peek: return IslandMetrics(sw: 30, sh: floatTop + 30, bw: 30, bh: 0, tr: 0, br: 15, ic: 0, y: 0)
        default:
            let w = max(m.sw, m.bw)
            // The panel and enrolment had the notch's height above their content; floating, a margin is enough.
            let top = p == .expanded || p == .enrol ? Double(IslandLayout.floatingContentTop) : m.sh
            let h = top + m.bh
            return IslandMetrics(sw: w, sh: top, bw: w, bh: m.bh, tr: 0, br: min(m.br, h / 2), ic: 0, y: floatTop)
        }
    }

    /// Without a notch there is nothing to hide the stem behind, so the island is a plain card hanging from the
    /// menu bar: as wide as its body, no inner curves, and nothing at all when idle (it grows out of the bar).
    static func underMenuBar(_ m: IslandMetrics, _ p: Presentation) -> IslandMetrics {
        if p == .closed || p == .peek { return IslandMetrics(sw: m.sw, sh: 0, bw: m.sw, bh: 0, tr: 0, br: 0, ic: 0) }
        let w = max(m.sw, m.bw)
        return IslandMetrics(sw: w, sh: m.sh, bw: w, bh: m.bh, tr: 0, br: m.br, ic: 0)
    }

    func refresh() {
        updateQuickInfo()
        let tray = levelTray != nil
        if level == nil { if levelLeftTray { levelLeftTray = false } }
        else if hadTray && !tray { levelLeftTray = true }
        else if tray, levelLeftTray { levelLeftTray = false }
        hadTray = tray
        // Search's height follows the results without a bounce, and mid-opening only its target moves.
        if let m = targetMetrics() { animator.go(to: m, smoothHeight: expanded && expandedPage == .search) }
        animator.setSwell(hoverSwell)
    }

    /// With the pointer over something showing, the island swells a little (DESIGN.md "Hover"). It rides on top of
    /// the shape's own motion, so it answers straight away even mid-morph. The closed notch has its own peek shape,
    /// and the panel, scan and enrolment don't swell.
    private var hoverSwell: IslandMetrics {
        // The launch: the notch breathes out once (`playLaunch`).
        if launching, geometry?.mode == .notch {
            return IslandMetrics(sw: 16, sh: 5, bw: 16, bh: 0, tr: 0, br: 3, ic: 0)
        }
        guard pointerInside, !paused, geometry?.mode == .notch else { return .zero }
        let w = IslandLayout.hoverSwellWidth, h = IslandLayout.hoverSwellHeight
        switch presentation {
        case .wings, .lockWings, .eventWings:
            return IslandMetrics(sw: w, sh: h, bw: w, bh: 0, tr: 0, br: 2, ic: 0)
        case .levelWings, .lockHint, .quickBar:
            return IslandMetrics(sw: w, sh: 0, bw: w, bh: h, tr: 0, br: 2, ic: 0)
        case .shazam:
            return wingsFit && shazam?.song == nil ? IslandMetrics(sw: w, sh: 0, bw: w, bh: h, tr: 0, br: 2, ic: 0)
                : IslandMetrics(sw: 0, sh: 0, bw: w + 2, bh: h + 1, tr: 0, br: 2, ic: 0)
        case .chin, .notification, .quickChin, .earbuds:
            return IslandMetrics(sw: 0, sh: 0, bw: w + 2, bh: h + 1, tr: 0, br: 2, ic: 0)
        default:
            return .zero
        }
    }

    // MARK: Launch (2.0)

    static let launchKey = "launchAnimation"
    /// The notch breathing out while the app starts.
    private(set) var launching = false

    /// The app is ready: the notch breathes out on Bouncy and back on Island (the thread of light that ran round its
    /// edge was taken out, owner 2026-12-01: it showed as white artifacts). Not after an update (that says "Updated to"), not
    /// with the panel or anything else showing, and not when turned off in Settings.
    func playLaunch() {
        guard UserDefaults.standard.object(forKey: Self.launchKey) as? Bool ?? true,
              geometry?.mode == .notch, !expanded, content == nil else { return }
        launching = true
        refresh()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            self?.launching = false
            self?.refresh()
        }
    }

    // MARK: Pointer and hit testing

    func isOverIsland(globalPoint: CGPoint) -> Bool {
        guard let g = geometry, !paused else { return false }
        let p = g.panelPoint(fromGlobal: globalPoint)
        let m = animator.metrics
        let slop = 2.0
        if g.floating {
            // The card where it floats, or the hover strip in the middle of the menu bar, under the camera.
            let w = NotchGeometry.panelWidth
            let card = CGRect(x: w / 2 - m.width / 2 - slop, y: m.y - slop, width: m.width + 2 * slop, height: m.height + 2 * slop)
            let strip = CGRect(x: w / 2 - NotchGeometry.hoverStripWidth / 2, y: 0, width: NotchGeometry.hoverStripWidth, height: g.menuBarHeight)
            return (m.y > -1 && card.contains(p)) || (!expanded && strip.contains(p))
        }
        if g.virtual && m.height < 1 { return false } // nothing showing under the menu bar
        let rect = CGRect(x: NotchGeometry.panelWidth / 2 - m.width / 2 - slop, y: -slop,
                          width: m.width + 2 * slop, height: m.height + slop)
        return rect.contains(p)
    }

    /// Whether the panel should take the mouse at this point. Same as `isOverIsland`, except that without a notch the
    /// hover strip (260 pt wide, the menu bar's height) only *shows* the orb: only the orb itself takes the pointer,
    /// so the rest of the strip stays clickable for the app underneath (a Chrome tab's close button in full screen).
    /// The orb's box is fixed, not the animated shape, so a scroll or click on it works as it reaches down.
    func isInteractive(globalPoint: CGPoint) -> Bool {
        guard let g = geometry, !paused else { return false }
        guard g.floating, !expanded else { return isOverIsland(globalPoint: globalPoint) }
        let p = g.panelPoint(fromGlobal: globalPoint)
        let m = animator.metrics
        let slop = 2.0
        let w = NotchGeometry.panelWidth
        let card = CGRect(x: w / 2 - m.width / 2 - slop, y: m.y - slop, width: m.width + 2 * slop, height: m.height + 2 * slop)
        if m.y > -1 && card.contains(p) { return true }
        let orb = CGRect(x: w / 2 - 22, y: 0, width: 44, height: Double(g.floatTop) + 34)
        return orb.contains(p)
    }

    func pointerMoved(inside: Bool) {
        guard inside != pointerInside else { return }
        if inside { recomputeLayoutIfStale() }
        pointerInside = inside
        updateQuickInfo()
        if let s = shazam, !s.listening, !expanded {
            // Hovering the result keeps it; leaving gives it a little longer.
            if inside { shazamTask?.cancel() } else { armShazam(3) }
        }
        if charge != nil, !expanded { power?.watchDetails(inside, owner: "chargeHover") }
        if inside, !expanded, passwordPrompt == nil, let net = failedForPassword { openPasswordPrompt(net) }
        if passwordPrompt != nil { if inside { passwordLeaveTask?.cancel() } else { armPasswordLeave() } }
        if let e = event, !expanded {
            // Hovering keeps an event (and shows its more); leaving gives it two more seconds.
            if inside { eventTask?.cancel() } else {
                eventTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, self?.event == e else { return }
                    self?.event = nil
                    self?.refresh()
                }
            }
        }
        if !notifications.isEmpty, !expanded {
            // Hovering pauses them; leaving gives them a little longer.
            if inside { notificationTask?.cancel() } else { armNotification(Self.notificationAfterHover) }
        }
        if inside {
            leaveTask?.cancel()
        } else if expanded && expandedPage != .messages && expandedPage != .search {
            // Search is driven from the keyboard, and a conversation is being read and typed in (its right-click menu
            // and the emoji picker sit outside the panel): both stay when the pointer leaves.
            leaveTask = Task { [weak self] in
                // A slider or the timeline dragged out past the edge: the second starts once the button is let go.
                while NSEvent.pressedMouseButtons & 1 != 0, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                self?.collapse()
            }
        }
        refresh()
    }

    // MARK: Actions

    private var locked: Bool { base == .enrol || base == .scan }

    /// Click: opens the panel (Display and Sound if a level bar was showing, else media if it is). A result with a
    /// button (the update's "What's new") does that instead.
    func click() {
        if passwordPrompt != nil, !expanded { return } // the card's own fields and buttons take its clicks
        if case .shazam? = content, !expanded { shazamClicked(); return }
        if earbuds != nil, !expanded, notification == nil { dismissEarbuds(); return }
        if accessory != nil, earbuds == nil, !expanded, notification == nil { dismissAccessory(); return }
        if let n = notification, !expanded {
            // A Messages one opens as its conversation; if it can't be found, in Messages as usual.
            openConversation(n) { [weak self] in self?.removeNotification(n, .shown) }
            return
        }
        if case .charge(let ch)? = content, ch.offersLowPower, !expanded {
            turnOnLowPower()
            return
        }
        if progress?.state == .done, let action = progressAction {
            progressTask?.cancel(); progress = nil; progressAction = nil
            refresh()
            action()
            return
        }
        expand()
    }

    func expand() {
        guard !expanded, !locked else { return }
        recomputeLayoutIfStale()
        // From quick info, its pieces glide into the panel (DESIGN.md "Quick info").
        expandedFromQuickInfo = presentation == .quickBar || presentation == .quickChin
        // Always the panel's own page; waiting notifications ride along as a pill at its top.
        expandedPage = (level == nil && mediaPlaying) ? .media : .displaySound
        levels?.refresh()
        power?.refresh()
        display?.refresh()
        airdrop?.refresh()
        bluetooth?.refresh()
        wifi?.refresh()
        setExpanded(true)
    }

    func collapse() {
        guard expanded else { return }
        chatOpening?.cancel(); chatOpening = nil // a conversation still being found doesn't open the panel again
        setExpanded(false)
    }

    private func setExpanded(_ value: Bool) {
        // The list closing: what's left stays in Notification Center.
        if !value, expandedPage == .notifications { endAllNotifications(.expired, refreshing: false) }
        if !value, expandedPage == .search { search.end() }
        if !value, expandedPage == .messages { messages?.close() }
        // Notifications left waiting under the pill show again briefly, then time out as usual.
        if !value, !notifications.isEmpty { armNotification(Self.notificationAfterHover) }
        if value { notificationTask?.cancel() }
        if value { flushPanel = geometry?.mode == .notch && panelLayoutCheck?() == true }
        if !value { notificationReturnPage = nil; openNotificationID = nil; expandedFromQuickInfo = false; quickInfo = false }
        // The panel opening takes over from the password card (its own Wi-Fi page can take the password too).
        if value, passwordPrompt != nil { passwordLeaveTask?.cancel(); passwordPrompt = nil; progressTask?.cancel(); progress = nil }
        expanded = value
        lastInUse = Date()
        if value { eventTask?.cancel(); event = nil }
        controlDetail = nil
        if !value { power?.watchDetails(false) }
        leaveTask?.cancel()
        onExpandedChange?(value)
        refresh()
    }

    // MARK: Search

    /// The search shortcut: opens search, or closes it when it's open.
    func toggleSearch() {
        if expanded && expandedPage == .search { collapse() } else { openSearch() }
    }

    /// Opens search, from the shortcut or with a letter typed in the open panel (DESIGN.md "Search", "From the panel").
    func openSearch(initial: String = "") {
        guard !locked, !paused, !lockScreen, geometry != nil else { return }
        search.close = { [weak self] in self?.collapse() }
        search.controls.store = self
        // A contact's Message: their conversation in the notch, when there is one.
        search.openConversation = { [weak self] handles, otherwise in
            guard let self, UserDefaults.standard.object(forKey: MessagesStore.enabledKey) as? Bool ?? true,
                  let m = self.messages, m.available, !handles.isEmpty else { return false }
            self.openChat(finding: { await m.findChat(forHandles: handles) }, otherwise: otherwise)
            return true
        }
        search.onChange = { [weak self] in
            guard let self, self.expanded, self.expandedPage == .search else { return }
            self.refresh()
        }
        if expanded {
            if expandedPage == .search { search.text = initial.isEmpty ? search.text : search.text + initial; return }
            if expandedPage == .messages { messages?.close() }
            if expandedPage == .notifications { endAllNotifications(.expired, refreshing: false) }
            searchFromPanel = true
            controlDetail = nil
            leaveTask?.cancel()
            search.begin(initial)
            expandedPage = .search
            onExpandedChange?(true) // the panel takes the keyboard
            refresh()
        } else {
            searchFromPanel = false
            search.begin(initial)
            expandedPage = .search
            setExpanded(true)
        }
    }

    /// The panel steps down under Emoji & Symbols while it's open (the island sits above nearly everything, the picker
    /// included). Set by the notch controller.
    @ObservationIgnored var onCharacterPalette: (() -> Void)?

    func showCharacterPalette() {
        NSApp.orderFrontCharacterPalette(nil)
        onCharacterPalette?()
    }

    /// A key pressed while the panel has the keyboard. True when it was used here and goes no further.
    func handleKey(_ key: KeyPress) -> Bool {
        if !expanded, passwordPrompt != nil { return passwordKey(key) }
        guard expanded, !locked else { return false }
        // ⌃⌘Space: Emoji & Symbols, as in any app (Islet has no Edit menu to give it the shortcut).
        if key.control, key.command, key.code == KeyPress.space, expandedPage == .search {
            showCharacterPalette()
            return true
        }
        if expandedPage == .search { return searchKey(key) }
        // A letter typed in the open panel starts a search with it.
        if Feature.search.isOn, !key.inTextField, key.plainText, let c = key.characters, c != " " {
            openSearch(initial: c)
            return true
        }
        return false
    }

    private func searchKey(_ key: KeyPress) -> Bool {
        switch key.code {
        case KeyPress.down: if key.command { search.jumpSection(1) } else { search.moveVertical(1) }; return true
        case KeyPress.up: if key.command { search.jumpSection(-1) } else { search.moveVertical(-1) }; return true
        case KeyPress.left, KeyPress.right:
            // Along the recent apps; with text, the cursor in the field.
            guard search.isEmpty else { return false }
            search.moveAcross(key.code == KeyPress.right ? 1 : -1); return true
        case KeyPress.returnKey, KeyPress.enter: search.activate(reveal: key.command); return true
        case KeyPress.escape:
            if search.isEmpty { collapse() } else { search.text = "" }
            return true
        case KeyPress.tab: search.complete(); return true
        default: break
        }
        // No Edit menu in an agent app: the editing shortcuts go to the field by hand.
        if key.command, !key.control, let c = key.charactersIgnoringModifiers?.lowercased() {
            switch c {
            case "c" where !key.fieldHasSelection: return search.copySelected()
            case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
            case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
            case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            case "z": return NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
            default: return false
            }
        }
        // Letters typed before the field has the cursor are kept here, in order (DESIGN.md "Typing while it opens").
        if !search.fieldReady {
            if key.code == KeyPress.delete { if !search.text.isEmpty { search.text.removeLast() }; return true }
            if key.plainText, let c = key.characters { search.text += c; return true }
        }
        return false
    }

    /// With the panel open, a swipe up closes it only from the notch itself (top-left window points), where nothing is
    /// ever drawn; anywhere else in the panel the fingers scroll what's under them. Without a notch, from the panel's
    /// top strip. Closed, the whole island takes it as before.
    func swipeUpAllowed(at p: CGPoint) -> Bool {
        guard expanded, let g = geometry else { return true }
        let center = NotchGeometry.panelWidth / 2
        if g.mode == .notch {
            return abs(p.x - center) <= g.width / 2 + 6 && p.y <= g.height + 4
        }
        return p.y <= (g.floating ? g.floatTop : 0) + IslandLayout.floatingContentTop
    }

    func swipeUp() {
        if skip != nil { return }
        if case .shazam? = content, !expanded { endShazam(); return }
        if earbuds != nil, !expanded, notifications.isEmpty { dismissEarbuds(); return }
        if accessory != nil, !expanded, notifications.isEmpty { dismissAccessory(); return }
        if !notifications.isEmpty, !expanded { endAllNotifications(.closed); return }
        if expanded { collapse(); return }
        if mediaVisible && charge == nil && level == nil && event == nil && unlockStart == nil {
            mediaHidden = true // stays hidden until swiped back or a different app starts playing
            refresh()
        }
    }

    func swipeDown() {
        if skip != nil { return }
        if !notifications.isEmpty, !expanded {
            // The list of everything that just came in; it stays while it's in use.
            notificationTask?.cancel()
            expand()
            return
        }
        if mediaHidden {
            // From the peek, its colour gathers into the artwork as media comes back.
            if showsMediaPeek {
                morphFromPeek = Date()
                morphTask?.cancel()
                morphTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(PeekMorph.duration))
                    guard !Task.isCancelled else { return }
                    self?.morphFromPeek = nil
                }
            }
            mediaHidden = false; refresh(); return
        }
        expand()
    }

    // MARK: Skip and previous

    /// The fingers started sideways over the island. Only playing media (showing, or hidden behind the peek) skips.
    func skipBegan() -> Bool {
        if shazamPullAllowed {
            pullSpring?.stop(); pullSpring = nil
            shazamPull = ShazamPull()
            return true
        }
        guard !expanded, base == nil, !paused, let m = media, mediaMonitor != nil else { return false }
        let onMedia: Bool = if case .media? = content { true } else { false }
        guard onMedia || showsMediaPeek else { return false }
        finishSkipNow()
        skipLeanSpring?.stop(); skipLeanSpring = nil
        skip = SkipState(fromTitle: Self.songName(m), fromPosition: m.position())
        skipLast = nil
        refresh()
        return true
    }

    private static func songName(_ m: MediaInfo) -> String { m.artist.isEmpty ? m.title : "\(m.title) · \(m.artist)" }

    /// Finger travel since the swipe began, in points: negative is left (next), positive right (previous). With the
    /// trackpad's own touches (`FingerTravel`) it's the fingers' real travel, scaled so `skipDistance` is 2 cm.
    func skipChanged(_ dx: Double) {
        if shazamPull != nil { shazamPullChanged(dx); return }
        guard var s = skip, case .tracking = s.phase else { return }
        if dx < 0 { s.dir = 1 } else if dx > 0 { s.dir = -1 }
        let wasArmed = s.armed
        s.progress = 1 - 1 / (1 + abs(dx) / Self.skipDistance)
        trackSkipSpeed(&s)
        // The same feel as every tracked swipe: a light tick as it catches, a firm click crossing the commit point,
        // a light tick going back over it.
        if !s.caught, s.progress > 0.1 {
            s.caught = true
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        if s.armed != wasArmed {
            NSHapticFeedbackManager.defaultPerformer.perform(s.armed ? .levelChange : .alignment, performanceTime: .now)
        }
        skip = s
        skipLean = Self.reduceMotion ? 0 : Self.lean(dx)
        updateSkipDepth()
    }

    /// The island's lean for this much finger travel: up to 12 pt, against the same kind of resistance as the pull.
    private static func lean(_ dx: Double) -> Double { (dx < 0 ? -1 : 1) * 12 * (1 - 1 / (1 + abs(dx) / 150)) }
    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// How fast the pull is moving, smoothed over a few frames.
    private func trackSkipSpeed(_ s: inout SkipState) {
        let now = CACurrentMediaTime()
        if let last = skipLast, now > last.t {
            let raw = abs(s.progress - last.p) / max(now - last.t, 1.0 / 240)
            s.speed += (raw - s.speed) * min(1, (now - last.t) * 18)
        }
        skipLast = (now, s.progress)
    }

    /// The fingers lifted, moving at `velocity` (points per second, positive right). The spring starts from where
    /// they left it at their speed: past half way, or flung in, the neighbour lands and the song changes now.
    func skipEnded(velocity: Double) {
        if shazamPull != nil { shazamPullEnded(velocity: velocity); return }
        guard var s = skip, case .tracking = s.phase else { return }
        // The lean springs back from the fingers' speed through its band (Swell: a flick wobbles, a slow pull settles).
        let lean = skipLean
        if lean != 0 {
            let travel = 150 * (1 / max(1 - abs(lean) / 12, 0.05) - 1)
            let d = 1 + travel / 150
            skipLeanSpring?.stop()
            skipLeanSpring = ValueSpring(from: lean, to: 0, velocity: velocity * 12 / 150 / (d * d),
                                         response: IsletSpring.swell.response, damping: IsletSpring.swell.damping,
                                         update: { [weak self] x in self?.skipLean = x; self?.updateSkipDepth() },
                                         done: { [weak self] in self?.skipLean = 0; self?.updateSkipDepth() })
        }
        guard s.dir != 0 else { skip = nil; refresh(); return }
        // Progress per second (+ is further in): the fingers' speed through the pull's resistance at this point.
        let pv = (s.dir == 1 ? -velocity : velocity) * (1 - s.progress) * (1 - s.progress) / Self.skipDistance
        // Only past the line counts (the ring around the icon is full and it has turned solid), however fast the
        // fingers were going; throwing it back out from past the line cancels.
        let land = s.armed && pv > -2
        if land { s.dir == 1 ? mediaMonitor?.next() : mediaMonitor?.previous() }
        s.phase = .releasing(landing: land)
        skip = s
        skipLast = nil
        // Landing: Glide's damping, quicker the faster the fingers went. Back out: Swell, a little elastic snap.
        let response = land ? min(max(0.34 - abs(pv) * 0.012, 0.18), 0.34) : IsletSpring.swell.response
        skipSpring?.stop()
        skipSpring = ValueSpring(from: s.progress, to: land ? 1 : 0, velocity: pv, response: response,
                                 damping: land ? IsletSpring.glide.damping : IsletSpring.swell.damping,
                                 update: { [weak self] p in
                                     guard let self, var s = self.skip else { return }
                                     s.progress = p
                                     self.trackSkipSpeed(&s)
                                     self.skip = s
                                     self.updateSkipDepth()
                                 },
                                 done: { [weak self] in land ? self?.skipLanded() : self?.clearSkip() })
    }

    /// The neighbour is in: the icon pushes and the filled disc holds until the player reports the new song (so the
    /// old name and cover never come back for a beat), then everything hands back together.
    private func skipLanded() {
        guard var s = skip else { return }
        s.pushes += 1
        s.phase = .landed
        s.speed = 0
        skip = s
        setCoverSlide(s.dir)
        if s.arrived { skipHandBack(); return }
        skipWait?.cancel()
        skipWait = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.skipHandBack()
        }
    }

    /// The player's news while a skip is landing: a different song, or the same one restarted (a "previous" part way
    /// into a song goes back to its start).
    private func skipNoticeSong(_ info: MediaInfo?) {
        guard var s = skip, !s.arrived, let info else { return }
        switch s.phase {
        case .releasing(landing: true), .landed: break
        default: return
        }
        let restarted = s.fromPosition >= 3 && info.position() < 2
        guard Self.songName(info) != s.fromTitle || restarted else { return }
        s.arrived = true
        skip = s
        if s.landed { skipHandBack() }
    }

    /// The slot hands back and the real name arrives, on one Bouncy spring.
    private func skipHandBack() {
        skipWait?.cancel(); skipWait = nil
        guard skip?.landed == true, skipHandSpring == nil else { return }
        skipHandSpring = ValueSpring(from: 0, to: 1, velocity: 0, response: IsletSpring.bouncy.response,
                                     damping: IsletSpring.bouncy.damping,
                                     update: { [weak self] h in self?.skip?.hand = h; self?.updateSkipDepth() },
                                     done: { [weak self] in self?.clearSkip() })
    }

    /// The new cover slides in from the side the skip came from; for a few seconds, in case the player is slow to send it.
    private func setCoverSlide(_ dir: Int) {
        coverSlide = Self.reduceMotion ? 0 : dir
        coverSlideTask?.cancel()
        coverSlideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.coverSlide = 0
        }
    }

    private func clearSkip() {
        skipSpring?.stop(); skipSpring = nil
        skipHandSpring?.stop(); skipHandSpring = nil
        skipWait?.cancel(); skipWait = nil
        skip = nil
        skipLast = nil
        updateSkipDepth()
        refresh()
    }

    /// A new swipe while the last one is still settling: jump to its end.
    private func finishSkipNow() { if skip != nil { clearSkip() } }

    /// The lean widens the shape (the view moves it sideways). On the peek, the shape also deepens with the swipe to
    /// make room for the icon, and eases back as the slot hands back.
    private func updateSkipDepth() {
        let widen = 0.9 * abs(skipLean)
        var depth = 0.0
        if let s = skip, presentation == .peek {
            depth = 18 * SkipState.clamp(s.progress * 1.6)
            if s.landed { depth *= 1 - SkipState.clamp(s.hand) }
        }
        guard widen > 0.01 || depth > 0.01 else { animator.setExtra(.zero); return }
        animator.setExtra(IslandMetrics(sw: widen, sh: depth, bw: widen, bh: 0, tr: 0, br: 0, ic: 0))
    }


    // MARK: Shazam (DESIGN.md "Shazam")

    /// Two fingers sideways over the idle notch (quick info, the peek) drag Shazam in. Media takes the swipe for
    /// skipping first.
    private var shazamPullAllowed: Bool {
        guard Feature.shazam.isOn, pointerInside, !expanded, base == nil, !paused, !lockScreen, skip == nil else { return false }
        return content == nil && !showsMediaPeek
    }

    /// The mark follows the fingers in from the side they started toward, against a rubber band. The trackpad ticks
    /// lightly as it catches, clicks firmly crossing the commit point (it's in), and ticks lightly going back over it.
    private func shazamPullChanged(_ dx: Double) {
        guard var p = shazamPull, !p.releasing else { return }
        if dx > 0 { p.dir = 1 } else if dx < 0 { p.dir = -1 }
        let wasArmed = p.armed
        p.progress = 1 - 1 / (1 + abs(dx) / Self.shazamPullDistance)
        if !p.caught, p.progress > 0.1 {
            p.caught = true
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        if p.armed != wasArmed {
            NSHapticFeedbackManager.defaultPerformer.perform(p.armed ? .levelChange : .alignment, performanceTime: .now)
        }
        shazamPull = p
        updatePullShape()
    }

    /// Let go past the commit point (and not flung back out): it listens. Short of it: the mark springs back out the
    /// way it came, at the fingers' speed, with a little elastic snap, and nothing runs.
    private func shazamPullEnded(velocity: Double) {
        guard var p = shazamPull, !p.releasing else { return }
        guard p.dir != 0 else { shazamPull = nil; updatePullShape(); refresh(); return }
        // Progress per second (+ further in), through the band's resistance at this point.
        let pv = (p.dir == 1 ? velocity : -velocity) * (1 - p.progress) * (1 - p.progress) / Self.shazamPullDistance
        if p.armed && pv > -2 {
            shazamPull = nil
            animator.setExtra(.zero)
            // The landing: a tap with the mark's bounce (felt while a finger is still on the trackpad).
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
            startShazam(fromRight: p.dir == -1, pulled: true)
            return
        }
        p.releasing = true
        shazamPull = p
        pullSpring?.stop()
        pullSpring = ValueSpring(from: p.progress, to: 0, velocity: pv, response: IsletSpring.swell.response, damping: IsletSpring.swell.damping,
                                 update: { [weak self] x in self?.shazamPull?.progress = max(x, 0); self?.updatePullShape() },
                                 done: { [weak self] in
                                     self?.pullSpring = nil
                                     self?.shazamPull = nil
                                     self?.updatePullShape()
                                     self?.refresh()
                                 })
    }

    /// The island makes room for the mark as it comes in: the closed notch grows its wings (or a chin when the menu bar
    /// has no room); quick info, which already has them, stretches a little with the pull.
    private func updatePullShape() {
        guard let p = shazamPull else { animator.setExtra(.zero); return }
        let r = p.reach, over = max(p.progress - 0.5, 0)
        switch presentation {
        case .quickBar, .quickChin:
            let w = 10 * r + 24 * over
            animator.setExtra(IslandMetrics(sw: w, sh: 0, bw: w, bh: 0, tr: 0, br: 0, ic: 0))
        case .peek, .closed:
            guard let g = geometry else { return }
            if wingsFit {
                let w = (IslandLayout.wingsExtra - IslandLayout.peekExtraWidth) * r + 24 * over
                animator.setExtra(IslandMetrics(sw: w, sh: 0, bw: w, bh: 0, tr: 0, br: 0, ic: 0))
            } else {
                let grow = (IslandLayout.chinWidth - Double(g.width) - IslandLayout.peekExtraWidth) * r
                animator.setExtra(IslandMetrics(sw: 0, sh: 0, bw: grow + 24 * over, bh: IslandLayout.chinHeight * r, tr: 0, br: 4 * r, ic: 0))
            }
        default:
            animator.setExtra(.zero)
        }
    }

    // MARK: Tracked up and down (2.0)

    /// Two fingers started up or down over the island (not over a list). Shazam listening takes it for its own drag;
    /// otherwise it's followed when a swipe that way would do something here. False: the old one-shot swipe decides.
    func verticalBegan(up: Bool) -> Bool {
        if shazamDragBegan() { return true }
        guard skip == nil, swipeActs(up: up) else { return false }
        liveSpring?.stop(); liveSpring = nil
        liveSwipe = LiveSwipe()
        return true
    }

    func verticalChanged(_ dy: Double) {
        if shazamDrag != nil { shazamDragChanged(dy); return }
        guard var w = liveSwipe, !w.releasing else { return }
        if dy < 0 { w.dir = -1 } else if dy > 0 { w.dir = 1 }
        let wasArmed = w.armed
        // Backing past where it started toward a way that does nothing here: it just stays put.
        w.progress = w.dir != 0 && swipeActs(up: w.dir == -1) ? 1 - 1 / (1 + abs(dy) / Self.swipeDistance) : 0
        if !w.caught, w.progress > 0.1 {
            w.caught = true
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        if w.armed != wasArmed {
            NSHapticFeedbackManager.defaultPerformer.perform(w.armed ? .levelChange : .alignment, performanceTime: .now)
        }
        liveSwipe = w
        updateLiveShape()
    }

    /// Lifted at `velocity` (points per second, - up). Past half way and not thrown back, or flicked that way: it acts,
    /// moving on from where the fingers left the shape. Otherwise it springs back and nothing happens.
    func verticalEnded(velocity: Double) {
        if shazamDrag != nil { shazamDragEnded(velocity: velocity); return }
        guard var w = liveSwipe, !w.releasing else { return }
        guard w.dir != 0, w.progress > 0 else { clearLiveSwipe(); return }
        // Progress per second (+ further in), through the band's resistance at this point.
        let pv = (w.dir == 1 ? velocity : -velocity) * (1 - w.progress) * (1 - w.progress) / Self.swipeDistance
        // A flick: a quarter of the way in (about 28 pt) and still moving that way at 500 pt/s or more when lifted,
        // the way iOS lets a flick finish a swipe. Shorter than that never counts (owner, 2026-12-01: longer swipes).
        let along = w.dir == 1 ? velocity : -velocity
        let flicked = along >= 500 && w.progress >= 0.25
        if (w.armed && pv > -2) || flicked {
            if !w.armed { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
            liveSwipe = nil
            animator.releaseExtra()
            w.dir == -1 ? swipeUp() : swipeDown()
            refresh()
            return
        }
        w.releasing = true
        liveSwipe = w
        liveSpring?.stop()
        liveSpring = ValueSpring(from: w.progress, to: 0, velocity: pv,
                                 response: IsletSpring.swell.response, damping: IsletSpring.swell.damping,
                                 update: { [weak self] x in self?.liveSwipe?.progress = max(x, 0); self?.updateLiveShape() },
                                 done: { [weak self] in self?.clearLiveSwipe() })
    }

    /// Whether a swipe that way does anything right now (mirrors `swipeUp` / `swipeDown`).
    private func swipeActs(up: Bool) -> Bool {
        guard !paused, base == nil else { return false }
        if !up { return !expanded }
        if case .shazam? = content, !expanded { return true }
        if !expanded, earbuds != nil || accessory != nil || !notifications.isEmpty { return true }
        if expanded { return true }
        return mediaVisible && charge == nil && level == nil && event == nil && unlockStart == nil
    }

    private func clearLiveSwipe() {
        liveSpring?.stop(); liveSpring = nil
        guard liveSwipe != nil else { return }
        liveSwipe = nil
        animator.setExtra(.zero)
    }

    /// Down, the island stretches toward opening: its body drops and widens a little, like the chin starting out.
    /// Up, it folds toward the notch: everything narrows and the body shortens faster than the rest.
    private func updateLiveShape() {
        guard let w = liveSwipe, let g = geometry, let cur = targetMetrics() else { animator.setExtra(.zero); return }
        let r = w.reach, over = max(w.progress - 0.5, 0)
        if w.dir == 1 {
            animator.setExtra(IslandMetrics(sw: 0, sh: 0, bw: 18 * r + 12 * over, bh: 14 * r + 26 * over,
                                            tr: 0, br: 4 * r, ic: 0))
        } else if w.dir == -1 {
            let k = 0.16 * r + 0.10 * over
            let notch = Double(g.width)
            animator.setExtra(IslandMetrics(sw: -max(cur.sw - notch, 0) * k, sh: 0, bw: -max(cur.bw - notch, 0) * k,
                                            bh: -cur.bh * min(k * 1.5, 0.6), tr: 0, br: -cur.br * k * 0.5, ic: 0))
        } else {
            animator.setExtra(.zero)
        }
    }

    /// Up or down over Shazam while it listens: the drag follows the fingers instead of the usual one-shot swipe.
    func shazamDragBegan() -> Bool {
        guard case .shazam(let s)? = content, s.listening, !expanded, presentation == .shazam else { return false }
        dragSpring?.stop(); dragSpring = nil
        shazamDrag = ShazamDrag()
        return true
    }

    /// Up pushes it back into the notch, down stretches it off the bottom, both against a band. Trackpad: a light tick
    /// as it catches, a firm click at the commit point, a light tick going back over it.
    func shazamDragChanged(_ dy: Double) {
        guard var d = shazamDrag, !d.releasing else { return }
        if dy < 0 { d.dir = -1 } else if dy > 0 { d.dir = 1 }
        let wasArmed = d.armed
        d.progress = 1 - 1 / (1 + abs(dy) / Self.shazamDragDistance)
        if !d.caught, d.progress > 0.1 {
            d.caught = true
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        if d.armed != wasArmed {
            NSHapticFeedbackManager.defaultPerformer.perform(d.armed ? .levelChange : .alignment, performanceTime: .now)
        }
        shazamDrag = d
        updateDragShape()
    }

    /// Past the point (and not flung back): it stops, the island folding away the way it was going. Short of it: it
    /// springs back and keeps listening.
    func shazamDragEnded(velocity: Double) {
        guard var d = shazamDrag, !d.releasing else { return }
        guard d.dir != 0 else { clearShazamDrag(); return }
        let pv = (d.dir == 1 ? velocity : -velocity) * (1 - d.progress) * (1 - d.progress) / Self.shazamDragDistance
        if d.armed && pv > -2 {
            shazamDrag = nil
            animator.setExtra(.zero)
            endShazam()
            return
        }
        d.releasing = true
        shazamDrag = d
        dragSpring?.stop()
        dragSpring = ValueSpring(from: d.progress, to: 0, velocity: pv, response: IsletSpring.swell.response, damping: IsletSpring.swell.damping,
                                 update: { [weak self] x in self?.shazamDrag?.progress = max(x, 0); self?.updateDragShape() },
                                 done: { [weak self] in self?.clearShazamDrag() })
    }

    private func cancelShazamPull() {
        pullSpring?.stop(); pullSpring = nil
        guard shazamPull != nil else { return }
        shazamPull = nil
        updatePullShape()
    }

    private func clearShazamDrag() {
        dragSpring?.stop(); dragSpring = nil
        guard shazamDrag != nil else { return }
        shazamDrag = nil
        animator.setExtra(.zero)
    }

    /// Up, the island shrinks back toward the notch; down, its body stretches longer and narrower, like taffy.
    private func updateDragShape() {
        guard let d = shazamDrag, presentation == .shazam else { animator.setExtra(.zero); return }
        let r = d.reach, over = max(d.progress - 0.5, 0)
        if d.dir == -1 {
            let narrow = 46 * r + 20 * over
            let bodyLoss = (wingsFit ? 22 : 26) * r + 6 * over
            animator.setExtra(IslandMetrics(sw: wingsFit ? -narrow : 0, sh: 0, bw: -narrow, bh: -bodyLoss, tr: 0, br: -6 * r, ic: 0))
        } else {
            let narrow = 26 * r + 14 * over
            animator.setExtra(IslandMetrics(sw: wingsFit ? -narrow * 0.4 : 0, sh: 0, bw: -narrow, bh: 20 * r + 34 * over, tr: 0, br: 4 * r, ic: 0))
        }
    }

    /// The button in the controls, or the pull: the island listens, then shows the song. Pulled in, the mark stays on
    /// the side it came from.
    func startShazam(fromRight: Bool = false, pulled: Bool = false) {
        guard !lockScreen, !paused else { return }
        if expanded { collapse() }
        recomputeLayout()
        shazamTask?.cancel()
        shazam = ShazamState(fromRight: fromRight, pulled: pulled)
        refresh()
        shazamListener.listen { [weak self] outcome in self?.shazamFinished(outcome) }
    }

    private func shazamFinished(_ outcome: ShazamListener.Outcome) {
        guard shazam != nil else { return }
        clearShazamDrag() // it answered mid-drag: nothing left to stop
        let phase: ShazamState.Phase = switch outcome {
        case .match(let song): .match(song)
        case .noMatch: .noMatch
        case .micDenied: .micDenied
        case .failed(let message): .failed(message)
        }
        if case .match = phase { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }
        shazam?.phase = phase
        recomputeLayout()
        refresh()
        // Under the pointer it waits until the pointer leaves.
        if !pointerInside { armShazam(shazam?.hold ?? 3) }
    }

    private func armShazam(_ seconds: Double) {
        shazamTask?.cancel()
        shazamTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.endShazam()
        }
    }

    /// Stops listening (a swipe up, a click while listening) or puts the result away.
    func endShazam() {
        shazamListener.cancel()
        shazamTask?.cancel()
        clearShazamDrag()
        guard shazam != nil else { return }
        shazam = nil
        refresh()
    }

    /// While listening a click stops it; on a song it opens it in Apple Music (or Shazam's page); on no match it
    /// listens again; with the microphone off it opens that pane of System Settings.
    private func shazamClicked() {
        guard let s = shazam else { return }
        switch s.phase {
        case .listening: endShazam()
        case .match(let song):
            endShazam()
            if let url = song.url { NSWorkspace.shared.open(url) }
        case .noMatch, .failed: startShazam(fromRight: s.fromRight)
        case .micDenied:
            endShazam()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// A click outside: closes the panel.
    func dismiss() {
        if passwordPrompt != nil, !expanded { cancelPasswordPrompt(); return }
        collapse()
    }

    /// A click outside the panel. In search, clicks in the emoji picker are part of typing, so they leave it open.
    func clickedOutside(onto bundleID: String?) {
        if expandedPage == .search, bundleID == "com.apple.CharacterPaletteIM" { return }
        // The password card keeps what's typed in it; an empty one goes.
        if let prompt = passwordPrompt, !expanded {
            if prompt.isEmpty, !prompt.joining { cancelPasswordPrompt() }
            return
        }
        dismiss()
    }

    // MARK: Notifications

    /// Whether a banner can come into the notch now. Otherwise the system shows it as usual.
    func canTakeNotification(_ n: NotificationItem) -> Bool {
        guard geometry != nil, !paused, base == nil, !lockScreen, unlockStart == nil else { return false }
        if !expanded || expandedPage == .notifications { return true }
        // In a conversation: one for that conversation is already on screen (taken, then dropped); others stay macOS's.
        if expandedPage == .messages, n.isMessages, let m = messages { return m.isOpen(m.chatID(for: n)) }
        return false
    }

    func showNotification(_ n: NotificationItem) {
        recomputeLayoutIfStale()
        if expanded && expandedPage == .messages { notificationExpired?(n); return } // it's in the open conversation
        notifications.insert(n, at: 0)
        if notifications.count > 30 { notificationExpired?(notifications.removeLast()) }
        if pointerInside || expanded { notificationTask?.cancel() } else { armNotification(Self.notificationSeconds) }
        refresh()
    }

    private func armNotification(_ seconds: Double) {
        notificationTask?.cancel()
        notificationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, !self.pointerInside, !self.expanded else { return }
            self.endAllNotifications(.expired)
        }
    }

    enum NotificationEnd: Equatable { case shown, closed, expired, action(String) }

    /// One notification is dealt with: opened, closed, or one of its buttons pressed. The list closes once it's empty.
    func removeNotification(_ n: NotificationItem, _ how: NotificationEnd) {
        guard notifications.contains(where: { $0.id == n.id }) else { return }
        notifications.removeAll { $0.id == n.id }
        if openNotificationID == n.id { openNotificationID = nil }
        finish(n, how)
        if notifications.isEmpty {
            notificationTask?.cancel()
            if expanded && expandedPage == .notifications { closeNotificationList() }
        }
        refresh()
    }

    /// The pill: the list on the panel, remembering the page to go back to.
    func openNotificationList() {
        guard expanded, !notifications.isEmpty, expandedPage != .notifications else { return }
        notificationReturnPage = expandedPage
        controlDetail = nil
        openNotificationID = nil
        expandedPage = .notifications
        refresh()
    }

    /// The list's back chevron, or the list emptying: back to the page it came from.
    func closeNotificationList() {
        guard expanded, expandedPage == .notifications else { return }
        expandedPage = notificationReturnPage ?? (mediaPlaying ? .media : .displaySound)
        notificationReturnPage = nil
        openNotificationID = nil
        refresh()
    }

    /// A row of the list clicked: it opens in place (another one closes), or closes again.
    func toggleNotificationRow(_ n: NotificationItem) {
        guard expanded, expandedPage == .notifications else { return }
        openNotificationID = openNotificationID == n.id ? nil : n.id
        refresh()
    }

    /// The open row's Open: the notification in its app (the banner's own Show), and the panel closes so the app shows.
    /// A Messages one opens as its conversation in the panel instead, when it can.
    func openNotificationInApp(_ n: NotificationItem) {
        openConversation(n) { [weak self] in
            self?.removeNotification(n, .shown)
            self?.collapse()
        }
    }

    /// All of them: swiped up, "Clear all", the time running out, or the list closing.
    func endAllNotifications(_ how: NotificationEnd, refreshing: Bool = true) {
        let all = notifications
        guard !all.isEmpty else { return }
        notificationTask?.cancel()
        notifications = []
        all.forEach { finish($0, how) }
        if expanded && expandedPage == .notifications && refreshing { closeNotificationList() }
        if refreshing { refresh() }
    }

    private func finish(_ n: NotificationItem, _ how: NotificationEnd) {
        switch how {
        case .shown: notificationShow?(n)
        case .closed: notificationClose?(n)
        case .expired: notificationExpired?(n)
        case .action(let name): notificationAction?(n, name)
        }
    }

    // MARK: Messages

    /// The card shows buttons: the banner's own, or View for Messages (the conversation, in the notch).
    func notificationHasButtons(_ n: NotificationItem) -> Bool { !n.actions.isEmpty || n.isMessages || n.code != nil }
    func canReply(_ n: NotificationItem) -> Bool { n.isMessages && messages?.available == true }

    /// A Messages notification opens as its conversation in the panel (DESIGN.md "Messages"). When it can't be (not
    /// Messages, turned off, no Full Disk Access, not found), `otherwise` runs: it opens in Messages as usual.
    func openConversation(_ n: NotificationItem, otherwise: (() -> Void)? = nil) {
        guard n.isMessages, let m = messages, m.available else { otherwise?(); return }
        // It waits while the conversation is read, so it's still there for `otherwise`.
        notificationTask?.cancel()
        openChat(finding: { await m.findChat(for: n) }, opened: { [weak self] in
            self?.removeNotification(n, .expired) // it stays in Notification Center, like the others
        }, otherwise: otherwise)
    }

    /// A Messages notification's "Open in Messages": the conversation in Messages itself (Messages if it can't be found).
    /// The notification stays in Notification Center, like the others.
    func openInMessages(_ n: NotificationItem) {
        notificationTask?.cancel()
        Task { [weak self] in
            var url = MessagesStore.appURL
            if let m = self?.messages, m.available { url = await m.messagesURL(for: n) }
            self?.removeNotification(n, .expired)
            NSWorkspace.shared.open(url)
        }
    }

    /// The messages pill: the inbox, unread chats first (DESIGN.md "Messages inbox").
    func openInbox() {
        guard let m = messages, m.available, !locked, !lockScreen, !paused else { return }
        if expandedPage == .messages { m.close() }
        m.refreshInbox()
        controlDetail = nil
        expandedPage = .inbox
        if !expanded { setExpanded(true) } else { refresh() }
    }

    /// From the inbox back to the controls.
    func closeInbox() {
        guard expanded else { return }
        expandedPage = mediaPlaying ? .media : .displaySound
        refresh()
    }

    /// Opens a conversation on the panel by its chat.
    func openChat(_ chat: Int64) { openChat(finding: { chat }) }

    /// Finds the chat and reads it in the background, so the island keeps animating meanwhile, then shows it. The
    /// latest request wins; `otherwise` runs when there's nothing to show.
    private func openChat(finding find: @escaping @MainActor () async -> Int64?, opened: (() -> Void)? = nil,
                          otherwise: (() -> Void)? = nil) {
        guard let m = messages else { otherwise?(); return }
        chatOpening?.cancel()
        chatOpening = Task { [weak self] in
            let chat = await find()
            let ok = if let chat { await m.openChat(chat) } else { false }
            guard !Task.isCancelled, let self else { return }
            self.chatOpening = nil
            guard ok else { otherwise?(); return }
            // Locked, paused or in a scan meanwhile: the panel stays shut.
            guard !self.locked, !self.lockScreen, !self.paused else { return }
            if self.expandedPage == .search { self.search.end() } // from search's Message: the conversation takes its place
            self.expandedPage = .messages // first, so taking a notification off the list doesn't close the panel
            self.controlDetail = nil
            opened?()
            if !self.expanded { self.setExpanded(true) } else { self.refresh() }
        }
    }
    @ObservationIgnored private var chatOpening: Task<Void, Never>?

    func setBase(_ p: Presentation?) {
        // Enrolment and the scan take the whole island: an open panel closes first.
        if p == .enrol || p == .scan { chatOpening?.cancel(); chatOpening = nil; collapse() }
        base = p
        refresh()
    }

    /// Something that feeds `presentation` changed without a store property changing (the scan's phases).
    func presentationChanged() { refresh() }

    func setLockScreen(_ value: Bool) {
        guard value != lockScreen else { return }
        lockScreen = value
        // An open panel doesn't stay up over the lock screen (its conversation or search would be readable there), and a
        // conversation still being found doesn't open it.
        if value { chatOpening?.cancel(); chatOpening = nil; collapse() }
        // Locking stops Shazam: the microphone isn't left on behind the lock screen, and no stale song waits for the
        // unlock. A pull in progress lets go.
        if value { endShazam(); cancelShazamPull() }
        refresh()
    }

    /// Shows the Command+Shift hint: "⌘⇧" in the wing at once, the full sentence after 1.5 s for 4 s, then
    /// every 12 s while it keeps waiting.
    func setLockHint(_ value: Bool) {
        guard value != lockHint else { return }
        lockHint = value
        lockHintFull = false
        lockHintTask?.cancel()
        if value {
            lockHintTask = Task { [weak self] in
                var wait = 1.5
                while true {
                    try? await Task.sleep(for: .seconds(wait))
                    guard !Task.isCancelled, let self else { return }
                    self.lockHintFull = true; self.refresh()
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled else { return }
                    self.lockHintFull = false; self.refresh()
                    wait = 12
                }
            }
        }
        refresh()
    }

    func setPaused(_ value: Bool) {
        paused = value
        // Paused from the menu: Shazam stops rather than listening unseen, or leaving a song that would never time out
        // (the pointer is taken out without the hover's timer).
        if value { endShazam(); cancelShazamPull() }
        if value { chatOpening?.cancel(); chatOpening = nil }
        if value { collapse(); pointerInside = false; base = nil }
        refresh()
    }

    // MARK: Content from modules

    func showCharge(_ event: ChargeEvent) {
        recomputeLayout()
        charge = event
        armCharge(event.seconds)
        refresh()
    }

    /// The charging event's timer. While the pointer is on it, it stays; it goes a moment after the pointer leaves.
    private func armCharge(_ seconds: Double) {
        chargeTask?.cancel()
        chargeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            if pointerInside {
                while pointerInside, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
            }
            charge = nil
            power?.watchDetails(false, owner: "chargeHover")
            refresh()
        }
    }

    /// The charger's line for the plug-in event's hover: watts, and when it will be charged.
    var chargerSummary: ChargerSummary? {
        guard let p = power else { return nil }
        return PowerMonitor.chargerSummary(p.state, p.details)
    }

    /// The 20% alert's Turn On Low Power: Low Power for the battery, through the Energy Mode switch's own route (the
    /// first time asks for the admin password once). On a Mac without energy modes, Battery settings opens instead.
    private func turnOnLowPower() {
        chargeTask?.cancel()
        charge = nil
        refresh()
        setLowPower(true, onAC: false)
    }

    /// Low Power on or off (Automatic) for `onAC`'s source (the one in use when nil), then the island says how it went.
    /// Also typed into search ("low power on").
    func setLowPower(_ on: Bool, onAC: Bool? = nil) {
        let modes = PowerModeController.shared
        guard modes.mode != nil else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")!)
            return
        }
        let want: PowerModeController.Mode = on ? .low : .automatic
        modes.set(want, onAC: onAC ?? power?.state.onAC ?? false)
        Task { [weak self] in
            // Wait for the switch to finish (the password prompt can take a while), then say how it went.
            while modes.busy { try? await Task.sleep(for: .milliseconds(200)) }
            guard let self else { return }
            let ok = modes.mode == want
            showProgress(ConnectionProgress(name: "Low Power", hotspot: false,
                                            state: ok ? .done : .failed(modes.error ?? "Couldn't turn \(on ? "on" : "off") Low Power"),
                                            icon: "battery.25percent", tint: .isletYellow,
                                            doneText: on ? "Low Power Mode on" : "Low Power Mode off"))
        }
    }

    /// The charger event that's showing, with news that came after it (the time to full); its timer carries on.
    func updateCharge(_ event: ChargeEvent) {
        guard charge?.kind == event.kind else { return }
        charge = event
    }

    /// A join's progress. It shows whenever the panel isn't open, unlike connection notices: the user is waiting on
    /// it. The result stays a moment (an error longer), then hands back.
    func showProgress(_ p: ConnectionProgress, action: (() -> Void)? = nil) {
        // The password card's own join: it shows its own spinner and error; once connected, the card hands over to
        // the usual "Connected to…".
        if let prompt = passwordPrompt, p.icon == nil, p.name == prompt.network.ssid {
            guard p.state == .done else { return }
            closePasswordPrompt()
        }
        recomputeLayout()
        progress = p
        progressAction = action
        progressTask?.cancel()
        passwordHintTask?.cancel(); passwordHint = false
        if p.askPassword != nil, case .failed = p.state {
            // A second in, the line saying the notch can take the password; resting on it already opens the card.
            passwordHintTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.passwordHint = true
                self.refresh()
                if self.pointerInside, !self.expanded, let net = self.failedForPassword { self.openPasswordPrompt(net) }
            }
        }
        let hold: Double? = switch p.state {
        case .working: nil
        case .done: p.hold ?? 2.5
        case .failed: p.hold ?? (p.askPassword != nil ? 8 : 4) // longer, to give time to reach it
        }
        if let hold {
            progressTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(hold))
                guard !Task.isCancelled else { return }
                self?.progress = nil
                self?.progressAction = nil
                self?.refresh()
            }
        }
        refresh()
    }

    /// Takes the progress away at once (the update, just before Islet quits), so the island draws back in.
    func clearProgress() {
        progressTask?.cancel(); progress = nil; progressAction = nil
        passwordHintTask?.cancel(); passwordHint = false
        refresh()
    }

    // MARK: Wi-Fi password (2.0)

    /// The network of a join showing that failed for want of the password.
    private var failedForPassword: WiFiNetwork? {
        guard let p = progress, case .failed = p.state else { return nil }
        return p.askPassword
    }

    /// "Hover to enter the password" is showing under the failed join.
    var showsPasswordHint: Bool { passwordHint && passwordPrompt == nil && failedForPassword != nil && !expanded }

    private func openPasswordPrompt(_ network: WiFiNetwork) {
        guard geometry != nil, !paused, !lockScreen, base == nil else { return }
        progressTask?.cancel()
        passwordHintTask?.cancel()
        passwordPrompt = WiFiPasswordPrompt(network: network)
        onExpandedChange?(true) // the panel takes the keyboard for the field
        refresh()
    }

    /// Closes the card; the failed join it came from goes with it.
    func cancelPasswordPrompt() {
        guard let prompt = passwordPrompt else { return }
        if prompt.joining, wifi?.canCancelJoin == true { wifi?.cancelJoin() }
        closePasswordPrompt()
        progressTask?.cancel(); progress = nil; progressAction = nil; passwordHint = false
        refresh()
    }

    private func closePasswordPrompt() {
        passwordLeaveTask?.cancel()
        guard passwordPrompt != nil else { return }
        passwordPrompt = nil
        if !expanded { onExpandedChange?(false) }
        refresh()
    }

    /// The pointer left the card: an empty one goes after 2 s. One with something typed stays for Join, Cancel or
    /// Esc, so a stray pointer never loses a password; left alone for a minute, it goes too.
    private func armPasswordLeave() {
        passwordLeaveTask?.cancel()
        passwordLeaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, let prompt = self.passwordPrompt else { return }
            if prompt.isEmpty, !prompt.joining { self.cancelPasswordPrompt(); return }
            try? await Task.sleep(for: .seconds(58))
            guard !Task.isCancelled, self.passwordPrompt === prompt, !prompt.joining, !self.pointerInside else { return }
            self.cancelPasswordPrompt()
        }
    }

    /// Join, or Return in the card.
    func submitPassword() {
        guard let prompt = passwordPrompt, prompt.ready, !prompt.joining, let wifi else { return }
        prompt.joining = true
        prompt.error = nil
        let net = prompt.network
        Task { [weak self] in
            let result = await wifi.join(net, username: net.enterprise ? prompt.username : nil, password: prompt.password)
            prompt.joining = false
            guard let self, self.passwordPrompt === prompt else { return }
            switch result {
            case .connected:
                self.closePasswordPrompt() // normally done already, by the "Connected to…" it reported
                Task { await wifi.scan() }
            case .failed:
                prompt.error = wifi.error ?? WiFiController.wrongPassword
                prompt.failures += 1
            case .cancelled:
                break
            }
            if !self.pointerInside { self.armPasswordLeave() }
        }
    }

    /// Keys while the card has the keyboard: Esc cancels, and the editing shortcuts reach the field by hand (Islet has
    /// no Edit menu). Return is the field's own.
    private func passwordKey(_ key: KeyPress) -> Bool {
        if key.code == KeyPress.escape { cancelPasswordPrompt(); return true }
        if key.command, !key.control, let c = key.charactersIgnoringModifiers?.lowercased() {
            switch c {
            case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
            case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
            case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            case "z": return NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
            default: return false
            }
        }
        return false
    }

    /// What an event's buttons do, by the button's id; cleared with each new event.
    @ObservationIgnored private var eventActions: [String: () -> Void] = [:]

    /// An event with buttons (the low-space alert): each runs its action, then the event goes.
    func showEvent(_ e: IslandEvent, actions: [String: () -> Void]) {
        showEvent(e)
        if event == e { eventActions = actions }
    }

    func pressEventButton(_ id: String) {
        let run = eventActions[id]
        eventTask?.cancel(); event = nil; eventActions = [:]
        refresh()
        run?()
    }

    /// The low-space alert (2.0, Settings > Mac Stats, off by default): the free space in orange; hovered, what can be
    /// cleared with Clear and More…. `freeText` "9 GB"; `offer` e.g. ("Xcode build data", "11 GB").
    func showLowSpace(freeText: String, offer: (title: String, size: String)?, clear: @escaping () -> Void, more: @escaping () -> Void) {
        var buttons = [EventButton(id: "more", title: "More…")]
        if offer != nil { buttons.insert(EventButton(id: "clear", title: "Clear", primary: true), at: 0) }
        let e = IslandEvent(kind: .disk, icon: "laptopcomputer", title: freeText, detail: "Almost full", tint: IsletColor.orange,
                            more: "Your Mac is almost full", more2: offer.map { "Clear \($0.size) of \($0.title)?" }, buttons: buttons)
        showEvent(e, actions: ["clear": clear, "more": more])
    }

    /// After Clear: "Freed 11 GB" in green, with the new free space.
    func showFreed(_ freed: String, freeText: String) {
        showEvent(IslandEvent(kind: .disk, icon: "laptopcomputer", title: freeText, detail: "Freed \(freed)", tint: IsletColor.green,
                              more: "Freed \(freed)"))
    }

    func showEvent(_ e: IslandEvent) {
        guard !expanded, Date().timeIntervalSince(lastInUse) > Self.quietAfterUse else { return }
        recomputeLayout()
        event = e
        eventActions = [:]
        eventTask?.cancel()
        eventTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(e.seconds))
            guard !Task.isCancelled else { return }
            self?.event = nil
            self?.refresh()
        }
        refresh()
    }

    /// An AirPods case opened beside the Mac, or news of it (a charge, an earbud out): the card shows while the lid is open,
    /// up to 25 s. nil hides it: the lid closing ends this opening; otherwise (`lidClosed` false) the case only moved off,
    /// and a card sent away (or timed out) stays away until the lid has closed.
    func setEarbuds(_ reading: EarbudsReading?, lidClosed: Bool = true) {
        guard let reading else {
            if lidClosed {
                earbudsDismissed = false
                earbudsTiming = false
                earbudsTask?.cancel()
            }
            if earbuds != nil { earbuds = nil; refresh() }
            return
        }
        guard !earbudsDismissed else { return }
        let fresh = earbuds == nil
        guard fresh || earbuds != reading else { return }
        if fresh {
            recomputeLayout()
            if !earbudsTiming {
                earbudsTiming = true
                earbudsTask?.cancel()
                earbudsTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Self.earbudsSeconds))
                    guard !Task.isCancelled else { return }
                    self?.dismissEarbuds()
                }
            }
        }
        earbuds = reading
        refresh()
    }

    /// An accessory's battery is low: its card shows for a few seconds; a click or a swipe up sends it away.
    func showAccessory(_ alert: AccessoryAlert) {
        recomputeLayout()
        accessory = alert
        accessoryTask?.cancel()
        accessoryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(alert.seconds))
            guard !Task.isCancelled else { return }
            self?.dismissAccessory()
        }
        refresh()
    }

    func dismissAccessory() {
        accessoryTask?.cancel()
        accessory = nil
        refresh()
    }

    func dismissEarbuds() {
        earbudsDismissed = true
        earbudsTask?.cancel()
        guard earbuds != nil else { return }
        earbuds = nil
        refresh()
    }

    /// Volume and brightness hide 1.5 s after the last press.
    func showLevel(_ state: LevelState) {
        recomputeLayoutIfStale()
        level = state
        levelTask?.cancel()
        levelTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(state.seconds))
            guard !Task.isCancelled else { return }
            self?.level = nil
            self?.refresh()
        }
        refresh()
    }

    /// The lock-opens animation: 1.8 s once the content is in (plus its fade-in delay).
    func playUnlock() {
        recomputeLayout()
        unlockStart = Date()
        unlockTask?.cancel()
        unlockTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.1))
            guard !Task.isCancelled else { return }
            self?.unlockStart = nil
            self?.refresh()
        }
        refresh()
    }

    func setMedia(_ info: MediaInfo?) {
        let wasPlaying = media?.playing == true
        // A different app starting to play brings hidden media back.
        if let info, info.playing, media?.bundleID != info.bundleID || !wasPlaying, mediaHidden { mediaHidden = false }
        let before = mediaVisible
        // More news of an item that is already paused inside its 30 s grace (artwork arriving, a seek): the countdown
        // carries on instead of restarting or ending early.
        let stillPaused = info != nil && info?.playing == false && !wasPlaying && mediaFresh && media?.bundleID == info?.bundleID
        media = info
        skipNoticeSong(info)
        if stillPaused { refresh(); return }
        mediaStaleTask?.cancel()
        if info?.playing == true {
            mediaFresh = true
        } else if wasPlaying && info != nil {
            // Just paused: keep it in the notch for 30 s, then hand the notch back.
            mediaFresh = true
            mediaStaleTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                self?.mediaFresh = false
                self?.recomputeLayout()
                self?.refresh()
            }
        } else if !wasPlaying {
            mediaFresh = false // paused at launch, or nothing: don't take the notch
        }
        if before != mediaVisible { recomputeLayout() }
        refresh()
    }

    /// The front app changed: media playing in it leaves the notch, and comes back when you switch away.
    func setFrontApp(_ bundleID: String?) {
        guard bundleID != frontBundleID else { return }
        let before = mediaVisible
        frontBundleID = bundleID
        if before != mediaVisible { recomputeLayout(); refresh() }
    }

    /// From the mini player: open the full media page.
    func showMediaPage() { if expanded { controlDetail = nil; expandedPage = .media; refresh() } }
    func showControlsPage() { if expanded { expandedPage = .displaySound; refresh() } }

    /// Opens an item's page inside the current Wi-Fi or Bluetooth page, or (nil) goes back to its list.
    func openControlItem(_ id: String?) {
        guard controlItem != id else { return }
        controlItem = id
        refresh()
    }

    func setControlDetail(_ d: ControlDetail?) {
        guard controlDetail != d else { return }
        controlDetail = d
        refresh()
    }
}
