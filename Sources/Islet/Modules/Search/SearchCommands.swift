import Foundation

/// Controls typed into search (DESIGN.md "Search", "Typed controls"): "wifi off", "dark mode", "focus work",
/// "volume 30", "airpods". Return does it and the island shows the result. Also the words that jump to a Stats page
/// ("storage", "cpu", "clean up").
enum SearchCommand: Equatable {
    /// nil: switch it the other way.
    case wifi(Bool?)
    case bluetooth(Bool?)
    case darkMode(Bool?)
    /// A Focus by name ("Work"), nil for Do Not Disturb; off turns the Focus that's on off.
    case focus(String?)
    case focusOff
    /// 0...100, or nil to show the level and open Sound.
    case volume(Int?)
    case mute(Bool)
    case brightness(Int?)
    /// Connect or disconnect your AirPods (or other headphones) that are paired.
    case airpods
    case lowPower(Bool?)
    case stats(StatsJump)

    enum StatsJump: Equatable { case storage, cleanUp, cpu, memory, gpu, overview }

    /// The command the whole text asks for, or nil. Whole words only, so "wifi" is a command and "wif" still a search.
    static func parse(_ raw: String) -> SearchCommand? {
        var t = raw.lowercased().trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "’", with: "'")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard !t.isEmpty, t.count <= 40 else { return nil }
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

        // Focus: "focus", "focus work", "work focus", "dnd", "do not disturb", "focus off".
        if ["dnd", "do not disturb"].contains(t) { return state == false ? .focusOff : .focus(nil) }
        if t == "focus" { return state == false ? .focusOff : .focus(nil) }
        if t.hasPrefix("focus ") || t.hasSuffix(" focus") {
            let name = t.hasPrefix("focus ") ? String(t.dropFirst(6)) : String(t.dropLast(6))
            guard !name.isEmpty, name.count <= 24 else { return nil }
            if state == false { return .focusOff }
            return .focus(name.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " "))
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
}
