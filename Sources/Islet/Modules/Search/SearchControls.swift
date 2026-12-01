import AppKit
import SwiftUI

/// What a typed control looks like as a row, and doing it on Return (DESIGN.md "Search", "Typed controls"). It reads
/// and changes the same controllers as the Controls page, and the island shows the result once search has closed.
@MainActor
final class SearchControls {
    weak var store: IslandStore?
    /// Your Shortcuts, for a Focus (macOS can't set one any other way).
    var shortcuts: () -> [SearchItem] = { [] }
    /// Opens a Stats page; false when it can't (Stats turned off). Set by the app delegate (`openStats(_:)`); without
    /// it, or when it says no, storage opens System Settings and the rest Activity Monitor.
    var openStats: ((SearchCommand.StatsJump) -> Bool)?

    // MARK: The row

    /// The row for `command`, with its live state ("Controls · now on, Home"). Nil when the control isn't on this Mac.
    func item(for command: SearchCommand) -> SearchItem? {
        guard let store else { return nil }
        var it = SearchItem(id: "command:" + key(command), kind: .command, name: "", detail: "")
        it.command = command
        switch command {
        case .wifi(let want):
            guard let wifi = store.wifi else { return nil }
            let on = want ?? !wifi.powerOn
            it.name = "Turn Wi-Fi \(on ? "On" : "Off")"
            it.detail = "Controls · now " + (wifi.powerOn ? (wifi.ssid.map { "on, \($0)" } ?? "on") : "off")
            look(&it, now: .init(symbol: wifi.powerOn ? "wifi" : "wifi.slash", tint: wifi.powerOn ? 0x0A84FF : nil, toggle: wifi.powerOn),
                 then: .init(symbol: on ? "wifi" : "wifi.slash", tint: on ? 0x0A84FF : nil, toggle: on))
        case .bluetooth(let want):
            guard let bt = store.bluetooth else { return nil }
            let on = want ?? !bt.powerOn
            it.name = "Turn Bluetooth \(on ? "On" : "Off")"
            it.detail = "Controls · now \(bt.powerOn ? "on" : "off")"
            look(&it, now: .init(symbol: "dot.radiowaves.left.and.right", tint: bt.powerOn ? 0x0A84FF : nil, toggle: bt.powerOn),
                 then: .init(symbol: "dot.radiowaves.left.and.right", tint: on ? 0x0A84FF : nil, toggle: on))
        case .darkMode(let want):
            guard let display = store.display else { return nil }
            let on = want ?? !display.darkMode
            it.name = on ? "Turn On Dark Mode" : "Turn On Light Mode"
            it.detail = "Controls · now \(display.darkMode ? "Dark" : "Light")"
            look(&it, now: .init(symbol: "circle.lefthalf.filled", tint: display.darkMode ? 0x0A84FF : nil, toggle: display.darkMode),
                 then: .init(symbol: "circle.lefthalf.filled", tint: on ? 0x0A84FF : nil, toggle: on))
        case .focus(let name):
            let shown = name ?? "Do Not Disturb"
            it.name = "Turn On \(name.map { "\($0) Focus" } ?? "Do Not Disturb")"
            if focusShortcut(name, on: true) != nil {
                it.detail = "Controls · until you turn it off"
            } else {
                it.detail = "Needs a Shortcut named “\(shown) On” · Return opens Focus settings"
            }
            // Without its Shortcut, Return opens Focus settings: nothing switches, so the switch doesn't flip.
            let focusOn = store.focus?.active != nil
            let now = CommandLook(symbol: "moon.fill", tint: focusOn ? 0x5E5CE6 : nil, toggle: focusOn)
            look(&it, now: now, then: focusShortcut(name, on: true) != nil ? .init(symbol: "moon.fill", tint: 0x5E5CE6, toggle: true) : now)
        case .focusOff:
            let active = store.focus?.active
            it.name = "Turn Off \(active.map { $0.name == "Do Not Disturb" ? $0.name : "\($0.name) Focus" } ?? "Focus")"
            it.detail = focusShortcut(nil, on: false) != nil ? "Controls · Focus" : "Needs a Shortcut named “Focus Off” · Return opens Focus settings"
            let now = CommandLook(symbol: "moon.fill", tint: active != nil ? 0x5E5CE6 : nil, toggle: active != nil)
            look(&it, now: now, then: focusShortcut(nil, on: false) != nil ? .init(symbol: "moon.fill", tint: nil, toggle: false) : now)
        case .volume(let v):
            guard let levels = store.levels else { return nil }
            let now = Int((levels.volume * 100).rounded())
            it.name = v.map { "Set Volume to \($0)%" } ?? "Volume \(levels.muted ? "muted" : "\(now)%")"
            it.detail = "Controls · " + (levels.outputName.isEmpty ? "Sound" : levels.outputName)
            let current = levels.muted ? 0 : Double(now) / 100
            look(&it, now: .init(symbol: levels.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", level: current),
                 then: .init(symbol: "speaker.wave.2.fill", level: v.map { Double($0) / 100 } ?? current))
        case .mute(let m):
            guard let levels = store.levels else { return nil }
            it.name = m ? "Mute" : "Unmute"
            it.detail = "Controls · " + (levels.outputName.isEmpty ? "Sound" : levels.outputName)
            // The switch is the sound: on while it isn't muted.
            look(&it, now: .init(symbol: levels.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", toggle: !levels.muted),
                 then: .init(symbol: m ? "speaker.slash.fill" : "speaker.wave.2.fill", toggle: !m))
        case .brightness(let v):
            guard let levels = store.levels, levels.brightnessAvailable else { return nil }
            let now = Int((levels.brightness * 100).rounded())
            it.name = v.map { "Set Brightness to \($0)%" } ?? "Brightness \(now)%"
            it.detail = "Controls · Built-in display"
            look(&it, now: .init(symbol: "sun.max.fill", level: Double(now) / 100),
                 then: .init(symbol: "sun.max.fill", level: Double(v ?? now) / 100))
        case .airpods:
            guard let d = headphones() else { return nil }
            it.name = d.connected ? "Disconnect \(d.name)" : "Connect \(d.name)"
            if let b = d.battery, let l = b.left, let r = b.right { it.detail = "Controls · L \(l)% · R \(r)%" }
            else if let m = d.battery?.main { it.detail = "Controls · \(m)%" }
            else { it.detail = d.connected ? "Controls · connected" : "Controls · Bluetooth" }
            look(&it, now: .init(symbol: d.icon, tint: d.connected ? 0x0A84FF : nil, toggle: d.connected),
                 then: .init(symbol: d.icon, tint: d.connected ? nil : 0x0A84FF, toggle: !d.connected))
        case .lowPower(let want):
            let on = want ?? !ProcessInfo.processInfo.isLowPowerModeEnabled
            it.name = on ? "Turn On Low Power" : "Turn Off Low Power"
            it.detail = "Battery · now \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off")"
            let lowNow = ProcessInfo.processInfo.isLowPowerModeEnabled
            look(&it, now: .init(symbol: "battery.25percent", tint: lowNow ? 0xFFD60A : nil, toggle: lowNow),
                 then: .init(symbol: "battery.25percent", tint: on ? 0xFFD60A : nil, toggle: on))
        case .stats(let page):
            it.kind = .stats
            switch page {
            case .storage:
                it.name = "Storage"
                it.detail = Self.storageLine() ?? "Stats"
                it.symbol = "internaldrive.fill"
            case .cleanUp:
                it.name = "Clean Up Storage"
                it.detail = "Stats · what's taking space"
                it.symbol = "sparkles"
            case .cpu: it.name = "CPU"; it.detail = "Stats"; it.symbol = "cpu"
            case .memory: it.name = "Memory"; it.detail = "Stats"; it.symbol = "memorychip"
            case .gpu: it.name = "GPU"; it.detail = "Stats"; it.symbol = "square.stack.3d.up.fill"
            case .overview: it.name = "Mac Stats"; it.detail = "Stats"; it.symbol = "gauge.with.dots.needle.50percent"
            }
            it.tint = 0xBF5AF2
        }
        return it
    }

    /// The row shows the control as it is now; Return flips it to `then` before search closes.
    private func look(_ it: inout SearchItem, now: CommandLook, then: CommandLook) {
        it.symbol = now.symbol; it.tint = now.tint; it.toggle = now.toggle; it.level = now.level
        it.target = then
    }

    private func key(_ c: SearchCommand) -> String {
        switch c {
        case .wifi: "wifi"
        case .bluetooth: "bluetooth"
        case .darkMode: "dark"
        case .focus, .focusOff: "focus"
        case .volume, .mute: "volume"
        case .brightness: "brightness"
        case .airpods: "airpods"
        case .lowPower: "lowpower"
        case .stats(let p): "stats.\(p)"
        }
    }

    // MARK: Doing it

    /// Called after search has closed, so the island is free to show the result.
    func run(_ command: SearchCommand) {
        guard let store else { return }
        switch command {
        case .wifi(let want):
            guard let wifi = store.wifi else { return }
            let on = want ?? !wifi.powerOn
            wifi.setPower(on)
            done(on ? "wifi" : "wifi.slash", on ? 0x0A84FF : nil, "Wi-Fi \(on ? "On" : "Off")")
        case .bluetooth(let want):
            guard let bt = store.bluetooth else { return }
            let on = want ?? !bt.powerOn
            bt.setPower(on)
            done("dot.radiowaves.left.and.right", on ? 0x0A84FF : nil, "Bluetooth \(on ? "On" : "Off")")
        case .darkMode(let want):
            guard let display = store.display else { return }
            let on = want ?? !display.darkMode
            display.setDarkMode(on)
            done("circle.lefthalf.filled", 0x0A84FF, on ? "Dark Mode" : "Light Mode")
        case .focus(let name):
            // The Focus event shows on its own once macOS has turned it on (FocusMonitor).
            if let s = focusShortcut(name, on: true) { runShortcut(s) } else { openFocusSettings() }
        case .focusOff:
            if let s = focusShortcut(nil, on: false) { runShortcut(s) } else { openFocusSettings() }
        case .volume(let v):
            guard let levels = store.levels else { return }
            if let v {
                if levels.muted { levels.toggleMute() }
                levels.setVolume(Double(v) / 100)
            }
            store.showLevel(LevelState(kind: .volume, value: v.map { Double($0) / 100 } ?? levels.volume, muted: v == nil && levels.muted))
        case .mute(let m):
            guard let levels = store.levels else { return }
            if levels.muted != m { levels.toggleMute() }
            store.showLevel(LevelState(kind: .volume, value: levels.volume, muted: m))
        case .brightness(let v):
            guard let levels = store.levels else { return }
            if let v { levels.setBrightness(Double(v) / 100) }
            store.showLevel(LevelState(kind: .brightness, value: v.map { Double($0) / 100 } ?? levels.brightness))
        case .airpods:
            guard let bt = store.bluetooth, let d = headphones() else { return }
            let connect = !d.connected
            store.showProgress(ConnectionProgress(name: d.name, hotspot: false,
                                                  state: .working(connect ? "Connecting…" : "Disconnecting…"),
                                                  icon: d.icon, tint: IsletColor.blue))
            Task { [weak self] in
                await bt.toggle(d)
                let ok = bt.devices.first { $0.id == d.id }?.connected == connect
                self?.store?.showProgress(ConnectionProgress(name: d.name, hotspot: false,
                                                             state: ok ? .done : .failed(bt.error ?? "Couldn't reach \(d.name)"),
                                                             icon: d.icon, tint: IsletColor.blue,
                                                             doneText: connect ? "Connected to \(d.name)" : "Disconnected"))
            }
        case .lowPower(let want):
            let on = want ?? !ProcessInfo.processInfo.isLowPowerModeEnabled
            store.setLowPower(on)
        case .stats(let page):
            if openStats?(page) == true { return }
            switch page {
            case .storage, .cleanUp: NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
            default: NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            }
        }
    }

    private func done(_ symbol: String, _ tint: UInt32?, _ text: String) {
        store?.showProgress(ConnectionProgress(name: text, hotspot: false, state: .done, icon: symbol,
                                               tint: tint.map { Color(hex: $0) } ?? .isletSecondary, doneText: text, hold: 1.8))
    }

    // MARK: Headphones

    /// The AirPods (or other headphones) to connect: one that's connected first, else the first paired AirPods.
    private func headphones() -> BTDevice? {
        guard let devices = store?.bluetooth?.devices else { return nil }
        let phones = devices.filter { $0.icon.hasPrefix("airpods") || $0.icon == "headphones" }
        return phones.first { $0.connected } ?? phones.first { $0.icon.hasPrefix("airpods") } ?? phones.first
    }

    // MARK: Focus

    /// macOS has no public way to turn a Focus on, so it runs your Shortcut for it: "Work On", "Work Focus",
    /// "Turn On Work Focus", "Focus Work"; "Do Not Disturb On" or "DND On" with no name; "Focus Off" to turn it off.
    private func focusShortcut(_ name: String?, on: Bool) -> SearchItem? {
        let all = shortcuts()
        func find(_ names: [String]) -> SearchItem? {
            let wanted = Set(names.map { $0.lowercased() })
            return all.first { wanted.contains($0.name.lowercased()) }
        }
        guard on else { return find(["Focus Off", "Turn Off Focus", "Do Not Disturb Off", "DND Off"]) }
        guard let name else { return find(["Do Not Disturb On", "DND On", "Turn On Do Not Disturb", "Do Not Disturb"]) }
        return find(["\(name) On", "\(name) Focus", "\(name) Focus On", "Turn On \(name) Focus", "Turn On \(name)", "Focus \(name)"])
    }

    private func runShortcut(_ s: SearchItem) {
        let id = s.detail
        Task.detached { _ = SearchIndex.run("/usr/bin/shortcuts", ["run", id]) }
    }

    private func openFocusSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension")!)
    }

    // MARK: Storage

    /// "194 GB free of 494 GB · Stats", read from the startup disk.
    static func storageLine() -> String? {
        let url = URL(fileURLWithPath: "/")
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
              let free = v.volumeAvailableCapacityForImportantUsage, let total = v.volumeTotalCapacity else { return nil }
        let f = ByteCountFormatter()
        f.countStyle = .decimal
        f.allowedUnits = [.useGB, .useTB]
        return "\(f.string(fromByteCount: free)) free of \(f.string(fromByteCount: Int64(total))) · Stats"
    }
}
