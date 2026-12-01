import SwiftUI

/// What Islet does that you can turn off (DESIGN.md "Features"). The island itself (now playing, charging, the controls)
/// is always on. A feature that's off is never asked permissions for, and nothing it needs shows as a problem.
enum Feature: String, CaseIterable, Identifiable {
    case levels, notifications, messages, focus, search, shazam, earbuds, menuBarBattery, macStats, faceUnlock

    var id: String { rawValue }

    var title: String {
        switch self {
        case .levels: "Volume and brightness"
        case .notifications: "Notifications"
        case .messages: "Messages"
        case .focus: "Focus"
        case .search: "Search"
        case .shazam: "Shazam"
        case .earbuds: "AirPods case"
        case .menuBarBattery: "Battery in the menu bar"
        case .macStats: "Mac Stats"
        case .faceUnlock: "Face Unlock"
        }
    }

    var detail: String {
        switch self {
        case .levels: "The keys show their level in the notch instead of the middle of the screen."
        case .notifications: "Banners come out of the notch instead of the top-right corner."
        case .messages: "Click a message to read the conversation in the notch. Replying opens Messages."
        case .focus: "Shows which Focus is on, beside the controls."
        case .search: "Apps, files, people, Shortcuts and settings from the notch, and questions handed to Siri."
        case .shazam: "Names the song playing nearby: the button in the controls, or swipe sideways over the idle notch."
        case .earbuds: "Opening your AirPods case beside the Mac shows the earbuds and the case with their charge. Only for the AirPods you add here."
        case .menuBarBattery: "Dynamic Peninsula's menu bar icon becomes a battery, so it can replace the macOS one. Click it for battery stats."
        case .macStats: "CPU, GPU, memory, temperature, power and fans in the menu bar. Click for the details."
        case .faceUnlock: "Unlocks the lock screen when it sees you. Weaker than Touch ID."
        }
    }

    /// Its coloured square on the Dynamic Peninsula page (2.0), in the colours of the page it belongs to.
    var symbol: String {
        switch self {
        case .levels: "speaker.wave.2.fill"
        case .notifications: "bell.badge.fill"
        case .messages: "message.fill"
        case .focus: "moon.fill"
        case .search: "magnifyingglass"
        case .shazam: "shazam.logo.fill"
        case .earbuds: "airpods"
        case .menuBarBattery: "battery.75percent"
        case .macStats: "cpu.fill"
        case .faceUnlock: "faceid"
        }
    }

    var color: Color {
        switch self {
        case .levels: .orange
        case .notifications: .red
        case .messages: .green
        case .focus: .indigo
        case .search: .blue
        case .shazam: .cyan
        case .earbuds: .gray
        case .menuBarBattery: .green
        case .macStats: .purple
        case .faceUnlock: .teal
        }
    }

    /// The permissions it can't work without.
    var needs: [String] {
        switch self {
        case .levels, .notifications: ["Accessibility"]
        case .messages: ["Full Disk Access", "Contacts"]
        case .focus: ["Full Disk Access"]
        case .search, .menuBarBattery, .macStats: []
        case .shazam: [] // the microphone is asked the first time it listens
        case .earbuds: []
        case .faceUnlock: ["Camera", "Accessibility"]
        }
    }

    /// Messages lives inside Notifications: it's off while they are.
    var parent: Feature? { self == .messages ? .notifications : nil }

    static let levelsKey = "levelsInNotch"
    static let focusKey = "focusInNotch"
    static let shazamKey = "shazamInNotch"
    static let earbudsKey = "earbudsInNotch"
    /// The search shortcut before search was turned off, to come back to.
    static let lastSearchShortcutKey = "searchShortcutLast"

    /// Face Unlock's switch belongs to its coordinator; the rest are plain settings.
    @MainActor var isOn: Bool {
        let d = UserDefaults.standard
        switch self {
        case .levels: return d.object(forKey: Self.levelsKey) as? Bool ?? true
        case .notifications: return d.object(forKey: NotificationWatcher.enabledKey) as? Bool ?? true
        case .messages: return Feature.notifications.isOn && (d.object(forKey: MessagesStore.enabledKey) as? Bool ?? true)
        case .focus: return d.object(forKey: Self.focusKey) as? Bool ?? true
        case .search: return SearchShortcutChoice.current != .off
        case .shazam: return d.object(forKey: Self.shazamKey) as? Bool ?? true
        case .earbuds: return d.object(forKey: Self.earbudsKey) as? Bool ?? true
        case .menuBarBattery: return MenuBarIconStyle.current == .battery
        case .macStats: return MacStatsSettings.isEnabled
        case .faceUnlock: return d.bool(forKey: "faceUnlockEnabled")
        }
    }

    /// Turns it on or off (not Face Unlock, which has its own set-up).
    @MainActor
    func set(_ on: Bool) {
        let d = UserDefaults.standard
        switch self {
        case .levels: d.set(on, forKey: Self.levelsKey)
        case .notifications: d.set(on, forKey: NotificationWatcher.enabledKey)
        case .messages: d.set(on, forKey: MessagesStore.enabledKey)
        case .focus: d.set(on, forKey: Self.focusKey)
        case .shazam: d.set(on, forKey: Self.shazamKey)
        case .earbuds: d.set(on, forKey: Self.earbudsKey)
        case .search:
            let now = SearchShortcutChoice.current
            if on, now == .off {
                let last = d.string(forKey: Self.lastSearchShortcutKey).flatMap(SearchShortcutChoice.init(rawValue:))
                d.set((last ?? .optionSpace).rawValue, forKey: SearchShortcutChoice.key)
            } else if !on, now != .off {
                d.set(now.rawValue, forKey: Self.lastSearchShortcutKey)
                d.set(SearchShortcutChoice.off.rawValue, forKey: SearchShortcutChoice.key)
            }
            SearchShortcut.shared.apply()
        case .menuBarBattery: d.set((on ? MenuBarIconStyle.battery : .pill).rawValue, forKey: MenuBarIconStyle.key)
        case .macStats: d.set(on, forKey: MacStatsSettings.enabled)
        case .faceUnlock: break
        }
    }
}
