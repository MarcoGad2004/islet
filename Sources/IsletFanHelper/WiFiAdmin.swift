import Foundation

// The Wi-Fi page's network details (2.0) need root for two things: Forget and Renew Lease
// (RESEARCH.md "Wi-Fi details"). CoreWiFi's own calls for them are kept for Apple's apps, so the helper uses what macOS
// gives root: its saved-network list and its own command-line tools. Nothing here goes through a shell.

enum WiFiAdmin {
    /// macOS's saved Wi-Fi networks (root-only), one `wifi.network.ssid.<name>` entry each.
    static let knownPath = "/Library/Preferences/com.apple.wifi.known-networks.plist"
    private static let prefix = "wifi.network.ssid."
    static let queue = DispatchQueue(label: "islet.helper.wifi")

    static func knownNetworks() -> [[String: Any]] {
        guard let data = FileManager.default.contents(atPath: knownPath),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [] }
        return root.compactMap { key, value -> [String: Any]? in
            guard key.hasPrefix(prefix), let entry = value as? [String: Any] else { return nil }
            let ssid = (entry["SSID"] as? Data).flatMap { String(data: $0, encoding: .utf8) } ?? String(key.dropFirst(prefix.count))
            var out: [String: Any] = [WiFiHelperKey.ssid: ssid, WiFiHelperKey.autoJoin: !(entry["AutoJoinDisabled"] as? Bool ?? false)]
            let joined = [entry["JoinedByUserAt"], entry["JoinedBySystemAt"]].compactMap { $0 as? Date }.max()
            if let joined { out[WiFiHelperKey.lastJoined] = joined }
            if let added = entry["AddedAt"] as? Date { out[WiFiHelperKey.added] = added }
            return out
        }
    }

    static func forget(_ ssid: String, interface: String) -> (Bool, String?) {
        guard WiFiHelperInput.validSSID(ssid), WiFiHelperInput.validInterface(interface) else { return (false, "That network isn't valid.") }
        let r = run("/usr/sbin/networksetup", ["-removepreferredwirelessnetwork", interface, ssid])
        // networksetup exits 0 even when it fails, and says so in its output.
        let lower = r.output.lowercased()
        guard r.status == 0, !lower.contains("error"), !lower.contains("not found") else {
            return (false, "macOS wouldn't forget \(ssid).")
        }
        // Its password, where macOS keeps Wi-Fi passwords. Gone already on some versions: not an error.
        _ = run("/usr/bin/security", ["delete-generic-password", "-D", "AirPort network password", "-a", ssid,
                                      "/Library/Keychains/System.keychain"])
        return (true, nil)
    }

    static func renewLease(_ interface: String) -> (Bool, String?) {
        guard WiFiHelperInput.validInterface(interface) else { return (false, "That interface isn't valid.") }
        let r = run("/usr/sbin/ipconfig", ["set", interface, "DHCP"])
        return r.status == 0 ? (true, nil) : (false, "The lease couldn't be renewed.")
    }

    /// Runs a tool and waits for it (15 s at most), returning its exit status and what it printed.
    private static func run(_ tool: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (-1, "") }
        let deadline = Date().addingTimeInterval(15)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); return (-1, "") }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (p.terminationStatus, out)
    }
}
