import AppKit

/// A countdown in the notch (2.0, owner 2026-12-12): started from macOS Spotlight, Shortcuts or Siri (`StartTimerIntent`)
/// or by typing "timer 10 min" in the notch's search. One timer at a time; starting another replaces it. It shows like
/// the iPhone's timer in the Dynamic Island: an orange ring on the left, the time left on the right, Pause and Cancel
/// on hover, and when it ends a sound and Stop / Repeat until it's stopped (DESIGN.md "Timer").
struct TimerState: Equatable, Codable, Sendable {
    /// The length it was started with, in seconds.
    var total: TimeInterval
    /// Running: when it reaches zero.
    var endsAt: Date?
    /// Paused: what was left.
    var pausedLeft: TimeInterval?
    /// It reached zero then (the alert is up until Stop).
    var doneAt: Date?

    var running: Bool { endsAt != nil && doneAt == nil }
    var paused: Bool { pausedLeft != nil && doneAt == nil }
    var done: Bool { doneAt != nil }

    /// Seconds left at `now`, never below zero.
    func left(at now: Date = Date()) -> TimeInterval {
        if done { return 0 }
        if let pausedLeft { return pausedLeft }
        guard let endsAt else { return total }
        return max(0, endsAt.timeIntervalSince(now))
    }

    /// 1 when it starts, 0 when it ends: the ring.
    func fraction(at now: Date = Date()) -> Double { total > 0 ? min(max(left(at: now) / total, 0), 1) : 0 }

    /// "10 min timer", "1 hr 30 min timer", "45 sec timer".
    var name: String { "\(TimerDuration.spoken(total)) timer" }
}

/// Reading and writing a timer's length.
enum TimerDuration {
    /// Longest timer: 24 hours, as Clock's.
    static let longest: TimeInterval = 24 * 3600

    /// "10", "10 min", "10m", "1h30", "1 hr 30 min", "90 sec", "1:30" (minutes and seconds), "1:30:00", "half an hour",
    /// "an hour", "1.5 hours". A bare number is minutes. Nil when it isn't a length, or is zero or over a day.
    static func parse(_ raw: String) -> TimeInterval? {
        var t = raw.lowercased().trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 30 else { return nil }
        switch t {
        case "half an hour", "half hour", "30 mins": return 1800
        case "an hour", "one hour", "a hour": return 3600
        case "a minute", "one minute": return 60
        case "quarter of an hour", "quarter hour", "a quarter of an hour", "a quarter hour": return 900
        default: break
        }
        // "1:30" is minutes and seconds, "1:30:00" hours too.
        if t.contains(":") {
            let parts = t.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard (2...3).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.count <= 2 && $0.allSatisfy(\.isNumber) }),
                  parts.dropFirst().allSatisfy({ $0.count == 2 }) else { return nil }
            let n = parts.compactMap { Double($0) }
            guard n.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
            let s = n.reduce(0) { $0 * 60 + $1 }
            return valid(s)
        }
        t = t.replacingOccurrences(of: " and ", with: " ").replacingOccurrences(of: ",", with: " ")
        if t.hasPrefix("a ") || t.hasPrefix("an ") { t = "1 " + String(t.drop(while: { $0 != " " }).dropFirst()) }
        // Numbers each followed by a unit (or a last bare number: minutes, or seconds after minutes).
        var total = 0.0
        var number = ""
        var unit = ""
        var lastUnit: Double?
        var any = false
        func flush() -> Bool {
            guard !number.isEmpty else { return unit.isEmpty }
            guard let n = Double(number) else { return false }
            let u: Double
            if unit.isEmpty {
                // "1h30" is 30 minutes, "5m30" 30 seconds, "10" ten minutes.
                u = lastUnit == 3600 ? 60 : lastUnit == 60 ? 1 : 60
            } else if let known = units[unit] {
                u = known
            } else {
                return false
            }
            total += n * u
            lastUnit = u
            any = true
            number = ""; unit = ""
            return true
        }
        for ch in t {
            if ch.isNumber || ch == "." {
                if !unit.isEmpty { guard flush() else { return nil } }
                number.append(ch)
            } else if ch.isLetter {
                guard !number.isEmpty || !unit.isEmpty else { return nil }
                unit.append(ch)
            } else if ch == " " {
                continue
            } else {
                return nil
            }
        }
        guard flush(), any else { return nil }
        return valid(total)
    }

    private static let units: [String: Double] = {
        var u: [String: Double] = [:]
        for w in ["s", "sec", "secs", "second", "seconds"] { u[w] = 1 }
        for w in ["m", "min", "mins", "minute", "minutes"] { u[w] = 60 }
        for w in ["h", "hr", "hrs", "hour", "hours"] { u[w] = 3600 }
        return u
    }()

    private static func valid(_ s: TimeInterval) -> TimeInterval? {
        let r = s.rounded()
        return r >= 1 && r <= longest ? r : nil
    }

    /// "10 min", "1 hr 30 min", "45 sec", "1 min 30 sec": the length, as the timer's name.
    static func spoken(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        let h = s / 3600, m = s % 3600 / 60, sec = s % 60
        var parts: [String] = []
        if h > 0 { parts.append("\(h) hr") }
        if m > 0 { parts.append("\(m) min") }
        if sec > 0 { parts.append("\(sec) sec") }
        return parts.isEmpty ? "0 sec" : parts.joined(separator: " ")
    }

    /// "9:59", "1:05:00": a clock face, as the Clock app draws it.
    static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded(.up))
        let h = s / 3600, m = s % 3600 / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// Runs the one timer and hands its state to the island. Every way in (Spotlight, Shortcuts, Siri, search) goes
/// through `shared`.
@MainActor
final class TimerCenter {
    static let shared = TimerCenter()

    /// The island; set by the app delegate. It gets the state at once.
    weak var store: IslandStore? { didSet { store?.setTimer(state) } }

    private(set) var state: TimerState? {
        didSet {
            guard state != oldValue else { return }
            save()
            store?.setTimer(state)
        }
    }

    private var finishTask: Task<Void, Never>?
    private var alarmTask: Task<Void, Never>?
    private var sound: NSSound?

    private static let key = "timerState"
    /// The alert's sound repeats this long, then stops; the alert stays a while longer, then goes by itself.
    static let ringSeconds: Double = 60
    static let alertSeconds: Double = 5 * 60

    private init() {
        // A timer running (or paused) when the app quit carries on; one that ended meanwhile is dropped.
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(TimerState.self, from: data),
           saved.paused || (saved.running && saved.left() > 0) {
            state = saved
            schedule()
        } else {
            UserDefaults.standard.removeObject(forKey: Self.key)
        }
    }

    // MARK: Doing it

    /// Starts a timer of `seconds` (replacing one that's going).
    func start(_ seconds: TimeInterval) {
        let s = min(max(seconds.rounded(), 1), TimerDuration.longest)
        stopRinging()
        state = TimerState(total: s, endsAt: Date().addingTimeInterval(s))
        schedule()
        // Without a notch the running timer isn't kept on screen (like music), so say it started.
        if store?.geometry?.floating == true, let name = state?.name {
            store?.showProgress(ConnectionProgress(name: name, hotspot: false, state: .done, icon: "timer",
                                                   tint: IsletColor.orange, doneText: "\(name.prefix(1).uppercased() + name.dropFirst()) started",
                                                   hold: 2))
        }
    }

    func pause() {
        guard var s = state, s.running else { return }
        s.pausedLeft = s.left()
        s.endsAt = nil
        finishTask?.cancel()
        state = s
    }

    func resume() {
        guard var s = state, s.paused, let left = s.pausedLeft else { return }
        s.endsAt = Date().addingTimeInterval(left)
        s.pausedLeft = nil
        state = s
        schedule()
    }

    func togglePause() { if state?.paused == true { resume() } else { pause() } }

    /// Cancel (running or paused) and Stop (the alert): it goes.
    func cancel() {
        finishTask?.cancel()
        stopRinging()
        state = nil
    }

    /// The alert's Repeat: the same length again.
    func again() {
        guard let total = state?.total else { return }
        start(total)
    }

    // MARK: Ending

    private func schedule() {
        finishTask?.cancel()
        guard let s = state, s.running else { return }
        let left = s.left()
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    private func finish() {
        guard var s = state, s.running else { return }
        // A sleep that woke early (or the clock moved): wait out the rest.
        if s.left() > 0.25 { schedule(); return }
        s.doneAt = Date()
        state = s
        ring()
    }

    /// The alert: the sound every couple of seconds for a minute, then quiet; the alert goes after five.
    private func ring() {
        alarmTask?.cancel()
        let doneAt = state?.doneAt
        alarmTask = Task { [weak self] in
            let start = Date()
            while !Task.isCancelled, Date().timeIntervalSince(start) < Self.ringSeconds {
                self?.playSound()
                try? await Task.sleep(for: .seconds(2))
            }
            try? await Task.sleep(for: .seconds(Self.alertSeconds - Self.ringSeconds))
            guard !Task.isCancelled, let self, self.state?.doneAt == doneAt else { return }
            self.state = nil
        }
    }

    private func playSound() {
        if sound == nil { sound = NSSound(named: NSSound.Name("Glass")) }
        sound?.stop()
        sound?.play()
    }

    private func stopRinging() {
        alarmTask?.cancel()
        alarmTask = nil
        sound?.stop()
    }

    private func save() {
        if let state, !state.done, let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: Self.key)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.key)
        }
    }
}
