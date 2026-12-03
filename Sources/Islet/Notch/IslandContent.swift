import SwiftUI

/// A short event or persistent state shown in the wings or chin.
enum IslandContent {
    case unlock(start: Date)
    /// On the lock screen: a white closed padlock on the right of the wings.
    case locked
    case level(LevelState)
    case charge(ChargeEvent)
    case event(IslandEvent)
    /// Joining a network or hotspot picked in the panel: live progress, then the result.
    case progress(ConnectionProgress)
    /// A banner taken from Notification Center (DESIGN.md "Notifications"): the card under the notch.
    case notification(NotificationItem)
    /// Shazam listening, then the song it found (DESIGN.md "Shazam").
    case shazam(ShazamState)
    /// An AirPods case opened next to the Mac: the card with the earbuds and the case (DESIGN.md "AirPods case").
    case earbuds(EarbudsReading)
    /// A Bluetooth accessory's battery running low (2.0): a card like the AirPods case's.
    case accessory(AccessoryAlert)
    case media

    /// Identity for cross-fades: content of the same kind updates in place.
    var kind: String {
        switch self {
        case .unlock: "unlock"
        case .locked: "locked"
        case .level: "level"
        case .charge(let c): "charge-\(c.kind)"
        case .event(let e): "event-\(e.kind)"
        case .progress: "progress"
        case .notification: "notification" // a new one fades across inside the card, not by remounting
        case .shazam: "shazam" // listening turns into the result in place, so its pieces can move
        case .earbuds: "earbuds"
        case .accessory: "accessory"
        case .media: "media"
        }
    }
}

enum ExpandedPage { case media, displaySound, notifications, messages, inbox, search }

/// One banner, read through Accessibility (RESEARCH.md Q27).
struct NotificationItem: Equatable, Identifiable {
    let id: UUID
    var app: String
    var title: String
    var subtitle: String?
    var body: String
    var icon: NSImage?
    /// The app, to open it when the banner itself is already gone.
    var appURL: URL?
    /// The banner's own buttons besides Show and Close (Duo's Deny and Approve), in its order.
    var actions: [String] = []
    /// The banner's header says "TIME SENSITIVE".
    var timeSensitive = false
    /// Mirrored from the iPhone (the banner ends "from iPhone").
    var fromIPhone = false
    /// A sign-in code in the text (OneTimeCode), offered as Copy Code.
    var code: String? = nil

    /// The card's one line: "Subtitle · Body".
    var line: String { [subtitle, body].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
    var heading: String { title.isEmpty ? app : title }
    /// From Messages: it can open as a conversation in the notch.
    var isMessages: Bool { app == "Messages" || appURL?.lastPathComponent == "Messages.app" }
}

struct LevelState: Equatable {
    enum Kind { case volume, brightness, keyboard }
    var kind: Kind
    /// 0...1
    var value: Double
    var muted = false
    /// Extended brightness (XDR): how far past 100 it is, 0...0.6. It's drawn over the bar from the left in its own
    /// colour, and the number counts on past 100.
    var extra = 0.0
    /// The number shown: 0...1, or past 1 with extended brightness.
    var shown: Double { value + extra }
    /// Extended brightness's cues at 100 (brightness only): the nudge, the hold filling the bar, the unlock.
    var cue: XDRCue?
    /// How long it stays after the last press: longer while the nudge's hint is up, so it can be read.
    var seconds: Double { cue?.kind == .nudge ? 2.8 : 1.5 }
    /// 0...16 filled steps of the bar.
    var steps: Int { Int((value * 16).rounded()) }

    /// The symbol beside the bar.
    var symbol: String {
        switch kind {
        case .brightness: "sun.max.fill"
        case .keyboard: value == 0 ? "light.min" : "light.max"
        case .volume: muted || value == 0 ? "speaker.slash.fill" : (value < 0.34 ? "speaker.wave.1.fill" : (value < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"))
        }
    }
}

/// What the brightness level shows at 100 on an XDR Mac (DESIGN.md "Extended brightness").
struct XDRCue: Equatable {
    enum Kind { case nudge, charging, unlocked }
    var kind: Kind
    /// When it began: the animations run from here.
    var since: Date

    /// The hold: how long before the bar starts filling (a tap shouldn't flash it), and until it unlocks.
    static let chargeDelay = 0.15
    static let holdSeconds = 1.0
    /// The nudge: how long the bar shows 100 before the hint takes its place.
    static let hintDelay = 0.7
}

/// A connected accessory (AirPods, a mouse, a keyboard) at 20% or 10% (2.0).
struct AccessoryAlert: Equatable, Sendable {
    /// The device's address.
    var id: String
    var name: String
    /// Its SF Symbol, as the Bluetooth list draws it.
    var symbol: String
    var percent: Int
    var seconds: Double { 5 }
}

struct ChargeEvent: Equatable {
    /// `held`: a charging rule started holding the charge (2.0, "Charging rules").
    enum Kind { case connected, full, low, held }
    var kind: Kind
    var percent: Int
    var minutesToFull: Int?
    /// `held`: the rule's name ("Home"), its limit, and Overnight's full-by time.
    var rule: String?
    var limit: Int?
    var fullBy: Date?
    /// The 20% alert on battery with Low Power Mode off: it carries a Turn On Low Power button (2.0), like the
    /// iPhone's, and stays a little longer so it can be reached.
    var offersLowPower = false

    var seconds: Double {
        switch kind {
        case .connected, .full: 3
        case .held: 4
        case .low: offersLowPower ? 6 : 4
        }
    }
}

/// The charger's line (2.0, wording approved 2026-11-30), for the charging details shown on hover: figures that hold still.
/// Left: the charger ("60 W charger"), "Optimized Charging" while it holds, or a yellow "Slow charger · 30 W". Right:
/// "Reaches 85% in 47 min" to a limit, "Fully charges in 1 hr 10 min" to 100%, or Optimized Charging's "Full by 7:15".
struct ChargerSummary: Equatable {
    /// The charger's rating, in watts.
    var watts: Int
    /// The charge limit set in System Settings, when there is one and macOS is keeping to it (nil while it charges
    /// past it to 100%, as it does now and then to calibrate the battery).
    var limit: Int?
    /// Minutes to full, or to the limit when there is one.
    var minutes: Int?
    /// It can't keep up with the Mac (the battery drains on it), or is a small phone-style charger.
    var slow = false
    /// Optimized Charging is holding the charge and expects to finish by then.
    var optimizedFullBy: Date?
    /// macOS is holding the charge (2.0, owner 2026-12-03): "Charging on Hold · 85%", with the reason on the right
    /// only when it's known ("Home rule", "Limit 85%"), and no time.
    var onHold = false
    var percent = 0
    var holdNote: String?

    /// Under this a charger is called slow outright: a phone or tablet charger, not a Mac's.
    static let slowWatts = 30

    var leftText: String {
        if onHold { return "Charging on Hold · \(percent)%" }
        if optimizedFullBy != nil { return "Optimized Charging" }
        if slow { return "Slow charger · \(watts) W" }
        return "\(watts) W charger"
    }

    /// "Reaches 85% in 47 min" to a limit, "Fully charges in 1 hr 25 min" to 100% (owner's wording, 2026-11-30);
    /// before there's a time, "Charging to 85%" or "Charging to full".
    var rightText: String {
        if onHold { return holdNote ?? "" }
        if let by = optimizedFullBy { return "Full by \(by.formatted(date: .omitted, time: .shortened))" }
        guard let limit, limit < 100 else {
            return minutes.map { "Fully charges in \(Self.duration($0))" } ?? "Charging to full"
        }
        guard let minutes else { return "Charging to \(limit)%" }
        return "Reaches \(limit)% in \(Self.duration(minutes))"
    }

    /// Minutes under an hour, else hours and minutes: "47 min", "1 hr", "1 hr 25 min".
    static func duration(_ minutes: Int) -> String {
        let m = max(1, minutes)
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) hr" : "\(m / 60) hr \(m % 60) min"
    }
}

/// Wi-Fi connected, Bluetooth device connected: shown like a charging event. A Personal Hotspot
/// connection uses the wide bar with a body under it, like volume, so the phone's name has room.
/// A button in an event's hover-for-more body (2.0): Clear, More…. The store runs its action by `id`.
struct EventButton: Equatable {
    var id: String
    var title: String
    var primary = false
}

struct IslandEvent: Equatable {
    /// `disk`: the low-space alert (2.0, off by default; the free space in the right wing, the offer on hover).
    enum Kind { case wifi, hotspot, disk }
    var kind: Kind
    var icon: String
    /// The name: the network or the device.
    var title: String
    /// Short status word for the chin: "On", "Off", "Connected".
    var detail: String
    /// Its own colour; the kind's colour when nil.
    var tint: Color? = nil
    /// Hover for more (2.0): a line under the wings while the pointer is on it ("Strong signal").
    var more: String? = nil
    /// A second, smaller line under it, and buttons under that (the low-space alert's offer).
    var more2: String? = nil
    var buttons: [EventButton] = []
    var seconds: Double { kind == .disk ? 8 : 3 }

    /// The body's height under the wings while hovered: one line, two, and the buttons' row.
    var moreHeight: Double {
        var h = more2 == nil ? Double(IslandLayout.levelBodyHeight) : 46
        if !buttons.isEmpty { h += 34 }
        return h
    }
}

/// Shazam in the notch: listening, then what it heard. One content kind throughout, so the glyph can fly from the wing
/// into the artwork's place.
struct ShazamState: Equatable {
    enum Phase: Equatable {
        case listening
        case match(ShazamSong)
        case noMatch
        case micDenied
        case failed(String)
    }
    var phase = Phase.listening
    /// Pulled in from the right: the mark sits in the right wing and the equaliser in the left.
    var fromRight = false
    /// Pulled in with two fingers: the mark is already in place, so the island doesn't fade it in.
    var pulled = false
    /// When listening began, for the ripples' clock.
    var started = Date()

    var song: ShazamSong? { if case .match(let s) = phase { s } else { nil } }
    var listening: Bool { phase == .listening }

    /// The line in the body (or the chin) while there's no song.
    var text: String {
        switch phase {
        case .listening: "Listening…"
        case .match(let s): s.title
        case .noMatch: "No match. Try closer to the sound"
        case .micDenied: "Allow the microphone in Settings ›"
        case .failed(let m): m
        }
    }

    /// How long the result stays.
    var hold: Double {
        switch phase {
        case .listening: .infinity
        case .match: 8
        case .noMatch: 3
        case .micDenied, .failed: 4
        }
    }
}

/// Two fingers dragging Shazam in over the idle notch, before it listens (DESIGN.md "Shazam", "Pulling it in").
struct ShazamPull: Equatable {
    /// +1 fingers moving right (the mark comes in from the left), -1 left; 0 until they pick a side.
    var dir = 0
    /// 0 untouched, 0.5 the commit point (the mark home, the ring full), toward 1 the further past it.
    var progress = 0.0
    /// Let go short of the commit point: springing back out.
    var releasing = false
    /// The pull has caught (the first light tick has played).
    var caught = false

    var armed: Bool { progress >= 0.5 }
    /// How far in the mark is, 0 to 1 at the commit point.
    var reach: Double { min(max(progress / 0.5, 0), 1) }
}

/// Two fingers dragging up or down over Shazam while it listens, to stop it (DESIGN.md "Shazam", "Stopping it").
struct ShazamDrag: Equatable {
    /// -1 up (pushed back into the notch), +1 down (pulled off the bottom); 0 until the fingers pick a way.
    var dir = 0
    /// 0 untouched, 0.5 the commit point, toward 1 past it.
    var progress = 0.0
    var releasing = false
    var caught = false

    var armed: Bool { progress >= 0.5 }
    var reach: Double { min(max(progress / 0.5, 0), 1) }
}

/// Two fingers up or down over the island, followed (2.0; DESIGN.md "Gestures").
struct LiveSwipe: Equatable {
    /// -1 up (hide or close), +1 down (bring back or open); 0 until the fingers pick a way.
    var dir = 0
    /// 0 untouched, 0.5 the commit point, toward 1 past it.
    var progress = 0.0
    var releasing = false
    var caught = false

    var armed: Bool { progress >= 0.5 }
    var reach: Double { min(max(progress / 0.5, 0), 1) }
}

/// The speed test's phase, for the glow bar: download fills the first half (blue), upload the second (purple), each
/// over about `SpeedTest.phaseSeconds` from `since`.
struct SpeedPhase: Equatable {
    var uploading: Bool
    var since: Date
    /// The figures so far (Mbps, and the loaded ping in ms), for the line where only the numbers roll.
    var download: Double = 0
    var upload: Double = 0
    var ping: Double?
}

/// A join (or an update) in progress. Updates in place (one content kind), so the notch doesn't remount between steps.
struct ConnectionProgress: Equatable {
    enum State: Equatable {
        case working(String)
        case done
        case failed(String)
    }
    var name: String
    var hotspot: Bool
    var state: State
    /// Not a network join: its own symbol and colour, and what the result says.
    var icon: String? = nil
    var tint: Color? = nil
    var doneText: String? = nil
    /// The result can be clicked (the update's "What's new"): the button's label.
    var actionLabel: String? = nil
    /// How long the result stays; nil for the usual 2.5 s.
    var hold: Double? = nil
    /// The whole job's progress, 0...1 (an update): shown as a bar that becomes a check when it is done.
    var fraction: Double? = nil
    /// A speed test running: the glow bar along the notch's bottom edge (`SpeedGlowBar`).
    var speed: SpeedPhase? = nil
    /// A Wi-Fi join that failed for want of the password (2.0): the notch offers to take it on hover.
    var askPassword: WiFiNetwork? = nil

    /// The line under the wings, or beside the icon in the chin.
    var text: String {
        switch state {
        case .working(let step): step
        case .done: doneText ?? "Connected to \(name)"
        case .failed(let message): message
        }
    }
}
