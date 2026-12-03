import OSLog
import AppKit
import SwiftUI

/// Borderless, non-activating panel that sits over the menu bar at the top centre of the notched display.
final class NotchPanel: NSPanel {
    var allowsKey = false
    var onCancel: (() -> Void)?
    /// Every two-finger scroll, before it goes to whatever is under the pointer (a list scrolls it too).
    var onScroll: ((NSEvent) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel { onScroll?(event) }
        super.sendEvent(event)
    }

    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// Hosts the SwiftUI island and turns two-finger scrolls into swipes: up and down fire once past a threshold;
/// left and right are followed continuously (skip and previous) and end exactly when the fingers lift.
final class IslandHostingView: NSHostingView<IslandView> {
    enum Swipe { case up, down }
    var onSwipe: ((Swipe) -> Void)?
    /// Sideways: began (return false to ignore this swipe), finger travel so far (+ right), lifted at a speed (pt/s).
    var onSideBegan: (() -> Bool)?
    var onSideChanged: ((CGFloat) -> Void)?
    var onSideEnded: ((CGFloat) -> Void)?
    /// Up and down followed continuously instead of firing once (2.0: every swipe that does something; Shazam
    /// listening: drag to stop). Began, with its way (return false for the one-shot swipe), finger travel so far
    /// (- up), lifted at a speed (pt/s).
    var onVerticalBegan: ((_ up: Bool) -> Bool)?
    var onVerticalChanged: ((CGFloat) -> Void)?
    var onVerticalEnded: ((CGFloat) -> Void)?
    /// A list in the panel under this point (top-left window points), and whether it's at its top / bottom.
    var listAt: ((CGPoint) -> (atTop: Bool, atBottom: Bool)?)?
    /// The list under the fingers when this gesture began; nil when it began elsewhere.
    private var list: (atTop: Bool, atBottom: Bool)?
    /// Whether a swipe up starting here may close: with the panel open only over the notch itself, where nothing is
    /// ever drawn, so scrolling anything in the panel never closes it.
    var swipeUpAllowedAt: ((CGPoint) -> Bool)?
    private var upAllowed = true

    private enum Axis { case undecided, vertical, verticalTracked, horizontal, slider, ignored }
    /// The slider under the fingers when this gesture began (volume, brightness, keyboard), and its value then.
    var sliderAt: ((CGPoint) -> PanelSliders.Slider?)?
    private var slider: PanelSliders.Slider?
    private var sliderStart = 0.0
    private var sliderLast = 0.0
    /// Finger travel for the whole range: about two thirds of the trackpad's height.
    private let sliderTravel: CGFloat = 300
    private var axis = Axis.undecided
    private var accX: CGFloat = 0
    private var accY: CGFloat = 0
    private var fired = false
    private var samples: [(t: TimeInterval, x: CGFloat)] = []
    private let threshold: CGFloat = 70
    /// This gesture's "began" landed on the island. A scroll that started elsewhere and drifted onto it never counts.
    private var began = false
    /// The fingers' real travel (`FingerTravel`) when the gesture began, and whether this sideways swipe is measured by
    /// it (the trackpad's touches are arriving) rather than by scroll points.
    private var fingersAtBegan = 0.0
    private var physical = false
    /// Sideways, one mm of finger travel counts as this many points: 2 cm reaches the skip's commit point.
    static let skipMillimetres = 20.0
    private static var pointsPerMillimetre: CGFloat { CGFloat(IslandStore.skipDistance / skipMillimetres) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The panel hands every scroll here (`NotchPanel.onScroll`) as well as to whatever is under the pointer, so a list
    /// in the panel can scroll while this decides whether the gesture is also a swipe.
    override func scrollWheel(with event: NSEvent) {}

    func track(_ event: NSEvent) {
        guard event.hasPreciseScrollingDeltas else { return }
        // The trackpad keeps coasting after the fingers lift; that never counts.
        guard event.momentumPhase.isEmpty else { return }
        if event.phase.contains(.began) {
            reset()
            began = true
            let p = convert(event.locationInWindow, from: nil)
            let q = CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)
            list = listAt?(q)
            slider = sliderAt?(q)
            if let slider { sliderStart = slider.value; sliderLast = (slider.value * 100).rounded() / 100 }
            upAllowed = swipeUpAllowedAt?(q) ?? true
            fingersAtBegan = FingerTravel.shared.x
        }
        // Normalise to finger movement, regardless of the natural-scrolling setting: x + is right, y - is up.
        let inverted = event.isDirectionInvertedFromDevice
        let fx = inverted ? event.scrollingDeltaX : -event.scrollingDeltaX
        let fy = inverted ? event.scrollingDeltaY : -event.scrollingDeltaY
        guard began else { return }
        if event.phase.contains(.began) || event.phase.contains(.changed) {
            accX += fx; accY += fy
            // The direction is picked once one axis clearly leads (1.5 times the other, ~34° off the axis at most),
            // so a slightly diagonal swipe down doesn't start a skip. Still unclear by 24 pt: the larger one wins.
            let travel = hypot(accX, accY)
            let clear = abs(accX) >= 1.5 * abs(accY) || abs(accY) >= 1.5 * abs(accX)
            if axis == .undecided && travel >= 8 && (clear || travel >= 24) {
                if slider != nil {
                    // Over a slider, two fingers move it, up or right for more; nothing else happens.
                    axis = .slider
                } else if abs(accX) > abs(accY) {
                    axis = (onSideBegan?() ?? false) ? .horizontal : .ignored
                    physical = FingerTravel.shared.live(at: event.timestamp)
                } else {
                    // Over a list the fingers scroll it, and over the open panel's content an up never closes it.
                    let up = accY < 0
                    let live = list == nil && (upAllowed || !up) && (onVerticalBegan?(up) ?? false)
                    axis = live ? .verticalTracked : .vertical
                }
            }
            switch axis {
            case .vertical:
                if !fired && abs(accY) >= threshold {
                    fired = true
                    let swipe: Swipe = accY < 0 ? .up : .down
                    // Over a list, the fingers scroll it. Up still closes when the list can't go that way any more:
                    // with natural scrolling, fingers up move toward the bottom (the newest message).
                    if swipe == .up && !upAllowed {
                        // Over the open panel's content: the fingers are scrolling it.
                    } else if let list {
                        let stuck = event.isDirectionInvertedFromDevice ? list.atBottom : list.atTop
                        if swipe == .up && stuck { onSwipe?(swipe) }
                    } else {
                        onSwipe?(swipe)
                    }
                }
            case .horizontal:
                let dx = physical ? CGFloat(FingerTravel.shared.x - fingersAtBegan) * Self.pointsPerMillimetre : accX
                samples.append((event.timestamp, dx))
                if samples.count > 12 { samples.removeFirst() }
                onSideChanged?(dx)
            case .slider:
                guard let slider else { break }
                // Whichever way the fingers mostly go now, counted from where they started (up and right add).
                let along = abs(accY) >= abs(accX) ? -accY : accX
                let v = min(max(sliderStart + Double(along / sliderTravel), 0), 1)
                let step = (v * 100).rounded() / 100
                if step != sliderLast {
                    // A light tick reaching either end, like a slider's detent.
                    if (step == 0 || step == 1) && sliderLast != step {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                    sliderLast = step
                    slider.set(step)
                }
            case .verticalTracked:
                samples.append((event.timestamp, accY))
                if samples.count > 12 { samples.removeFirst() }
                onVerticalChanged?(accY)
            default: break
            }
        }
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            if axis == .horizontal { onSideEnded?(velocity(at: event.timestamp)) }
            if axis == .verticalTracked { onVerticalEnded?(velocity(at: event.timestamp)) }
            reset()
        }
    }

    /// Finger speed over the last 80 ms of the swipe. A pause before lifting reads as zero.
    private func velocity(at now: TimeInterval) -> CGFloat {
        let recent = samples.filter { now - $0.t < 0.08 }
        guard let first = recent.first, let last = recent.last, last.t > first.t else { return 0 }
        return (last.x - first.x) / CGFloat(last.t - first.t)
    }

    private func reset() { axis = .undecided; accX = 0; accY = 0; fired = false; samples = []; list = nil; slider = nil; began = false; physical = false }
}

/// Owns the panel and the pointer/click/screen monitors that feed the store.
@MainActor
final class NotchController {
    let store = IslandStore()
    private var panel: NotchPanel?
    private var monitors: [Any] = []
    /// Sees every pointer move, whichever app is in front (see `installMonitors`).
    private var pointerTap: CFMachPort?
    private var lastPointer: NSPoint?
    private var screenObserver: NSObjectProtocol?
    /// Without a notch: where the island hangs, from Islet's menu bar icon (its centre x, the menu bar's bottom
    /// and its screen). nil when the icon isn't on screen.
    var menuBarAnchor: (() -> (x: CGFloat, bottom: CGFloat, screen: CGRect)?)?
    /// The last place the icon was seen, kept for when its window is away (the lock screen has no status items).
    private var lastAnchor: (x: CGFloat, bottom: CGFloat, screen: CGRect)?
    /// The island is under the menu bar icon rather than in a notch.
    var inMenuBar: Bool { store.geometry?.mode == .menuBar }

    /// An update's handoff: the new copy draws its island unseen under the old one's, then shows it in one step.
    func setIslandVisible(_ visible: Bool) { panel?.alphaValue = visible ? 1 : 0 }

    func start() {
        FingerTravel.shared.start()
        let host = IslandHostingView(rootView: IslandView(store: store))
        host.sizingOptions = []
        host.onSwipe = { [weak self] swipe in
            switch swipe {
            case .up: self?.store.swipeUp()
            case .down: self?.store.swipeDown()
            }
        }
        host.onSideBegan = { [weak self] in self?.store.skipBegan() ?? false }
        host.onSideChanged = { [weak self] dx in self?.store.skipChanged(Double(dx)) }
        host.onSideEnded = { [weak self] v in self?.store.skipEnded(velocity: Double(v)) }
        host.onVerticalBegan = { [weak self] up in self?.store.verticalBegan(up: up) ?? false }
        host.onVerticalChanged = { [weak self] dy in self?.store.verticalChanged(Double(dy)) }
        host.onVerticalEnded = { [weak self] v in self?.store.verticalEnded(velocity: Double(v)) }

        host.sliderAt = { [weak self] p in self?.store.slider(at: p) }
        host.listAt = { [weak self] p in self?.store.scrollRegion(at: p).map { ($0.atTop, $0.atBottom) } }
        host.swipeUpAllowedAt = { [weak self] p in self?.store.swipeUpAllowed(at: p) ?? true }
        let panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.onScroll = { [weak host] in host?.track($0) }
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Far above everything, and allowed on the login/lock screen (see SkyLightSpace).
        panel.level = Self.islandLevel
        panel.canBecomeVisibleWithoutLogin = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.onCancel = { [weak self] in self?.store.dismiss() }
        self.panel = panel

        store.onCharacterPalette = { [weak self] in self?.yieldToCharacterPalette() }
        store.onExpandedChange = { [weak self] expanded in
            guard let panel = self?.panel else { return }
            panel.allowsKey = expanded
            if expanded { panel.makeKey() } else if panel.isKeyWindow { panel.resignKey() }
        }

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenChanged() }
        }

        // The shape came to rest under a pointer that hasn't moved (the panel closed, a card went): hover is decided again.
        store.animator.onSettled = { [weak self] in self?.pointerChanged(force: true) }
        installMonitors()
        screenChanged()
    }

    /// The island's own level: above nearly everything, so it shows over full-screen apps and the lock screen.
    static let islandLevel = NSWindow.Level(rawValue: Int(Int32.max - 2))
    private var paletteWatch: Task<Void, Never>?

    /// Emoji & Symbols opens in its own process, in the desktop's space, so it was drawn under the island (whose window
    /// sits in the lock-screen space, above every other). While it's on screen the panel moves into the desktop's
    /// space under it, then goes back once it closes.
    func yieldToCharacterPalette() {
        paletteWatch?.cancel()
        paletteWatch = Task { [weak self] in
            var moved = false
            var seen = false
            // The picker shows within a second or two or not at all: look briefly (80 x 100 ms), then stop. Once it's
            // open, look every half second for as long as it stays, so a picker left open isn't hidden after a while.
            var looked = 0
            while seen || looked < 80 {
                looked += 1
                try? await Task.sleep(for: .milliseconds(seen ? 500 : 100))
                guard let self, !Task.isCancelled, let panel = self.panel else { return }
                if let layer = Self.characterPaletteLayer() {
                    if !seen { Self.log.notice("emoji picker open at layer \(layer)") }
                    seen = true
                    if !moved { moved = SkyLightSpace.shared.detach(panel) }
                    let under = NSWindow.Level(rawValue: min(layer - 1, Self.islandLevel.rawValue))
                    if panel.level != under { panel.level = under }
                } else if seen {
                    break
                }
            }
            guard let self, let panel = self.panel else { return }
            panel.level = Self.islandLevel
            if moved { SkyLightSpace.shared.attach(panel) }
        }
    }
    private static let log = Logger(subsystem: "com.marcogad.islet", category: "notch")

    /// The window layer of the open Emoji & Symbols picker, if it's on screen.
    private static func characterPaletteLayer() -> Int? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list {
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            guard owner == "Emoji & Symbols" || owner.contains("CharacterPalette"),
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b),
                  r.height > 100, let layer = w[kCGWindowLayer as String] as? Int else { continue }
            return layer
        }
        return nil
    }

    func setPaused(_ paused: Bool) {
        store.setPaused(paused)
        updatePanelVisibility()
    }

    // MARK: Screen

    func screenChanged() {
        let g = NotchGeometry.current() ?? menuBarGeometry()
        if g != store.geometry { store.setGeometry(g) }
        if g == nil { store.collapse() } // no island to show: an open panel doesn't wait for the next pointer move
        if let g { panel?.setFrame(g.panelFrame, display: true) }
        updatePanelVisibility()
    }

    /// No notch: the island floating under the camera, under the menu bar icon, or none, as the owner chose.
    private func menuBarGeometry() -> NotchGeometry? {
        switch NotchlessStyle.current {
        case .off: return nil
        case .bezel: return NotchGeometry.bezel()
        case .menuBar: break
        }
        if let a = menuBarAnchor?(), a.screen.contains(CGPoint(x: a.x, y: a.bottom)) { lastAnchor = a }
        guard let a = lastAnchor ?? NSScreen.main.map({ s in
            (x: s.frame.maxX - 200, bottom: s.visibleFrame.maxY, screen: s.frame)
        }) else { return nil }
        return NotchGeometry.underMenuBar(anchorX: a.x, menuBarBottom: a.bottom, screen: a.screen)
    }

    /// The menu bar icon was clicked (menu bar mode): open or close the island under it.
    func toggleFromMenuBar() {
        if store.expanded { store.collapse(); return }
        screenChanged() // the icon may have moved since
        store.expand()
    }

    private func updatePanelVisibility() {
        guard let panel else { return }
        if store.geometry != nil && !store.paused {
            panel.orderFrontRegardless()
            SkyLightSpace.shared.attach(panel) // so it also shows over the lock screen
        } else {
            panel.orderOut(nil)
        }
    }

    // MARK: Pointer

    private func installMonitors() {
        let moveMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        let clickMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

        // Global monitors see events going to other apps (the panel ignores the mouse outside the island). macOS only
        // sends pointer moves to them while the app in front asks for moves, which the desktop (Finder with no window)
        // doesn't: so a listen-only event tap watches them too. It never holds or changes an event.
        installPointerTap()
        // With the tap running, a second route for the same moves only doubles the work.
        if pointerTap == nil, let m = NSEvent.addGlobalMonitorForEvents(matching: moveMask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerChanged() }
        }) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clickMask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clickedElsewhere() }
        }) { monitors.append(m) }
        // Keys while the panel has the keyboard: search's arrows, Return and Esc, and a letter typed in the open panel
        // starting a search (DESIGN.md "Search").
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            let handled = MainActor.assumeIsolated { self?.store.handleKey(KeyPress(event)) ?? false }
            return handled ? nil : event
        }) { monitors.append(m) }
        // Local monitor covers moves while the pointer is over the panel itself.
        if let m = NSEvent.addLocalMonitorForEvents(matching: moveMask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.pointerChanged() }
            return event
        }) { monitors.append(m) }
    }

    private func installPointerTap() {
        let mask = CGEventMask(1 << CGEventType.mouseMoved.rawValue) | CGEventMask(1 << CGEventType.leftMouseDragged.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, info in
            if let info, type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                let me = Unmanaged<NotchController>.fromOpaque(info).takeUnretainedValue()
                MainActor.assumeIsolated { if let t = me.pointerTap { CGEvent.tapEnable(tap: t, enable: true) } }
            } else if let info {
                let me = Unmanaged<NotchController>.fromOpaque(info).takeUnretainedValue()
                MainActor.assumeIsolated { me.pointerChanged() }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                        eventsOfInterest: mask, callback: callback,
                                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        pointerTap = t
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    private func pointerChanged(force: Bool = false) {
        // The tap and the monitors both report most moves: one look per position is enough.
        let at = NSEvent.mouseLocation
        if at == lastPointer, !force { return }
        lastPointer = at
        let now = CACurrentMediaTime()
        pointerTrail.append((now, at))
        pointerTrail.removeAll { now - $0.t > 0.06 }
        var inside = store.isOverIsland(globalPoint: NSEvent.mouseLocation)
        // Mission Control's Spaces bar runs along the top: the island doesn't answer the pointer there, so the peek
        // (and, without a notch, the chevron) stays away and clicks reach the bar (DESIGN.md "Behaviour").
        if inside, !store.expanded, DockOverview.isOpen() { inside = false }
        // Passing through (2.0, owner 2026-12-01): a pointer sweeping across the closed island on its way somewhere
        // else (along the menu bar) doesn't count as hovering it. Slowing or stopping over it counts at once; a
        // re-check a moment later catches a pointer that stopped dead with no further move.
        if inside, !store.pointerInside, !store.expanded, passingThrough(now: now) {
            inside = false
            passRecheck?.cancel()
            passRecheck = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(70))
                guard !Task.isCancelled else { return }
                self?.pointerChanged(force: true)
            }
        }
        let ignores = !(inside && store.isInteractive(globalPoint: at))
        if panel?.ignoresMouseEvents != ignores { panel?.ignoresMouseEvents = ignores }
        store.pointerMoved(inside: inside)
    }

    /// Recent pointer positions (the last 60 ms), for its speed.
    private var pointerTrail: [(t: CFTimeInterval, p: NSPoint)] = []
    private var passRecheck: Task<Void, Never>?

    /// Moving mostly sideways faster than 1,000 pt/s: crossing, not arriving.
    private func passingThrough(now: CFTimeInterval) -> Bool {
        guard let first = pointerTrail.first, let last = pointerTrail.last, last.t - first.t > 0.008 else { return false }
        let dt = last.t - first.t
        let vx = (last.p.x - first.p.x) / dt, vy = (last.p.y - first.p.y) / dt
        return abs(vx) > 1000 && abs(vx) > 2 * abs(vy)
    }

    private func clickedElsewhere() {
        // Only global clicks arrive here, so by definition they landed outside our panel.
        let point = NSEvent.mouseLocation
        if !store.isOverIsland(globalPoint: point) { store.clickedOutside(onto: Self.owner(at: point)) }
    }

    /// The app whose window is under a point on screen (AppKit coordinates), front to back.
    private static func owner(at p: NSPoint) -> String? {
        guard let top = NSScreen.screens.first?.frame.maxY,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let q = CGPoint(x: p.x, y: top - p.y)
        for w in list {
            guard let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), r.contains(q),
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid() else { continue }
            return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        }
        return nil
    }
}

/// A key press, as the store needs it.
struct KeyPress {
    let code: UInt16
    let characters: String?
    let charactersIgnoringModifiers: String?
    let command, control: Bool
    /// The field being typed in has text selected (⌘C copies that, not the selected result).
    let fieldHasSelection: Bool
    /// A text field (the Wi-Fi password, say) has the keyboard: letters belong to it, not to a new search.
    let inTextField: Bool

    static let returnKey: UInt16 = 36, tab: UInt16 = 48, space: UInt16 = 49, delete: UInt16 = 51, escape: UInt16 = 53, enter: UInt16 = 76
    static let left: UInt16 = 123, right: UInt16 = 124, down: UInt16 = 125, up: UInt16 = 126

    @MainActor init(_ e: NSEvent) {
        code = e.keyCode
        characters = e.characters
        charactersIgnoringModifiers = e.charactersIgnoringModifiers
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        command = flags.contains(.command)
        control = flags.contains(.control)
        let responder = NSApp.keyWindow?.firstResponder as? NSTextView
        fieldHasSelection = (responder?.selectedRange().length ?? 0) > 0
        inTextField = responder != nil
    }

    /// Text to type: printable characters with no Command or Control (Option and Shift letters count).
    var plainText: Bool {
        guard !command, !control, let c = characters, !c.isEmpty else { return false }
        return c.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) }
    }
}

/// Whether Mission Control (or another of the Dock's full-screen views, like the app grid) is open. macOS posts no
/// event Islet can hear for it (the Dock's Expose notifications stay silent on macOS 26), but while it's open the Dock
/// owns a window covering the whole screen (layer 20, the menu bar stays listed: checked on macOS 27, 2026-11-23).
/// Only asked while the pointer is over the island, and at most 4 times a second.
@MainActor
enum DockOverview {
    private static var checkedAt = Date.distantPast
    private static var open = false

    static func isOpen() -> Bool {
        let now = Date()
        guard now.timeIntervalSince(checkedAt) > 0.25 else { return open }
        checkedAt = now
        open = read()
        return open
    }

    private static func read() -> Bool {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        let screens = NSScreen.screens.map(\.frame)
        return list.contains { w in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == dock.processIdentifier,
                  (w[kCGWindowLayer as String] as? Int ?? 0) >= Int(CGWindowLevelForKey(.dockWindow)),
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = b["Width"], let height = b["Height"] else { return false }
            return screens.contains { width >= $0.width - 1 && height >= $0.height - 1 }
        }
    }
}
