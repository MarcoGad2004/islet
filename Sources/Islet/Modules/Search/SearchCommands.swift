import Foundation

/// Controls typed into search (DESIGN.md "Search", "Typed controls"): "wifi off", "dark mode",
/// "volume 30", "airpods". Return does it and the island shows the result. Also the words that jump to a Stats page
/// ("storage", "cpu", "clean up").
enum SearchCommand: Equatable {
    /// nil: switch it the other way.
    case wifi(Bool?)
    case bluetooth(Bool?)
    case darkMode(Bool?)
    /// 0...100, or nil to show the level and open Sound.
    case volume(Int?)
    case mute(Bool)
    case brightness(Int?)
    /// Connect or disconnect your AirPods (or other headphones) that are paired.
    case airpods
    case lowPower(Bool?)
    case stats(StatsJump)
    /// Start a timer of this many seconds ("timer 10 min", "10 min timer", "set a timer for 1:30"), shown in the notch.
    case timer(TimeInterval)
    /// "cancel timer", "stop timer" while one is going.
    case cancelTimer

    enum StatsJump: Equatable { case storage, cleanUp, cpu, memory, gpu, overview }

    /// The command the whole text asks for, or nil. Whole words only, so "wifi" is a command and "wif" still a search.
    static func parse(_ raw: String) -> SearchCommand? {
        var t = raw.lowercased().trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "’", with: "'")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard !t.isEmpty, t.count <= 40 else { return nil }
        if let timer = timerCommand(t) { return timer }
        // "turn off wifi", "turn wifi off", "switch on bluetooth", "set volume to 30", "volume to 30%".
        var state: Bool?
        for (prefix, s) in [("turn on ", true), ("turn off ", false), ("switch on ", true), ("switch off ", false),
                            ("enable ", true), ("disable ", false)] where t.hasPrefix(prefix) {
            state = s; t = String(t.dropFirst(prefix.count))
        }
        for p in ["turn ", "switch ", "set ", "toggle "] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        if t.hasSuffix(" on") { state = true; t = String(t.dropLast(3)) }
        else if t.hasSuffix(" off") { state = false; t = String(t.dropLast(4)) }
        t = t.replacingOccurrences(of: " to ", with: " ")

        switch t {
        case "wifi", "wi-fi", "wi fi": return .wifi(state)
        case "bluetooth", "bt": return .bluetooth(state)
        case "dark mode", "dark appearance": return .darkMode(state)
        case "dark": return .darkMode(state ?? true)
        case "light mode", "light appearance", "light": return .darkMode(state.map { !$0 } ?? false)
        case "low power", "low power mode": return .lowPower(state)
        case "mute": return .mute(state ?? true)
        case "unmute": return .mute(false)
        case "airpods", "pods", "headphones", "connect airpods", "disconnect airpods": return state == nil ? .airpods : nil
        case "storage", "disk", "disk space", "ssd", "free space": return state == nil ? .stats(.storage) : nil
        case "clean up", "cleanup", "free up space", "free up storage", "clean up storage", "clear space": return state == nil ? .stats(.cleanUp) : nil
        case "cpu", "processor": return state == nil ? .stats(.cpu) : nil
        case "memory", "ram": return state == nil ? .stats(.memory) : nil
        case "gpu", "graphics": return state == nil ? .stats(.gpu) : nil
        case "stats", "mac stats", "system stats": return state == nil ? .stats(.overview) : nil
        default: break
        }

        // Levels: "volume", "volume 30", "vol 30%", "brightness 80".
        let levels: [([String], (Int?) -> SearchCommand)] = [(["volume", "vol", "sound"], { .volume($0) }),
                                                             (["brightness", "bright"], { .brightness($0) })]
        for (words, make) in levels {
            for w in words {
                if t == w { return state == nil ? make(nil) : nil }
                guard t.hasPrefix(w + " ") else { continue }
                var n = String(t.dropFirst(w.count + 1))
                if n.hasSuffix("%") { n.removeLast() }
                n = n.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty, n.count <= 3, n.allSatisfy(\.isNumber), let v = Int(n) else { return nil }
                return make(min(100, v))
            }
        }
        return nil
    }

    /// "timer 10 min", "timer for 10 minutes", "10 min timer", "set a timer for 1:30", "start a 5 minute timer",
    /// "cancel timer". The length alone ("10 min") isn't a timer: it could be a search or a unit answer.
    static func timerCommand(_ text: String) -> SearchCommand? {
        var t = text
        for p in ["set a ", "set ", "start a ", "start ", "new "] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)); break }
        if ["cancel timer", "stop timer", "cancel the timer", "stop the timer", "end timer", "timer off", "timer stop",
            "timer cancel"].contains(t) {
            return .cancelTimer
        }
        var length: String?
        if t.hasPrefix("timer ") {
            length = String(t.dropFirst(6))
            if length!.hasPrefix("for ") { length = String(length!.dropFirst(4)) }
        } else if t.hasSuffix(" timer") {
            length = String(t.dropLast(6))
            if length!.hasSuffix("-minute") || length!.hasSuffix("-second") || length!.hasSuffix("-hour") {
                length = length!.replacingOccurrences(of: "-", with: " ")
            }
        }
        guard let length, let seconds = TimerDuration.parse(length) else { return nil }
        return .timer(seconds)
    }
}
