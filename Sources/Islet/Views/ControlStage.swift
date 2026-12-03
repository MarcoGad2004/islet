import CoreGraphics
import SwiftUI

enum ControlDetail {
    case display, sound, wifi, bluetooth, mirroring, battery, update
    var title: String {
        switch self {
        case .display: "Display"
        case .sound: "Sound"
        case .wifi: "Wi-Fi"
        case .bluetooth: "Bluetooth"
        case .mirroring: "Screen Mirroring"
        case .battery: "Battery"
        case .update: "Update"
        }
    }
}

/// The expanded panel's whole interior as one stage. Every element (sliders, tiles, the media name and artwork, the
/// detail cards) is always present and has a rectangle for each page, so changing page moves it there with a spring,
/// the same spring family as the notch's own bubble, instead of swapping views. Inner content cross-fades.
struct ControlStage: View {
    let store: IslandStore
    /// Flush with a notification pill showing: the header row goes up past the pill into the band beside the camera.
    var headerLift: CGFloat = 0
    /// Opened from quick info: what doesn't glide in from it fades in (DESIGN.md "Quick info").
    @Environment(\.quickInfoRest) private var rest
    @Environment(\.quickInfoNamespace) private var ns

    private enum Mode: Equatable { case controls, display, sound, wifi, bluetooth, mirroring, battery, update, media }

    private var mode: Mode {
        if store.expandedPage == .media, store.media != nil { return .media }
        switch store.controlDetail {
        case .display?: return .display
        case .sound?: return .sound
        case .wifi?: return .wifi
        case .bluetooth?: return .bluetooth
        case .mirroring?: return .mirroring
        case .battery?: return .battery
        case .update?: return .update
        case nil: return .controls
        }
    }

    private let W: CGFloat = 468
    /// The panel is flush with the top and the header row sits beside the camera (DESIGN.md "Flush panel").
    private var flush: Bool { store.flushLift > 0 }
    /// Flush: the header's room left of the camera, from the stage's left edge (the panel's centre is at 234).
    private var leftBand: CGFloat { 234 - CGFloat(store.geometry?.width ?? 190) / 2 - 10 }
    /// The header row's top: 0, or up past the pill when flush.
    private var headerY: CGFloat { -headerLift }
    private var H: CGFloat { store.expandedBodyHeight - 32 }
    /// The Display page moves down for the extended brightness card.
    private var xdrShift: CGFloat { (store.levels?.brightnessExtra ?? 0) > 0 ? IslandLayout.xdrCardRow : 0 }
    private let glide = IsletSpring.glide.animation

    private var below: CGRect { CGRect(x: 0, y: 36, width: W, height: H - 36) }
    private let sliderBig = CGRect(x: 0, y: 36, width: 468, height: 56)

    var body: some View {
        let mode = self.mode
        ZStack(alignment: .topLeading) {
            header(mode)
            controlsElements(mode)
            mediaElements(mode).opacity(rest)
            if let power = store.power, power.state.hasBattery {
                BatteryPage(power: power).slot(below, visible: mode == .battery)
                    .environment(\.isletPanelFitActive, mode == .battery)
            }
            if let u = store.updater, let tag = u.availableTag {
                UpdatePage(updater: u, tag: tag) { store.collapse() }.slot(below, visible: mode == .update)
            }
            if flush { notchSettings } else { gear }
        }
        .frame(width: W, height: H, alignment: .topLeading)
        .animation(glide, value: mode)
        .onChange(of: mode) { old, now in
            if old == .wifi { store.wifi?.stopBrowsingHotspots() } // a running speed test carries on in the notch
            if old == .battery { store.power?.watchDetails(false) }
            switch now {
            case .wifi: store.wifi?.refresh(); store.wifi?.browseHotspots(); Task { await store.wifi?.scan() }
            case .bluetooth: store.bluetooth?.refresh()
            case .display: store.display?.refresh(); store.levels?.refresh()
            case .sound: store.levels?.refresh()
            case .mirroring: store.sidecar?.refresh()
            case .battery: store.power?.refresh(); store.power?.watchDetails(true); PowerModeController.shared.refresh()
            default: break
            }
        }
        // The update went away while its page was open (installed from Settings): back to the controls. Notes that
        // changed meanwhile (a newer version) may need another height.
        .onChange(of: store.updater?.availableTag) { _, tag in
            guard mode == .update else { return }
            if tag == nil { store.setControlDetail(nil) } else { store.refresh() }
        }
        // The brightness slider follows the screen live while the panel shows (auto-brightness changes it quietly).
        .onAppear { store.levels?.followBrightness(true) }
        .onDisappear { store.stopPanelHotspotBrowsing(); store.levels?.followBrightness(false) }
        // The Wi-Fi page keeps its list fresh: a scan every 15 s while it is open (the first one starts on opening).
        .task(id: mode == .wifi) {
            guard mode == .wifi else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard !Task.isCancelled else { return }
                await store.wifi?.scan()
            }
        }
        #if DEBUG
        .onAppear {
            switch UserDefaults.standard.string(forKey: "IsletDebugDetail") {
            case "wifi": store.setControlDetail(.wifi)
            case "bluetooth": store.setControlDetail(.bluetooth)
            case "mirroring": store.setControlDetail(.mirroring)
            case "display": store.setControlDetail(.display)
            case "sound": store.setControlDetail(.sound)
            case "battery": store.setControlDetail(.battery)
            case "update": store.setControlDetail(.update)
            default: break
            }
        }
        #endif
    }

    // MARK: Header: the ears beside the camera

    // Controls (2.0, layout A): the time and date in the left ear, the battery in the right (as in quick info, so
    // opening from it keeps them in place). A page: its back button and name in the left ear, its own control (a
    // switch) in the right, so each has its own room. Pages without a switch (Display, Sound and the rest) leave the
    // right ear empty, as Control Center does: the slider already shows the level and the list ticks the output.

    private func header(_ mode: Mode) -> some View {
        ZStack(alignment: .topLeading) {
            // Left ear
            ZStack(alignment: .leading) {
                earClock.opacity(mode == .controls ? 1 : 0).allowsHitTesting(false)
                Button { back(mode) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                            .frame(width: 22, height: 22).background(Circle().fill(IsletColor.fill))
                        Text(title(mode)).font(IsletFont.title).foregroundStyle(IsletColor.label).lineLimit(1)
                            .contentTransition(.opacity)
                    }
                    .foregroundStyle(IsletColor.label).frame(height: 26)
                }
                .buttonStyle(.isletPress)
                .opacity(mode == .controls ? 0 : 1)
                .allowsHitTesting(mode != .controls)
            }
            .frame(width: earWidth, height: 26, alignment: flush ? .center : .leading)

            // Right ear
            HStack(spacing: 8) {
                if mode == .controls {
                    if let tag = store.updater?.availableTag { updateButton(tag).opacity(rest) }
                    if showsShazam { shazamButton.opacity(rest) }
                    if let power = store.power, power.state.hasBattery { batteryChip(power.state) }
                } else if mode == .wifi || mode == .bluetooth {
                    detailSwitch(mode)
                }
            }
            .frame(width: earWidth, height: 26, alignment: flush ? .center : .trailing)
            .offset(x: rightEarX)
        }
        .reveal(.primary)
        .offset(y: headerY)
        .opacity(headerFade)
    }

    /// Each ear's width: beside the camera when flush, else half the row (less the gear on the right).
    private var earWidth: CGFloat { flush ? leftBand : (W - 34) / 2 }
    private var rightEarX: CGFloat { flush ? W - leftBand : W - 34 - earWidth }

    private var earClock: some View {
        TimelineView(.everyMinute) { ctx in
            let time = ctx.date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
            let date = ctx.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            let t = Text(time).font(IsletFont.numbers(IsletFont.headline)).foregroundStyle(IsletColor.label)
                .quickInfoPiece(.clockTime, ns)
            let d = Text(date).font(flush ? .system(size: 9.5, weight: .medium) : IsletFont.body).foregroundStyle(IsletColor.secondary)
                .quickInfoPiece(.clockDate, ns)
            if flush { VStack(spacing: 0) { t; d }.lineLimit(1) } else { HStack(spacing: 6) { t; d }.lineLimit(1) }
        }
    }

    /// The Wi-Fi and Bluetooth pages' on/off switch, in the right ear, with "Off" before it when the radio is off.
    @ViewBuilder private func detailSwitch(_ mode: Mode) -> some View {
        let wifi = mode == .wifi
        let on = wifi ? store.wifi?.powerOn ?? false : store.bluetooth?.powerOn ?? false
        HStack(spacing: 6) {
            if !on {
                Text("Off").font(IsletFont.caption).foregroundStyle(IsletColor.tertiary).transition(.opacity)
            }
            Toggle("", isOn: Binding(get: { on }, set: { v in
                if wifi {
                    store.wifi?.setPower(v)
                    if v { Task { try? await Task.sleep(for: .seconds(2)); await store.wifi?.scan() } }
                } else { store.bluetooth?.setPower(v) }
            })).labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(IsletColor.green)
        }
        .animation(IsletSpring.snappy.animation, value: on)
        .transition(.opacity)
    }

    /// The header row's pieces, faded out while the pointer is behind the camera.
    private var headerFade: Double { store.settingsHover ? 0 : 1 }

    /// Shazam gives way while there's an update and both don't fit in the right ear beside the battery.
    private var showsShazam: Bool {
        guard Feature.shazam.isOn else { return false }
        guard flush, store.updater?.availableTag != nil else { return true }
        return Self.shazamFits(room: leftBand - 60, media: false)
    }

    /// Whether Shazam fits in `room` beside the update button, with the mini player (art and play) when it shows.
    nonisolated static func shazamFits(room: CGFloat, media: Bool) -> Bool {
        var needed: CGFloat = 52 // update, a gap and Shazam
        if media { needed += 64 }
        return needed <= room
    }

    /// A new version is out: click for its page (DESIGN.md "Update button and page"). In the ear there is only room for
    /// the arrow.
    private func updateButton(_ tag: String) -> some View {
        let version = Updater.plain(tag)
        return Button { store.setControlDetail(.update) } label: {
            Image(systemName: "arrow.down").font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(IsletColor.blue))
                .contentShape(Circle())
        }
        .buttonStyle(.isletPress)
        .accessibilityLabel("Update \(version)")
        .help("Dynamic Peninsula \(version) is available. Click to see what's new.")
        .transition(.scale(scale: 0.6).combined(with: .opacity))
    }

    private func title(_ mode: Mode) -> String {
        switch mode {
        case .media: "Now Playing"
        case .display: "Display"
        case .sound: "Sound"
        case .wifi: "Wi-Fi"
        case .bluetooth: "Bluetooth"
        case .mirroring: "Mirroring"
        case .battery: "Battery"
        case .update: "Update"
        case .controls: "Controls"
        }
    }

    private func back(_ mode: Mode) {
        // An item's page (a network, a device) goes back to its list first.
        if mode == .media { store.showControlsPage() }
        else if store.controlItem != nil { store.openControlItem(nil) }
        else { store.setControlDetail(nil) }
    }

    /// The battery in the right ear, as in quick info: the glyph, then the percentage. Click it for the battery page.
    private func batteryChip(_ s: PowerMonitor.State) -> some View {
        let low = s.percent <= 20 && !s.charging && !s.onAC
        return Button { store.setControlDetail(.battery) } label: {
            HStack(spacing: 6) {
                BatteryGlyph(percent: s.percent, tint: s.charging || s.onAC ? IsletColor.green : low ? IsletColor.red : IsletColor.label,
                             bolt: s.charging || s.onAC)
                    .frame(width: BatteryMetrics.width(height: 12), height: 12)
                    .quickInfoPiece(.batteryIcon, ns)
                Text("\(s.percent)%").font(IsletFont.numbers(IsletFont.headline)).foregroundStyle(IsletColor.label)
                    .lineLimit(1).fixedSize()
                    .quickInfoPiece(.batteryText, ns)
            }
            .fixedSize()
            .frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.isletPress)
        .help(s.charged ? "Fully charged" : s.charging ? "Charging" : s.onAC ? "Plugged in" : "On battery")
    }

    /// Names the song playing nearby: the panel closes and the notch listens (DESIGN.md "Shazam").
    private var shazamButton: some View {
        Button { store.startShazam() } label: {
            Image(systemName: "shazam.logo.fill").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ShazamView.blue)
                .frame(width: 22, height: 22).background(Circle().fill(IsletColor.fill))
                .contentShape(Circle())
        }
        .buttonStyle(.isletPress)
        .help("Shazam: name the song playing nearby")
    }

    private var gear: some View {
        SettingsGear(store: store).slot(CGRect(x: W - 26, y: headerY, width: 26, height: 26)).opacity(rest)
    }

    /// Flush, there's no gear: the camera's area is the Settings button (owner's request, 2026-11-23; the hot spot is
    /// in IslandView, exactly the notch). With the pointer there the header row fades and "Click to open | ⚙ Settings"
    /// fades in on each side of it.
    private var notchSettings: some View {
        let notch = CGFloat(store.geometry?.width ?? 190)
        let left = 234 - notch / 2
        return ZStack(alignment: .topLeading) {
            Text("Click to open").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.isletSecondary)
                .frame(width: left - 10, height: 26, alignment: .trailing)
                .offset(y: headerY)
            HStack(spacing: 5) {
                Image(systemName: "gearshape.fill").font(.system(size: 11, weight: .semibold))
                Text("Settings").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Color.isletText)
            .frame(height: 26)
            .offset(x: left + notch + 10, y: headerY)
        }
        .opacity(store.settingsHover ? 1 : 0)
        .allowsHitTesting(false)
        .opacity(rest)
    }

    // MARK: Controls (layout A)

    // Under the ears (owner, 2026-12-01, option 6): Wi-Fi, Bluetooth and AirDrop as rows in one card on the left; on the
    // right the player across the column (cover, a two-line name, the artist, play/pause), then Mirroring and Messages
    // as tiles with the icon above the name; brightness and volume along the bottom.
    // Mock-up: https://claude.ai/artifact/H1rGRCPeF8GStNEoFevRWX

    private let colW: CGFloat = 230
    private let tileH: CGFloat = 84
    private var gridH: CGFloat { tileH * 2 + 8 }
    private var playerRect: CGRect { CGRect(x: W - colW, y: 36, width: colW, height: tileH) }
    private func row(_ i: Int) -> CGRect { CGRect(x: 0, y: 36 + CGFloat(i) * gridH / 3, width: colW, height: gridH / 3) }
    private var columnRect: CGRect { CGRect(x: 0, y: 36, width: colW, height: gridH) }
    private var mirrorRect: CGRect { CGRect(x: W - colW, y: 36 + tileH + 8, width: (colW - 8) / 2, height: tileH) }
    private var messagesRect: CGRect { CGRect(x: W - (colW - 8) / 2, y: 36 + tileH + 8, width: (colW - 8) / 2, height: tileH) }
    private var brightSmall: CGRect { CGRect(x: 0, y: 44 + gridH, width: colW, height: 36) }
    private var volumeSmall: CGRect { CGRect(x: W - colW, y: 44 + gridH, width: colW, height: 36) }

    @ViewBuilder private func controlsElements(_ mode: Mode) -> some View {
        let inControls = mode == .controls
        let tileShape = RoundedRectangle(cornerRadius: IsletRadius.md, style: .continuous)
        // The cards behind the player and the rows: they stay while their contents fly to a page, and fade.
        IsletCard(shape: tileShape).slot(playerRect, visible: inControls, reveal: .primary).opacity(rest)
            .onTapGesture { if store.media != nil { store.showMediaPage() } }
        if store.media == nil {
            NotPlayingFace().slot(playerRect, visible: inControls, reveal: .primary).opacity(rest)
        }
        IsletCard(shape: tileShape).slot(columnRect, visible: inControls, reveal: .primary).opacity(rest)

        if let wifi = store.wifi {
            card(rect: row(0), boxed: false, active: mode == .wifi, mode: mode, detailHeight: 232) {
                RowFace(icon: !wifi.isConnected ? "wifi.slash" : wifi.hotspot ? "personalhotspot" : "wifi",
                        title: wifi.hotspot ? "Hotspot" : "Wi-Fi",
                        status: wifi.shortStatus ?? "Off", on: wifi.powerOn,
                        toggle: { wifi.setPower(!wifi.powerOn) }, open: { store.setControlDetail(.wifi) },
                        iconPiece: .wifiIcon, statusPiece: .wifiName)
            } detail: { WiFiContent(wifi: wifi, item: store.controlItem, open: { store.openControlItem($0) }).frame(width: W, height: below.height, alignment: .topLeading) }
        }
        if let bt = store.bluetooth {
            let connected = bt.devices.filter(\.connected)
            card(rect: row(1), boxed: false, active: mode == .bluetooth, mode: mode, detailHeight: 232) {
                RowFace(icon: "bluetooth", title: "Bluetooth",
                        status: !bt.powerOn ? "Off" : (connected.count == 1 ? connected[0].name : (connected.isEmpty ? "On" : "\(connected.count) devices")),
                        on: bt.powerOn, toggle: { bt.setPower(!bt.powerOn) }, open: { store.setControlDetail(.bluetooth) },
                        iconPiece: QuickInfoView.showsBluetooth(store) ? .bluetoothIcon : nil,
                        statusPiece: QuickInfoView.showsBluetooth(store) ? .bluetoothName : nil)
            } detail: { BluetoothContent(bt: bt, store: store).frame(width: W, height: below.height, alignment: .topLeading) }
        }
        if let ad = store.airdrop {
            RowFace(icon: "dot.radiowaves.left.and.right", title: "AirDrop", status: ad.mode.status, on: ad.mode != .off,
                    toggle: { ad.openAirDrop(); store.collapse() }, open: { ad.openAirDrop(); store.collapse() })
                .slot(row(2), visible: inControls, reveal: .secondary)
                .opacity(rest)
        }

        card(rect: mirrorRect, active: mode == .mirroring, mode: mode, detailHeight: 148) {
            RowFace(icon: "rectangle.on.rectangle", title: "Mirroring", status: Self.mirroringStatus(store.sidecar), on: false,
                    stacked: true,
                    toggle: { store.setControlDetail(.mirroring) }, open: { store.setControlDetail(.mirroring) })
        } detail: { MirroringContent(sidecar: store.sidecar).frame(width: W, height: below.height, alignment: .topLeading) }

        if Feature.messages.isOn, let m = store.messages {
            RowFace(icon: "message.fill", title: "Messages", status: m.unreadCount > 0 ? "\(m.unreadCount) new" : "Recent",
                    on: true, onColor: IsletColor.green, stacked: true,
                    toggle: { store.openInbox() }, open: { store.openInbox() })
                .background(IsletCard(shape: tileShape))
                .slot(messagesRect, visible: inControls, reveal: .secondary)
                .opacity(rest)
        }

        if let levels = store.levels {
            let bright = mode == .display
            SliderCard(icon: "sun.max.fill", value: levels.brightness, enabled: levels.brightnessAvailable, large: bright,
                       iconAction: { if !bright { store.setControlDetail(.display) } },
                       set: { levels.setBrightness($0) }, expand: { store.setControlDetail(.display) }, extra: levels.brightnessExtra,
                       scrolls: inControls || bright)
                .slot(bright ? sliderBig : brightSmall, visible: inControls || bright, reveal: .detail)
                .opacity(rest)
            // Extended brightness on: what it costs, under the slider, and a way back to 100.
            XDRCard(extra: levels.brightnessExtra) { levels.endExtendedBrightness() }
                .slot(CGRect(x: 0, y: 102, width: W, height: IslandLayout.xdrCardHeight), visible: bright && levels.brightnessExtra > 0)
            // Keyboard backlight: only on the Display page, under the screen's slider, when the Mac has one.
            SliderCard(icon: levels.keyboard == 0 ? "light.min" : "light.max", value: levels.keyboard, enabled: true, large: true,
                       iconAction: {}, set: { levels.setKeyboard($0) }, expand: {}, scrolls: bright && levels.keyboardAvailable)
                .slot(CGRect(x: 0, y: 102 + xdrShift, width: W, height: 56), visible: bright && levels.keyboardAvailable)
            let loud = mode == .sound
            SliderCard(icon: levels.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", value: levels.muted ? 0 : levels.volume,
                       enabled: true, large: loud,
                       iconAction: { if loud { levels.toggleMute() } else { store.setControlDetail(.sound) } },
                       set: { levels.setVolume($0) }, expand: { store.setControlDetail(.sound) }, scrolls: inControls || loud)
                .slot(loud ? sliderBig : volumeSmall, visible: inControls || loud, reveal: .detail)
                .opacity(rest)
            SoundOutputList(levels: levels).slot(CGRect(x: 0, y: 102, width: W, height: max(H - 102, 60)), visible: loud)
                .environment(\.isletPanelFitActive, loud)
        }
        if let d = store.display {
            let y: CGFloat = (store.levels?.keyboardAvailable == true ? 168 : 102) + xdrShift
            DisplayToggleRow(display: d).slot(CGRect(x: 0, y: y, width: W, height: 62), visible: mode == .display)
        }
    }

    /// A tile or row that becomes a full-width page: its frame glides, the face and the page cross-fade. Rows (`boxed`
    /// false) sit on the column's card, so they have no box of their own.
    private func card<Face: View, Detail: View>(rect: CGRect, boxed: Bool = true, active: Bool, mode: Mode, detailHeight: CGFloat,
                                                @ViewBuilder face: () -> Face, @ViewBuilder detail: () -> Detail) -> some View {
        let r = active ? below : rect
        let shape = RoundedRectangle(cornerRadius: IsletRadius.md, style: .continuous)
        return ZStack(alignment: .topLeading) {
            face().frame(width: rect.width, height: rect.height, alignment: .topLeading)
                .opacity(mode == .controls ? 1 : 0).allowsHitTesting(mode == .controls)
            detail().environment(\.isletPanelFitActive, active).opacity(active ? 1 : 0).allowsHitTesting(active)
        }
        .frame(width: r.width, height: r.height, alignment: .topLeading)
        // The fill is the card's own background, sized by the card's frame, and drawn afresh on each page change:
        // a fill that shrank back from the detail page sometimes stopped drawing, leaving the tile without its card.
        // Open, the page sits straight on the island: the tile's box fades away as it glides out, and back as it returns.
        .background(IsletCard(shape: shape).id(active).transition(.identity).opacity(active || !boxed ? 0 : rest))
        // While pieces glide in from quick info they start outside the tile, so the clip opens up until they land.
        .clipShape(RoundedRectangle(cornerRadius: IsletRadius.md, style: .continuous).inset(by: rest < 1 || !boxed ? -600 : 0))
        // Rows and tiles arrive once the opening panel has room for them (Design/Reveal.swift).
        .reveal(.secondary)
        .offset(x: r.minX, y: r.minY)
        .opacity(mode == .controls || active ? 1 : 0)
        .allowsHitTesting(mode == .controls || active)
    }

    private static func mirroringStatus(_ sidecar: SidecarController?) -> String {
        if let s = sidecar, s.devices.contains(where: \.connected) { return "iPad" }
        var ids = [CGDirectDisplayID](repeating: 0, count: 8); var n: UInt32 = 0
        CGGetOnlineDisplayList(8, &ids, &n)
        return n > 1 ? "\(n) displays" : "Displays"
    }

    // MARK: Media: the player tile becomes the Now Playing page

    @ViewBuilder private func mediaElements(_ mode: Mode) -> some View {
        if let m = store.media, let monitor = store.mediaMonitor {
            let isMedia = mode == .media
            let shown = isMedia || mode == .controls
            // The cover is drawn at 80 pt and scaled: 44 pt in the player tile, 56 pt on the page.
            ArtworkView(image: m.artwork, size: 80, radius: 14, playing: m.playing)
                .frame(width: 80, height: 80, alignment: .topLeading)
                .scaleEffect(isMedia ? 56.0 / 80 : 44.0 / 80, anchor: .topLeading)
                .offset(x: isMedia ? 0 : playerRect.minX + 10, y: isMedia ? 58 : playerRect.minY + 20)
                .opacity(shown ? 1 : 0)
                .onTapGesture { if isMedia { monitor.activatePlayer(); store.collapse() } else { store.showMediaPage() } }
                .task(id: "\(m.bundleID)|\(m.title)|\(isMedia)") {
                    guard isMedia else { return }
                    monitor.refreshSite()
                    // Music and Spotify: keep shuffle and repeat true to the app while the page is open.
                    while m.hasShuffleRepeat, !Task.isCancelled {
                        await monitor.refreshModes()
                        try? await Task.sleep(for: .seconds(3))
                    }
                }

            // Play is in the button row below for every player (2.0, option C). Players without shuffle and repeat give
            // their name the width beside the cover (less previous and next, where the player has them) and two lines;
            // Music and Spotify keep one line beside shuffle, previous, next and repeat.
            let modes = m.hasShuffleRepeat
            let tw: CGFloat = modes ? 142 : 76
            let wide = isMedia && !modes
            let wideWidth = (W - 68 - (m.isBrowser ? 0 : 76)) * 17 / 15
            // In the tile (option 6), the name stops short of play/pause and wraps to two lines; the name and artist
            // sit centred in the tile's height.
            let tileText: CGFloat = colW - 64 - 36 - 20
            let tileTitle = tileText * 17 / 13
            let twoLines = Self.textWidth(m.title, size: 13) > tileText
            let tileTop = playerRect.minY + (tileH - ((twoLines ? 34 : 17) + 16)) / 2
            Text(m.title)
                .font(.system(size: 17, weight: .semibold)).lineLimit(wide || !isMedia ? 2 : 1)
                .foregroundStyle(Color.isletText)
                .frame(width: wide ? wideWidth : isMedia ? (W - 68 - tw - 6) * 17 / 15 : tileTitle,
                       height: wide || (!isMedia && twoLines) ? 44 : 22, alignment: .topLeading)
                .scaleEffect(isMedia ? 15.0 / 17 : 13.0 / 17, anchor: .topLeading)
                .offset(x: isMedia ? 68 : playerRect.minX + 64, y: isMedia ? 58 : tileTop)
                .opacity(shown ? 1 : 0)
                .allowsHitTesting(shown)
                .onTapGesture { if !isMedia { store.showMediaPage() } }

            (Text(m.artist).foregroundStyle(Color.isletSecondary)
                + Text(m.album.isEmpty ? "" : (m.artist.isEmpty ? m.album : " · \(m.album)")).foregroundStyle(Color.isletTertiary))
                .font(.system(size: 12.5)).lineLimit(1)
                .slot(isMedia ? CGRect(x: 68, y: 79, width: modes ? W - 68 - tw - 6 : 254, height: 17)
                              : CGRect(x: playerRect.minX + 64, y: tileTop + (twoLines ? 34 : 17), width: tileText, height: 17),
                      visible: shown)

            // In the tile, every player has one big play/pause at its right end (option 6); skip and the timeline are
            // on the Now Playing page.
            Button { monitor.togglePlayPause() } label: {
                Image(systemName: m.playing ? "pause.fill" : "play.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.black)
                    .frame(width: 36, height: 36).background(Circle().fill(Color.white))
                    .contentTransition(.symbolEffect(.replace))
            }.buttonStyle(.isletPress)
                .slot(CGRect(x: W - 36 - 12, y: playerRect.minY + (tileH - 36) / 2, width: 36, height: 36), visible: mode == .controls)

            // Beside the name: Music and Spotify have shuffle, previous, next and repeat; other players previous and
            // next; a browser nothing, as its next and previous are the page's own (a playlist, up next).
            HStack(spacing: modes ? 2 : 8) {
                if modes {
                    MediaModeButton(symbol: "shuffle", help: "Shuffle", on: m.shuffle) { monitor.setShuffle(!m.shuffle) }
                }
                if !m.isBrowser { transport("backward.fill", 17) { monitor.previous() } }
                if !m.isBrowser { transport("forward.fill", 17) { monitor.next() } }
                if modes {
                    MediaModeButton(symbol: m.repeatMode == 2 ? "repeat.1" : "repeat", help: "Repeat", on: m.repeatMode > 1) { monitor.cycleRepeat() }
                }
            }
            .frame(width: tw, height: 40)
            .scaleEffect(isMedia ? 1 : 0.84, anchor: .trailing)
            .slot(CGRect(x: W - tw - (isMedia ? 0 : 6), y: isMedia ? 54 : playerRect.minY + 12, width: tw, height: 40),
                  visible: isMedia && (modes || !m.isBrowser))

            // A browser's reported position can't be trusted, so there the scrubber gives way to the website it plays from.
            // Under a two-line name both sit a little lower.
            let lineY: CGFloat = modes ? 96 : 100
            Scrubber(media: m) { monitor.seek(to: $0) }
                .slot(CGRect(x: 68, y: lineY - 3, width: W - 68, height: 24), visible: isMedia && !m.isBrowser)
            siteLine(m, monitor)
                .slot(CGRect(x: 68, y: lineY, width: W - 68, height: 18), visible: isMedia && m.isBrowser)

            MediaStatusStrip(store: store).slot(CGRect(x: 0, y: 30, width: W, height: 22), visible: isMedia)
            MediaControlRow(media: m, monitor: monitor).slot(CGRect(x: 0, y: 122, width: W, height: 62), visible: isMedia)

            // The player's icon in the right ear.
            SourceIcon(bundleID: m.bundleID, size: 20, playing: m.playing)
                .slot(CGRect(x: flush ? W - leftBand / 2 - 10 : W - 26 - 10 - 20, y: 3 + headerY, width: 20, height: 20), visible: isMedia)
                .opacity(headerFade)
        }
    }

    /// How wide `text` is in the semibold system font at `size`, to tell whether the tile's name needs two lines.
    private static func textWidth(_ text: String, size: CGFloat) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]).width)
    }

    /// The website, then the browser's name: "YouTube · Zen". Only the browser's name when the site isn't known.
    private func siteLine(_ m: MediaInfo, _ monitor: MediaMonitor) -> some View {
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: m.bundleID).first?.localizedName ?? ""
        let site = monitor.site
        return HStack(spacing: 5) {
            Image(systemName: "globe").font(.system(size: 10.5, weight: .medium)).foregroundStyle(Color.isletTertiary)
            (Text(site ?? app).foregroundStyle(Color.isletSecondary)
                + Text(site != nil && !app.isEmpty ? " · \(app)" : "").foregroundStyle(Color.isletTertiary))
                .font(.system(size: 11.5, weight: .medium)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .help(site ?? app)
    }

    private func transport(_ name: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).font(.system(size: size)).foregroundStyle(Color.isletText).frame(width: 34, height: 38) }
            .buttonStyle(.isletPress)
    }
}

// MARK: - Placement

extension View {
    /// Gives the view a rectangle on the stage. Changing the rectangle (or visibility) animates with the stage's spring.
    /// `reveal`: as the panel opens, the piece arrives when the shape has room for it (Design/Reveal.swift).
    func slot(_ r: CGRect, visible: Bool = true, clip: CGFloat = 0, reveal role: RevealRole? = nil) -> some View {
        frame(width: r.width, height: r.height, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: clip, style: .continuous))
            .reveal(role ?? .primary, enabled: role != nil)
            .offset(x: r.minX, y: r.minY)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
    }
}

// MARK: - Tile face and slider card

/// Control Center style, 2.0 layout A: a round icon (tap it to switch) beside the name and status (tap the rest to
/// open). Used for the rows in the left card and the tiles on the right.
struct RowFace: View {
    var icon: String
    var title: String
    var status: String
    var on: Bool
    var onColor: Color = IsletColor.blue
    /// The small tiles (Mirror, Messages): a smaller circle and tighter padding.
    var compact = false
    /// The square tiles (Mirroring, Messages; 2.0 option 6): the icon above the name, so the name gets the tile's width.
    var stacked = false
    var toggle: () -> Void
    var open: () -> Void
    /// Opened from quick info, these glide in from it; the rest of the row fades in.
    var iconPiece: QuickInfoPieceID? = nil
    var statusPiece: QuickInfoPieceID? = nil
    @Environment(\.quickInfoRest) private var rest
    @Environment(\.quickInfoNamespace) private var ns

    var body: some View {
        if stacked { stackedBody } else { rowBody }
    }

    private var iconButton: some View {
        let d: CGFloat = compact ? 26 : IsletSpace.tileIcon
        return Button(action: toggle) {
            ZStack {
                Circle().fill(on ? onColor : Color(hex: 0x3A3A3C))
                glyph.foregroundStyle(.white)
            }.frame(width: d, height: d)
            .modifier(PieceOrRest(piece: iconPiece, ns: ns, rest: rest))
        }.buttonStyle(IsletSymbolPress(shape: Circle(), effect: .bounce))
    }

    private var stackedBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            iconButton
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(IsletFont.body).fontWeight(.semibold).foregroundStyle(IsletColor.label).lineLimit(1)
                    .minimumScaleFactor(0.85).opacity(rest)
                Text(status).font(IsletFont.caption).foregroundStyle(IsletColor.secondary).lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .modifier(PieceOrRest(piece: statusPiece, ns: ns, rest: rest))
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }

    private var rowBody: some View {
        let d: CGFloat = compact ? 26 : IsletSpace.tileIcon
        return HStack(spacing: compact ? 8 : 10) {
            Button(action: toggle) {
                ZStack {
                    Circle().fill(on ? onColor : Color(hex: 0x3A3A3C))
                    glyph.foregroundStyle(.white)
                }.frame(width: d, height: d)
                .modifier(PieceOrRest(piece: iconPiece, ns: ns, rest: rest))
            }.buttonStyle(IsletSymbolPress(shape: Circle(), effect: .bounce))
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(IsletFont.body).fontWeight(.semibold).foregroundStyle(IsletColor.label).lineLimit(1)
                    .opacity(rest)
                Text(status).font(IsletFont.caption).foregroundStyle(IsletColor.secondary).lineLimit(1)
                    .modifier(PieceOrRest(piece: statusPiece, ns: ns, rest: rest))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, compact ? 8 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }

    @ViewBuilder private var glyph: some View {
        if icon == "bluetooth" { BluetoothGlyph().frame(width: compact ? 10 : 11, height: compact ? 14 : 16) }
        else { IsletSymbol(name: icon, size: compact ? 12 : 13) }
    }
}

/// The player tile with nothing playing.
struct NotPlayingFace: View {
    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: IsletRadius.sm, style: .continuous).fill(IsletColor.fill)
                .frame(width: 44, height: 44)
                .overlay(Image(systemName: "music.note").font(.system(size: 17, weight: .semibold)).foregroundStyle(IsletColor.tertiary))
            Text("Not Playing").font(IsletFont.headline).foregroundStyle(IsletColor.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .allowsHitTesting(false)
    }
}

/// The brightness or volume slider: condensed on the controls page, large on its own page. One view, so it glides.
struct SliderCard: View {
    var icon: String
    var value: Double
    var enabled: Bool
    var large: Bool
    var iconAction: () -> Void
    var set: (Double) -> Void
    var expand: () -> Void
    /// Extended brightness past 100: drawn in red over the fill, the number counts on, and an XDR label shows.
    var extra = 0.0
    /// On show and usable: two fingers over the card move it (`PanelSliders`).
    var scrolls = true
    @State private var id = UUID()

    var body: some View {
        card
            .background(GeometryReader { g in
                let frame = g.frame(in: .global)
                Color.clear
                    .onAppear { register(frame) }
                    .onChange(of: frame) { _, f in register(f) }
                    .onChange(of: value) { register(frame) }
                    .onChange(of: scrolls) { register(frame) }
                    .onChange(of: enabled) { register(frame) }
            })
            .onDisappear { PanelSliders.shared.set(id, nil) }
    }

    private func register(_ frame: CGRect) {
        PanelSliders.shared.set(id, scrolls && enabled ? .init(frame: frame, value: value, set: set) : nil)
    }

    private var card: some View {
        HStack(spacing: large ? 12 : 10) {
            Button(action: iconAction) {
                Image(systemName: icon).font(.system(size: large ? 15 : 13, weight: .semibold)).frame(width: large ? 22 : 20)
            }.buttonStyle(.isletPress)
            ValueSlider(value: value, height: large ? 14 : 8, enabled: enabled, onChange: set, onTap: large ? nil : expand, extra: extra)
            if extra > 0 {
                XDRBadge(large: large).transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            RollingNumber(value: value + extra, suffix: "%", size: large ? 13 : 12)
                .frame(width: large ? 42 : 38, alignment: .trailing)
        }
        .animation(.levelGlide, value: extra > 0)
        .foregroundStyle(Color.isletText)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(IsletCard(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture { if !large { expand() } }
    }
}

/// Where the panel's sliders are (top-left window points), their value and how to set it, so two fingers over one
/// move it (owner, 2026-12-02; DESIGN.md "Gestures", "Over a slider").
@MainActor
final class PanelSliders {
    static let shared = PanelSliders()
    struct Slider { var frame: CGRect; var value: Double; var set: (Double) -> Void }
    private var sliders: [UUID: Slider] = [:]
    func set(_ id: UUID, _ s: Slider?) { sliders[id] = s }
    func slider(at p: CGPoint) -> Slider? { sliders.values.first { $0.frame.contains(p) } }
}

/// "XDR" in red: extended brightness is on.
struct XDRBadge: View {
    var large = false
    var body: some View {
        Text("XDR").font(.system(size: large ? 10 : 9, weight: .heavy)).foregroundStyle(Color.isletRedText)
            .padding(.horizontal, large ? 6 : 5).frame(height: large ? 18 : 16)
            .background(Capsule().fill(Color.isletRed.opacity(0.18)))
            .fixedSize()
    }
}

/// The Display page while extended brightness is on: what it costs and a way back to 100.
struct XDRCard: View {
    var extra: Double
    var turnOff: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(Color.isletRed.opacity(0.2))
                Image(systemName: "sun.max.trianglebadge.exclamationmark.fill").font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.isletRedText)
            }.frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text("XDR brightness is on").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.isletText)
                Text("Uses more battery and makes the Mac warmer. Turns off when the screen sleeps, below 20% battery or if it runs hot.")
                    .font(.system(size: 11)).foregroundStyle(Color.isletSecondary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button(action: turnOff) {
                Text("Turn Off").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.isletText)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(Capsule().fill(Color(hex: 0x3A3A3C)))
                    .contentShape(Capsule())
            }.buttonStyle(.isletPress)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(IsletCard(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
    }
}

/// A slider that adjusts while dragging and, when tapped without moving, asks for more room.
struct ValueSlider: View {
    var value: Double
    var height: CGFloat = 8
    var enabled = true
    var onChange: (Double) -> Void
    var onTap: (() -> Void)?
    /// Extended brightness past 100, on the same scale: a red fill over the white one from the left.
    var extra = 0.0
    @State private var dragged = false

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: 0x48484A))
                Capsule().fill(Color.white).frame(width: max(height, w * CGFloat(min(max(value, 0), 1))))
                    // Keys and outside changes glide; a drag follows the pointer directly.
                    .animation(dragged ? nil : .levelGlide, value: value)
                Capsule().fill(Color.isletRed).frame(width: extra > 0 ? max(height, w * CGFloat(min(extra, 1))) : 0)
                    .opacity(extra > 0 ? 1 : 0)
                    .animation(.levelGlide, value: extra)
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    guard enabled else { return }
                    if !dragged && abs(g.translation.width) < 3 { return }
                    dragged = true
                    onChange(Double(min(max(g.location.x / w, 0), 1)))
                }
                .onEnded { g in
                    if !dragged {
                        if let onTap { onTap() } else if enabled { onChange(Double(min(max(g.location.x / w, 0), 1))) }
                    }
                    dragged = false
                })
            .opacity(enabled ? 1 : 0.4)
        }
    }
}

/// SF Symbols has no Bluetooth rune; this draws it.
struct BluetoothGlyph: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            var p = Path()
            p.move(to: CGPoint(x: 0.05 * w, y: 0.28 * h)); p.addLine(to: CGPoint(x: 0.95 * w, y: 0.72 * h))
            p.addLine(to: CGPoint(x: 0.5 * w, y: h)); p.addLine(to: CGPoint(x: 0.5 * w, y: 0))
            p.addLine(to: CGPoint(x: 0.95 * w, y: 0.28 * h)); p.addLine(to: CGPoint(x: 0.05 * w, y: 0.72 * h))
            ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
    }
}

/// A piece that glides in from quick info, or otherwise fades in with the rest of the panel.
private struct PieceOrRest: ViewModifier {
    let piece: QuickInfoPieceID?
    let ns: Namespace.ID?
    let rest: Double
    func body(content: Content) -> some View {
        if let piece { content.quickInfoPiece(piece, ns) } else { content.opacity(rest) }
    }
}
