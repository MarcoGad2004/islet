import CoreGraphics
import SwiftUI


/// "Wi-Fi Settings…" and the like: a small glass button.
struct SettingsLink: View {
    var title: String
    var pane: String
    var body: some View {
        Button { SystemSettings.open(pane) } label: {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(IsletInk.primary)
                .padding(.horizontal, 10).frame(height: 22)
                .background(IsletCard(shape: Capsule()))
                .contentShape(Capsule())
        }.buttonStyle(.isletPress)
    }
}

// MARK: - Detail page parts (no box: the page sits straight on the island)

/// A small caps label over a group of rows.
struct SectionLabel: View {
    var text: String
    var body: some View {
        Text(text).font(.system(size: 10, weight: .semibold)).tracking(0.8).foregroundStyle(Color.isletTertiary)
            .padding(.leading, 8).padding(.top, 8).padding(.bottom, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One row on a detail page, Control Center style: the icon in a small circle, the name, a detail on the right. It
/// lights up under the pointer; the selected one (the network you're on, the current output, a connected device) sits
/// on a glass pill with its icon in blue.
struct DetailRow<Icon: View, Trailing: View>: View {
    var title: String
    var selected = false
    /// A full-width line under the row (the speed test's progress and result); the row grows to hold it.
    var note: String? = nil
    var noteColor = Color.isletText
    /// At the end of the note's line, under the row's trailing buttons (the speed test's button).
    var accessory: AnyView? = nil
    /// Shown in place of `note` (the speed test's running figures, whose numbers roll on their own).
    var noteView: AnyView? = nil
    /// The item's own page (2.0): an ⓘ at the row's end while the pointer is on the row, as in System Settings.
    var info: (() -> Void)? = nil
    var action: () -> Void
    @ViewBuilder var icon: () -> Icon
    @ViewBuilder var trailing: () -> Trailing
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    ZStack {
                        Circle().fill(selected ? Color(hex: 0x0A84FF) : Color.white.opacity(0.1))
                        icon().font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(selected ? Color.white : Color.isletSecondary)
                    }.frame(width: 24, height: 24)
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.isletText).lineLimit(1)
                    Spacer(minLength: 6)
                    // At its own width: the stack offers it only an even share of the space beside the Spacer, which
                    // wrapped "LTE" with room to spare. A long name is what gets cut off.
                    trailing().fixedSize(horizontal: true, vertical: false)
                    // Pops in on Bouncy (scale, blur and fade, as content arriving) and leaves on Exit.
                    if let info, hover {
                        DetailInfoButton(action: info)
                            .transition(.materialize(anchor: .center, exitScale: 0.6, reduceMotion: reduceMotion))
                    }
                }
                .frame(height: 34)
                if note != nil || accessory != nil || noteView != nil {
                    HStack(spacing: 8) {
                        if let noteView {
                            noteView.font(.system(size: 11, weight: .semibold)).foregroundStyle(noteColor)
                                .minimumScaleFactor(0.85)
                        } else if let note {
                            Text(note).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(noteColor)
                                .lineLimit(1).minimumScaleFactor(0.85)
                                .contentTransition(.identity)
                                .transition(.opacity)
                        }
                        Spacer(minLength: 6)
                        accessory
                    }
                    .padding(.leading, 34).padding(.bottom, 8)
                }
            }
            .padding(.horizontal, 8)
            .background {
                if selected { IsletCard(shape: shape) }
                else { shape.fill(Color.white.opacity(hover ? 0.07 : 0)) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.isletPress)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

/// The bottom of a detail page: a status on the left, the Settings button on the right.
private struct DetailFooter<Status: View>: View {
    var link: String
    var pane: String
    /// A button of the same look before the Settings link (Wi-Fi's Known Networks).
    var beside: (title: String, action: () -> Void)? = nil
    @ViewBuilder var status: () -> Status
    var body: some View {
        HStack(spacing: 8) {
            status()
            Spacer()
            if let beside {
                Button(action: beside.action) {
                    Text(beside.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(IsletInk.primary)
                        .padding(.horizontal, 10).frame(height: 22)
                        .background(IsletCard(shape: Capsule()))
                        .contentShape(Capsule())
                }
                .buttonStyle(.isletPress)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
            SettingsLink(title: link, pane: pane)
        }
        .padding(.leading, 8).padding(.bottom, 4)
    }
}

// MARK: - Source icon

/// The app that is playing the audio (Music, Spotify, a browser...), shown instead of the level bars.
struct SourceIcon: View {
    var bundleID: String
    var size: CGFloat
    var playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor private static var cache: [String: NSImage] = [:]

    var body: some View {
        Group {
            if let icon = Self.icon(bundleID) {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: size * 0.6)).foregroundStyle(Color.isletSecondary)
            }
        }
        .frame(width: size, height: size)
        .opacity(playing ? 1 : 0.45)
        .scaleEffect(playing || reduceMotion ? 1 : 0.9)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : playing ? IsletSpring.bouncy.animation : IsletSpring.snappy.animation,
                   value: playing)
    }

    @MainActor static func icon(_ id: String) -> NSImage? {
        if let c = cache[id] { return c }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let img = NSWorkspace.shared.icon(forFile: url.path)
        cache[id] = img
        return img
    }
}

// MARK: - Display and sound

struct DisplayToggleRow: View {
    let display: DisplayToggles

    var body: some View {
        HStack(spacing: 10) {
            toggleTile("Dark Mode", icon: "circle.lefthalf.filled", on: display.darkMode) { display.setDarkMode(!display.darkMode) }
            if display.nightShiftSupported { toggleTile("Night Shift", icon: "sun.max.circle.fill", on: display.nightShift) { display.setNightShift(!display.nightShift) } }
            if display.trueToneSupported { toggleTile("True Tone", icon: "sun.dust.fill", on: display.trueTone) { display.setTrueTone(!display.trueTone) } }
        }
    }

    private func toggleTile(_ title: String, icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(on ? Color(hex: 0x0A84FF) : Color(hex: 0x3A3A3C))
                    Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                }.frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.isletText).lineLimit(1)
                    Text(on ? "On" : "Off").font(.system(size: 11)).foregroundStyle(Color.isletSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(IsletCard(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.buttonStyle(.isletPress)
    }
}

/// The Sound page under the slider: the outputs, as Control Center lists them, with the Settings button at the bottom
/// as on the Wi-Fi and Bluetooth pages.
struct SoundOutputList: View {
    let levels: LevelsController

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            PanelScrollView {
                VStack(spacing: 2) {
                    SectionLabel(text: "OUTPUT")
                    ForEach(levels.devices) { d in
                        let icon = BluetoothController.icon(name: d.name, major: 0)
                        DetailRow(title: d.name, selected: d.name == levels.outputName, action: { levels.selectOutput(d) }) {
                            Image(systemName: icon == "dot.radiowaves.left.and.right" ? "speaker.wave.2.fill" : icon)
                        } trailing: { EmptyView() }
                    }
                }
            }
            .frame(maxHeight: .infinity)
            DetailFooter(link: "Sound Settings…", pane: SystemSettings.sound) { EmptyView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Wi-Fi

/// A phone's cellular bars and a battery icon, as Wi-Fi Settings shows them: on the Wi-Fi page (phones offering their
/// hotspot, and the one this Mac is on) and in quick info. The phone only reports its battery in quarters, so it's an
/// icon rather than a misleading percentage.
struct HotspotDetail: View {
    let phone: InstantHotspot
    var size: CGFloat = 10
    var color: Color = .isletTertiary

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                Image(systemName: "cellularbars", variableValue: Double(phone.bars) / 4)
                // "5G", "LTE": after the bars, as the iPhone's status bar has it.
                if let n = phone.network { Text(n).font(.system(size: size, weight: .semibold)) }
            }
            if let b = phone.battery {
                // The phone reports its nearest quarter, so the icon shows it as it is. Red when that's 0, as a
                // Bluetooth device's charge goes red when low.
                Image(systemName: InstantHotspot.batterySymbol(b))
                    .font(.system(size: size + 2))
                    .foregroundStyle(b < 25 ? Color.isletRedText : color)
            }
        }
        .font(.system(size: size)).foregroundStyle(color)
        .lineLimit(1).fixedSize()
        .help((phone.network.map { "\($0), " } ?? "") + "cellular signal \(phone.bars) of 4 bars"
              + (phone.battery.map { ", battery about \($0)%" } ?? ""))
    }
}

/// A connection being made: a spinner, and a button that stops it.
private struct ConnectingMark: View {
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Button("Cancel", action: cancel)
                .buttonStyle(.isletPress).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.isletText)
                .padding(.horizontal, 9).frame(height: 20).background(Capsule().fill(Color.white.opacity(0.12)))
        }
    }
}

struct WiFiContent: View {
    let wifi: WiFiController
    /// The network (or Known Networks) open on its own page (`IslandStore.controlItem`), nil for the list.
    var item: String? = nil
    var open: (String?) -> Void = { _ in }
    @State private var asking: WiFiNetwork?
    @State private var username = ""
    @State private var password = ""
    /// The eye button: the password in plain text, to check what was typed.
    @State private var showPassword = false
    @FocusState private var passwordFocused: Bool
    /// The page that is showing or sliding away (`item` goes nil at once on Back).
    @State private var shownItem: String?
    @Environment(\.isletPanelFitActive) private var fitActive

    private var showsList: Bool { item == nil || !wifi.powerOn }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // The list and an item's page are both kept in place while one slides over the other, and only the one
            // on show measures itself for the panel (two lists telling it different heights left it folded up).
            ZStack(alignment: .topLeading) {
                Group {
                    if !wifi.powerOn { message("Turn Wi-Fi on to see networks.") }
                    else if let net = asking { passwordPrompt(net) }
                    else if !wifi.locationAllowed { locationPrompt }
                    else { list }
                }
                .environment(\.isletPanelFitActive, fitActive && showsList)
                .opacity(showsList ? 1 : 0).offset(x: showsList ? 0 : -24).allowsHitTesting(showsList)
                if let page = shownItem, wifi.powerOn {
                    Group {
                        if page == wifiKnownNetworksItem { KnownNetworksPage(wifi: wifi, open: { open($0) }) }
                        else { WiFiNetworkPage(wifi: wifi, ssid: page, close: { open(nil) }).id(page) }
                    }
                    .environment(\.isletPanelFitActive, fitActive && !showsList)
                    .opacity(showsList ? 0 : 1).offset(x: showsList ? 24 : 0).allowsHitTesting(!showsList)
                }
            }
            .frame(maxHeight: .infinity)
            .clipped()
            .animation(IsletSpring.smooth.animation, value: item)
            .task(id: item) {
                if let item { shownItem = item; return }
                // Kept until it has slid away, then let go (its details stop refreshing). Cancelled if one opens meanwhile.
                try? await Task.sleep(for: .seconds(0.45))
                if !Task.isCancelled { shownItem = nil }
            }
            DetailFooter(link: "Wi-Fi Settings…", pane: SystemSettings.wifi,
                         beside: item == nil && wifi.powerOn && wifi.locationAllowed && asking == nil
                            ? ("Known Networks", { open(wifiKnownNetworksItem) }) : nil) {
                // Bottom left: refresh, and how old the list is (it also refreshes itself every 15 s while the page is open).
                if wifi.powerOn && wifi.locationAllowed {
                    Button { Task { await wifi.scan() } } label: {
                        Group {
                            if wifi.scanning { ProgressView().controlSize(.mini) }
                            else { Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold)) }
                        }
                        .foregroundStyle(Color.isletSecondary).frame(width: 20, height: 20).contentShape(Rectangle())
                    }
                    .buttonStyle(.isletPress).disabled(wifi.scanning).help("Refresh the list")
                }
                if let e = wifi.error { Text(e).font(.system(size: 11)).foregroundStyle(Color.isletRedText).lineLimit(1) }
                else if wifi.powerOn && wifi.locationAllowed {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(Self.updated(wifi.lastScan, scanning: wifi.scanning, now: ctx.date))
                            .font(.system(size: 11)).foregroundStyle(Color.isletTertiary).lineLimit(1)
                    }
                }
            }
        }
    }

    /// "Updated 12 s ago": how old the network list is.
    static func updated(_ last: Date?, scanning: Bool, now: Date) -> String {
        guard let last else { return scanning ? "Scanning…" : "" }
        let s = max(Int(now.timeIntervalSince(last)), 0)
        if s < 5 { return "Updated just now" }
        if s < 60 { return "Updated \(s) s ago" }
        if s < 3600 { return "Updated \(s / 60) min ago" }
        return "Updated over an hour ago"
    }

    /// The pill under Disconnect: Run speed test, Stop, Test speed again or Retry, at the end of the line that shows
    /// its progress and result (`speedNote`).
    @ViewBuilder private var speedTest: some View {
        let t = SpeedTest.shared
        switch t.state {
        case .idle: speedButton("Run speed test")
        case .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Button("Stop") { t.cancel() }
                    .buttonStyle(.isletPress).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.isletText)
                    .padding(.horizontal, 9).frame(height: 20).background(Capsule().fill(Color.white.opacity(0.12)))
            }
        case .done: speedButton("Test speed again")
        case .failed: speedButton("Retry")
        }
    }

    /// While it runs, with figures: "Testing download…" and the figures, whose numbers roll on their own.
    private var liveSpeedNote: AnyView? {
        guard SpeedTest.shared.running, let l = SpeedTest.shared.live, l.download > 0 else { return nil }
        return AnyView(HStack(spacing: 0) {
            Text(l.uploading ? "Testing upload…  " : "Testing download…  ")
            SpeedFiguresText(download: l.download, upload: l.upload, uploading: l.uploading, ping: l.ping)
        })
    }

    /// Progress, then download, upload and latency, or the error.
    private var speedNote: (text: String, color: Color)? {
        switch SpeedTest.shared.state {
        case .idle: nil
        case .running:
            // The figures as they come: the download climbing, then the upload.
            if let l = SpeedTest.shared.live, l.download > 0 {
                (l.uploading ? "Testing upload…  \(SpeedTest.liveText(l))" : "Testing download…  \(SpeedTest.liveText(l))", .isletSecondary)
            } else {
                ("Testing… measuring download, upload and latency", .isletSecondary)
            }
        case .done(let r): (SpeedTest.summary(r), .isletText)
        case .failed(let e): (e, .isletRedText)
        }
    }

    private func speedButton(_ title: String) -> some View {
        Button(title) { SpeedTest.shared.run() }
            .buttonStyle(.isletPress).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.isletText)
            .padding(.horizontal, 9).frame(height: 20).background(Capsule().fill(Color.white.opacity(0.12)))
    }


    /// "Off", "Not connected", the network, "Connected · name needs Location", or "Personal Hotspot · Marco's iPhone".
    static func status(_ wifi: WiFiController) -> String {
        guard wifi.powerOn else { return "Off" }
        guard let ssid = wifi.ssid else { return wifi.nameHidden ? "Connected · name needs Location" : "Not connected" }
        return wifi.hotspot ? "Personal Hotspot · \(ssid)" : ssid
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Color.isletSecondary).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var locationPrompt: some View {
        VStack(spacing: 6) {
            Text(wifi.nameHidden ? "You're connected. Network names need Location access." : "Network names need Location access.").font(.system(size: 12)).foregroundStyle(Color.isletSecondary)
            Button(wifi.locationStatus == .notDetermined ? "Allow Location…" : "Open Location Settings…") {
                if wifi.locationStatus == .notDetermined { wifi.requestLocation() } else { SystemSettings.open(SystemSettings.location) }
            }.controlSize(.small)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Phones offering Instant Hotspot that aren't already in the scan (the phone isn't broadcasting yet).
    private var phones: [InstantHotspot] {
        let scanned = Set(wifi.networks.map(\.ssid))
        return wifi.instantHotspots.filter { !scanned.contains($0.name) }
    }

    private var list: some View {
        // The connected network from the interface, not the scan: it shows at once, even before a scan has seen it.
        let current = wifi.current.map { [$0] } ?? []
        let others = wifi.networks.filter { $0.ssid != wifi.ssid }
        return PanelScrollView {
            VStack(spacing: 2) {
                if wifi.scanning && wifi.networks.isEmpty && phones.isEmpty { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 14) }
                ForEach(current) { n in row(n) }
                if !phones.isEmpty || !others.isEmpty { SectionLabel(text: !current.isEmpty ? "OTHER NETWORKS" : wifi.ssid == nil && !wifi.nameHidden ? "NOT CONNECTED" : "NETWORKS") }
                ForEach(phones) { h in
                    DetailRow(title: h.name, action: { Task { await wifi.join(h) } }) {
                        Image(systemName: "personalhotspot")
                    } trailing: {
                        if wifi.joining == h.name { joiningMark }
                        else { HotspotDetail(phone: h) }
                    }
                }
                ForEach(others) { n in row(n) }
            }
            .animation(.easeOut(duration: 0.2), value: SpeedTest.shared.state)
        }
    }

    /// One scanned network. The connected one (always first) gets a Disconnect button.
    @ViewBuilder private func row(_ n: WiFiNetwork) -> some View {
        let phone = wifi.instantHotspots.first { $0.name == n.ssid }
        let connected = n.ssid == wifi.ssid
        let connectedHotspot = connected && wifi.hotspot
        DetailRow(title: n.ssid, selected: connected, note: connected ? speedNote?.text : nil,
                  noteColor: speedNote?.color ?? .isletText, accessory: connected ? AnyView(speedTest) : nil,
                  noteView: connected ? liveSpeedNote : nil, info: n.known ? { open(n.ssid) } : nil, action: { tap(n) }) {
            if n.hotspot || phone != nil || connectedHotspot { Image(systemName: "personalhotspot") }
            else { Image(systemName: "wifi", variableValue: Double(n.bars) / 3) }
        } trailing: {
            HStack(spacing: 8) {
                if connectedHotspot, let phone { HotspotDetail(phone: phone) }
                if connectedHotspot { Text("Hotspot").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.isletGreen) }
                if wifi.joining == n.ssid { joiningMark }
                else if connected {
                    // The speed test's button is on the line below, under this one (`accessory`).
                    Button("Disconnect") { Task { await wifi.disconnect() } }
                        .buttonStyle(.isletPress).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.isletText)
                        .padding(.horizontal, 9).frame(height: 20).background(Capsule().fill(Color.white.opacity(0.12)))
                }
                else if let phone { HotspotDetail(phone: phone) }
                else if n.known { Text("Saved").font(.system(size: 10)).foregroundStyle(Color.isletTertiary) }
                if n.secured && phone == nil && !connected {
                    Image(systemName: n.enterprise ? "person.badge.key.fill" : "lock.fill").font(.system(size: 9)).foregroundStyle(Color.isletTertiary)
                }
            }
        }
    }

    /// A spinner, with a Cancel button while it's a join (disconnecting only takes a moment).
    @ViewBuilder private var joiningMark: some View {
        if wifi.canCancelJoin { ConnectingMark { wifi.cancelJoin() } }
        else { ProgressView().controlSize(.small) }
    }

    private func tap(_ n: WiFiNetwork) {
        guard n.ssid != wifi.ssid, wifi.joining == nil else { return }
        // A phone already broadcasting: let Instant Hotspot join it (no password needed).
        if let phone = wifi.instantHotspots.first(where: { $0.name == n.ssid }) { Task { await wifi.join(phone) }; return }
        if !n.secured || n.known {
            // A saved network joins with what macOS stored; ask only if that fails.
            Task {
                switch await wifi.join(n, password: nil) {
                case .connected: await wifi.scan()
                case .failed: if n.secured { ask(n) }
                case .cancelled: break
                }
            }
        } else {
            ask(n)
        }
    }

    private func ask(_ n: WiFiNetwork) { asking = n; username = ""; password = ""; showPassword = false; wifi.error = nil }

    private func passwordPrompt(_ n: WiFiNetwork) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(n.enterprise ? "Sign in to “\(n.ssid)”" : "Password for “\(n.ssid)”")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.isletText).lineLimit(1)
            if n.enterprise {
                TextField("Username", text: $username).textFieldStyle(.roundedBorder).controlSize(.small)
                    .textContentType(.username).autocorrectionDisabled()
            }
            HStack {
                Group {
                    if showPassword { TextField("Password", text: $password).autocorrectionDisabled() }
                    else { SecureField("Password", text: $password) }
                }
                .textFieldStyle(.roundedBorder).controlSize(.small).focused($passwordFocused)
                .textContentType(.password).onSubmit { join(n) }
                Button { showPassword.toggle(); passwordFocused = true } label: {
                    Image(systemName: showPassword ? "eye.slash" : "eye").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.isletSecondary).frame(width: 22, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.isletPress).help(showPassword ? "Hide the password" : "Show the password")
                Button("Join") { join(n) }.controlSize(.small).disabled(!ready(n) || wifi.joining != nil)
                if wifi.joining == n.ssid { ProgressView().controlSize(.small) }
                // While it's joining, Cancel stops that and leaves what was typed; otherwise it goes back to the list.
                Button("Cancel") {
                    if wifi.joining == n.ssid, wifi.canCancelJoin { wifi.cancelJoin() }
                    else { asking = nil; showPassword = false; wifi.error = nil }
                }.controlSize(.small)
            }
        }.padding(.horizontal, 8).frame(maxHeight: .infinity)
    }

    private func ready(_ n: WiFiNetwork) -> Bool { !password.isEmpty && (!n.enterprise || !username.isEmpty) }

    private func join(_ n: WiFiNetwork) {
        guard ready(n), wifi.joining == nil else { return }
        let user = n.enterprise ? username : nil, pw = password
        Task {
            if await wifi.join(n, username: user, password: pw) == .connected {
                asking = nil; username = ""; password = ""; showPassword = false; await wifi.scan()
            }
        }
    }
}

// MARK: - Bluetooth

/// The Bluetooth page (2.0, mock-up https://claude.ai/artifact/W6U5CzZjpq75HEbNjr12XX): My Devices (tap to connect or
/// disconnect, ⓘ under the pointer for the device's page), Nearby Devices to pair while the page is open, and a
/// device's own page with its batteries, Disconnect, Forget and what macOS knows about it.
struct BluetoothContent: View {
    let bt: BluetoothController
    let store: IslandStore
    @State private var forgetting: BTDevice?

    /// The page is open on its list: only then are nearby devices looked for.
    private var searchWanted: Bool { store.controlDetail == .bluetooth && store.controlItem == nil && bt.powerOn }
    private var nearby: BluetoothNearby { bt.nearby }

    var body: some View {
        let item = store.controlDetail == .bluetooth ? store.controlItem.flatMap { id in bt.devices.first { $0.id == id } } : nil
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if !bt.powerOn {
                    Text("Turn Bluetooth on to see your devices.").font(.system(size: 12)).foregroundStyle(Color.isletSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let d = forgetting {
                    PanelScrollView(indicators: false) { DetailConfirmCard(title: "Forget “\(d.name)”?",
                                      message: "It will be removed from this Mac. To use it again, you'll need to pair it again.",
                                      confirm: "Forget", busy: bt.busy.contains(d.id),
                                      cancel: { forgetting = nil }) {
                        Task {
                            if await bt.forget(d) { store.openControlItem(nil) }
                            forgetting = nil
                        }
                    }.padding(.vertical, 6) }
                } else if let p = nearby.pairing {
                    PanelScrollView(indicators: false) { pairingCard(p).padding(.vertical, 6) }
                } else if let d = item {
                    page(d)
                } else {
                    list
                }
            }
            .frame(maxHeight: .infinity)
            .animation(.easeOut(duration: 0.18), value: forgetting?.id)
            .animation(.easeOut(duration: 0.18), value: item?.id)
            DetailFooter(link: item.map(Self.settingsLink)?.title ?? "Bluetooth Settings…",
                         pane: item.map(Self.settingsLink)?.pane ?? SystemSettings.bluetooth) {
                if let e = bt.error ?? nearby.error { Text(e).font(.system(size: 11)).foregroundStyle(Color.isletRedText).lineLimit(1) }
                else if item == nil && bt.powerOn && nearby.pairing == nil {
                    Text(nearby.searching ? "Looking for devices…" : "").font(.system(size: 11)).foregroundStyle(Color.isletTertiary).lineLimit(1)
                }
            }
        }
        .task(id: searchWanted) {
            if searchWanted { nearby.start() } else { nearby.stop() }
        }
        .onChange(of: store.controlItem) { forgetting = nil }
    }

    // MARK: List

    private var list: some View {
        PanelScrollView {
            VStack(spacing: 2) {
                if !bt.devices.isEmpty { SectionLabel(text: "MY DEVICES") }
                ForEach(bt.devices) { d in
                    DetailRow(title: d.name, selected: d.connected, info: { store.openControlItem(d.id) },
                              action: { Task { await bt.toggle(d) } }) {
                        Image(systemName: d.icon)
                    } trailing: {
                        if bt.connecting[d.id] != nil { ConnectingMark { bt.cancelConnect(d) } }
                        else if bt.busy.contains(d.id) { ProgressView().controlSize(.small) }
                        else if d.connected {
                            HStack(spacing: 8) {
                                Text("Connected")
                                if let b = d.battery { BTBatteryLabel(battery: b) }
                            }
                            .font(.system(size: 10)).foregroundStyle(Color.isletSecondary)
                        }
                    }
                }
                if !nearby.devices.isEmpty || nearby.searching {
                    HStack {
                        SectionLabel(text: "NEARBY DEVICES")
                        if nearby.searching { ProgressView().controlSize(.mini).padding(.trailing, 8).padding(.top, 5) }
                    }
                }
                ForEach(nearby.devices) { n in
                    DetailRow(title: n.name, action: { nearby.pair(n) }) {
                        Image(systemName: n.icon)
                    } trailing: {
                        DetailPill(title: "Connect") { nearby.pair(n) }
                    }
                }
            }
        }
    }

    // MARK: A device's page

    private func page(_ d: BTDevice) -> some View {
        let info = bt.info(d.id)
        let status = [d.connected ? "Connected" : "Not connected", info?.kind].compactMap { $0 }.joined(separator: " · ")
        // In a panel list so the page measures itself and the notch fits it (IslandStore.reportPanelFit), with no
        // empty space under the facts.
        return PanelScrollView(indicators: false) { VStack(alignment: .leading, spacing: 2) {
            DetailHero(title: d.name, subtitle: status) {
                Image(systemName: d.icon)
            } extra: {
                if let b = d.battery { BTBatteryMeters(battery: b) }
            }
            HStack(spacing: 6) {
                if bt.connecting[d.id] != nil { ConnectingMark { bt.cancelConnect(d) } }
                else if bt.busy.contains(d.id) { ProgressView().controlSize(.small) }
                else { DetailPill(title: d.connected ? "Disconnect" : "Connect") { Task { await bt.toggle(d) } } }
                if BluetoothController.canForget {
                    DetailPill(title: "Forget This Device…", role: .destructiveTinted) { forgetting = d }
                        .disabled(bt.busy.contains(d.id))
                }
            }
            .padding(.horizontal, 8)
            DetailFacts(facts: [
                .init(label: "Firmware", value: info?.firmware ?? ""),
                .init(label: "Serial number", value: info?.serial ?? ""),
                .init(label: "Address", value: d.id.uppercased().replacingOccurrences(of: "-", with: ":")),
            ])
        }.padding(.bottom, 4) }
    }

    /// The Settings button on a device's page: its own pane for a mouse, keyboard or trackpad.
    static func settingsLink(_ d: BTDevice) -> (title: String, pane: String) {
        let n = d.name.lowercased()
        if n.contains("trackpad") { return ("Trackpad Settings…", "com.apple.Trackpad-Settings.extension") }
        if d.icon == "magicmouse" { return ("Mouse Settings…", "com.apple.Mouse-Settings.extension") }
        if d.icon == "keyboard" { return ("Keyboard Settings…", "com.apple.Keyboard-Settings.extension") }
        return ("Bluetooth Settings…", SystemSettings.bluetooth)
    }

    // MARK: Pairing

    private func pairingCard(_ p: BluetoothNearby.Pairing) -> some View {
        let shape = RoundedRectangle(cornerRadius: IsletRadius.md, style: .continuous)
        return VStack(spacing: 8) {
            Text("Pairing “\(p.name)”").font(.system(size: 13, weight: .semibold)).foregroundStyle(IsletColor.label).lineLimit(1)
            if let code = p.code {
                Text(p.compare ? "Check that this code matches the one on the device." : "Type this code on the device, then press Return.")
                    .font(.system(size: 11.5)).foregroundStyle(IsletColor.secondary)
                Text(Self.spaced(code)).font(IsletFont.numbers(.system(size: 26, weight: .semibold))).tracking(3)
                    .foregroundStyle(IsletColor.label)
            } else {
                ProgressView().controlSize(.small)
            }
            HStack(spacing: 6) {
                if p.compare && p.code != nil {
                    DetailPill(title: "Cancel") { nearby.confirm(false) }
                    DetailPill(title: "Pair", role: .prominent) { nearby.confirm(true) }
                } else {
                    DetailPill(title: "Cancel") { nearby.cancelPairing() }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(14)
        .background(IsletCard(shape: shape))
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
    }

    /// "482913" as "482 913".
    static func spaced(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }
}

/// A device's charges on its page: each earbud and the case, or the one battery, as a figure over a small bar, red
/// at 20% and under.
struct BTBatteryMeters: View {
    let battery: BTBattery

    var body: some View {
        HStack(spacing: 14) {
            if battery.hasEarbuds {
                if let l = battery.left { meter("Left", l) }
                if let r = battery.right { meter("Right", r) }
                if let c = battery.caseLevel { meter("Case", c) }
            } else if let m = battery.main {
                meter("Battery", m)
            }
        }
    }

    private func meter(_ label: String, _ percent: Int) -> some View {
        let low = percent <= 20
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(percent)%").font(IsletFont.numbers(.system(size: 11, weight: .semibold))).foregroundStyle(low ? IsletColor.redText : IsletColor.label)
            Capsule().fill(Color.white.opacity(0.14)).frame(width: 44, height: 4)
                .overlay(alignment: .leading) {
                    Capsule().fill(low ? IsletColor.red : IsletColor.green).frame(width: 44 * CGFloat(min(max(percent, 0), 100)) / 100, height: 4)
                }
            Text(label).font(.system(size: 9.5)).foregroundStyle(IsletColor.tertiary)
        }
    }
}

/// A Bluetooth device's charge, as Bluetooth Settings shows it: the earbuds and their case each with an icon, or one
/// battery. Red at 20% and under.
struct BTBatteryLabel: View {
    let battery: BTBattery

    var body: some View {
        HStack(spacing: 6) {
            if battery.hasEarbuds {
                if let m = battery.main { level("earbuds", m) }
                if let c = battery.caseLevel { level("earbuds.case.fill", c) }
            } else if let m = battery.main {
                level(Self.batterySymbol(m), m)
            }
        }
        .monospacedDigit()
    }

    private func level(_ symbol: String, _ percent: Int) -> some View {
        HStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 9))
            Text("\(percent)%")
        }
        .foregroundStyle(percent <= 20 ? Color.isletRedText : Color.isletSecondary)
    }

    static func batterySymbol(_ p: Int) -> String {
        p >= 88 ? "battery.100" : p >= 63 ? "battery.75" : p >= 38 ? "battery.50" : p >= 13 ? "battery.25" : "battery.0"
    }
}

// MARK: - Mirroring and Sidecar

struct MirroringContent: View {
    let sidecar: SidecarController?

    var body: some View {
        // In a panel list so the page measures itself and the notch fits it (IslandStore.reportPanelFit).
        PanelScrollView(indicators: false) { page }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionLabel(text: "MIRROR OR EXTEND TO")
            if let s = sidecar, !s.devices.isEmpty {
                ForEach(s.devices) { d in
                    DetailRow(title: d.name, selected: d.connected, action: { Task { await s.toggle(d) } }) {
                        Image(systemName: "ipad")
                    } trailing: {
                        if s.busy == d.id { ProgressView().controlSize(.small) }
                        else { Text(d.connected ? "Connected" : "Sidecar").font(.system(size: 10)).foregroundStyle(Color.isletTertiary) }
                    }
                }
            } else {
                Text("No iPad nearby. Make sure it's signed in to the same Apple Account with Bluetooth and Wi-Fi on.")
                    .font(.system(size: 11)).foregroundStyle(Color.isletSecondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
            }
            if let e = sidecar?.error { Text(e).font(.system(size: 11)).foregroundStyle(Color.isletRedText).lineLimit(1).padding(.horizontal, 8) }
            Spacer(minLength: 0)
            DetailFooter(link: "Display Settings…", pane: SystemSettings.displays) {
                Text("TVs and AirPlay displays: use Display Settings.").font(.system(size: 10)).foregroundStyle(Color.isletTertiary)
            }
        }
    }
}
