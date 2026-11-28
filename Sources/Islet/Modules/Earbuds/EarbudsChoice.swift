import Foundation

/// AirPods paired with this Mac.
struct PairedEarbuds: Identifiable, Equatable, Sendable {
    /// The Bluetooth address, "38:c4:3a:16:ff:cd".
    var id: String
    var name: String

    /// Whose case sent this broadcast, or nil for a stranger's (RESEARCH.md "AirPods case"). macOS recognises paired
    /// AirPods: it decodes their message, which then has the end of their address (bytes 20 to 22; for anyone else's
    /// those are scrambled), and gives them their name, where a stranger's has none. The address decides, as two pairs can
    /// share a name; the name is for a message without it, and only if it's just one pair's.
    static func sender(of d: Data, named name: String?, among paired: [PairedEarbuds]) -> PairedEarbuds? {
        if d.count >= 23 {
            let end = d[20...22].map { String(format: "%02x", $0) }.joined(separator: ":")
            let matches = paired.filter { $0.id.hasSuffix(":" + end) }
            if matches.count == 1 { return matches[0] }
        }
        guard let name, !name.isEmpty else { return nil }
        let matches = paired.filter { $0.name == name }
        return matches.count == 1 ? matches[0] : nil
    }
}

/// Which AirPods may show the case card (the status page, under "AirPods case").
enum EarbudsChoice {
    /// The chosen addresses. Not set until the first choice.
    static let key = "earbudsAllowed"

    static var stored: [String]? { UserDefaults.standard.stringArray(forKey: key) }

    /// Until a choice is made: the pairs named for this Mac's user, else the only pair. Once made, just those chosen, so
    /// a pair added later stays off until it's turned on.
    static func allowed(_ paired: [PairedEarbuds], stored: [String]?, user: String) -> Set<String> {
        if let stored { return Set(stored) }
        let first = user.split(separator: " ").first.map(String.init) ?? ""
        let own = first.isEmpty ? [] : paired.filter { $0.name.range(of: first, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        if !own.isEmpty { return Set(own.map(\.id)) }
        return paired.count == 1 ? [paired[0].id] : []
    }

    static func allowed(_ paired: [PairedEarbuds]) -> Set<String> {
        allowed(paired, stored: stored, user: NSFullUserName())
    }

    static func set(_ id: String, on: Bool, among paired: [PairedEarbuds]) {
        var ids = allowed(paired)
        if on { ids.insert(id) } else { ids.remove(id) }
        UserDefaults.standard.set(ids.sorted(), forKey: key)
    }
}
