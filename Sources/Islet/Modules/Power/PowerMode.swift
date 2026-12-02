import AppKit
import Foundation

/// Low Power, Automatic or High Power, as in System Settings > Battery > Energy Mode, for the power source in use.
///
/// Reading is free (`pmset -g`). Changing it needs root, and macOS has no public API for it, so (owner's decision,
/// 2026-11-20) the first change asks for an admin password once and installs a narrow sudoers rule that lets this
/// account run exactly `pmset -b|-c powermode 0|1|2` without one. Every later change is instant. Settings > General
/// can remove the rule.
///
/// Macs whose Energy Mode has no High Power (and Intel laptops) list `lowpowermode` instead of `powermode` (2.0, for
/// the Quiet fan profile): read the same way, with only Low Power and Automatic. The rule covers both keys; a rule
/// installed before 2.0 only has `powermode`, so on such a Mac the first change installs it again.
@MainActor @Observable
final class PowerModeController {
    enum Mode: Int, CaseIterable { case automatic = 0, low = 1, high = 2 }

    static let shared = PowerModeController()

    /// nil while unknown, or on a Mac without energy modes.
    private(set) var mode: Mode?
    private(set) var busy = false
    private(set) var error: String?
    private(set) var permissionInstalled = PowerModeController.ruleInstalled
    /// Whether this Mac has High Power (it lists `powermode`, and High Power hasn't been refused).
    private(set) var hasHighPower = false
    /// Told after the person changes Energy Mode here (not when a fan profile does), so a profile that set it ends.
    @ObservationIgnored var onUserChange: ((Mode) -> Void)?

    /// "powermode", or "lowpowermode" on Macs without High Power; nil until read, or with neither.
    nonisolated(unsafe) private static var key: String?
    private static let ruleVersionKey = "powerModeRuleVersion"
    private static let ruleVersion = 2

    static let rulePath = "/etc/sudoers.d/islet-powermode"
    nonisolated private static let pmset = "/usr/bin/pmset"
    static var ruleInstalled: Bool { FileManager.default.fileExists(atPath: rulePath) }

    func refresh() {
        Task {
            let m = await Self.read()
            if !busy { mode = m }
            hasHighPower = Self.key == "powermode" && !UserDefaults.standard.bool(forKey: Self.noHighPowerKey)
        }
    }

    /// Sets the mode for the source in use: `-c` on the power adapter, `-b` on battery.
    func set(_ new: Mode, onAC: Bool) {
        guard !busy, new != mode else { return }
        let before = mode
        mode = new // show it straight away; put it back if it fails
        busy = true
        error = nil
        Task {
            let flag = onAC ? "-c" : "-b"
            var ok = await Self.runSudo(flag: flag, mode: new)
            if !ok && Self.ruleOutdated {
                if await Self.installRule() {
                    permissionInstalled = true
                    ok = await Self.runSudo(flag: flag, mode: new)
                } else {
                    error = "Not changed: needs your admin password once."
                }
            } else if !ok {
                error = new == .high && !onAC ? "High Power isn't available on battery on this Mac." : "Couldn't change the power mode."
            }
            busy = false
            mode = ok ? await Self.read() ?? new : before
            if ok { onUserChange?(new) }
        }
    }

    // MARK: Fan profiles (2.0)

    private static let noHighPowerKey = "powerModeNoHighPower"

    /// Energy Mode on each power source this Mac has ("-b" battery, "-c" power adapter), from `pmset -g custom`.
    nonisolated static func readSources() async -> [String: Mode] {
        let out = await run(pmset, ["-g", "custom"])?.output ?? ""
        var flag: String?
        var modes: [String: Mode] = [:]
        for line in out.split(separator: "\n") {
            if line.hasPrefix("Battery Power") { flag = "-b"; continue }
            if line.hasPrefix("AC Power") { flag = "-c"; continue }
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard let flag, parts.count >= 2, parts[0] == "powermode" || parts[0] == "lowpowermode",
                  let n = Int(parts[1]), let m = Mode(rawValue: n) else { continue }
            modes[flag] = m
        }
        return modes
    }

    /// Sets `modes` (by power source flag) for a fan profile, asking for the password once if the rule is missing.
    /// Returns the sources that took it. High Power that doesn't stick is remembered, so the switch goes away.
    func setForProfile(_ modes: [String: Mode]) async -> Set<String> {
        guard !modes.isEmpty else { return [] }
        if Self.key == nil { _ = await Self.read() }
        var done = Set<String>()
        for (flag, m) in modes.sorted(by: { $0.key < $1.key }) {
            var ok = await Self.runSudo(flag: flag, mode: m)
            if !ok && Self.ruleOutdated {
                guard await Self.installRule() else { break }
                permissionInstalled = true
                ok = await Self.runSudo(flag: flag, mode: m)
            }
            if ok { done.insert(flag) }
        }
        if modes.values.contains(.high) {
            // A Mac without High Power can take the command and stay where it was: check it held somewhere.
            let now = await Self.readSources()
            if !done.contains(where: { now[$0] == .high }) {
                UserDefaults.standard.set(true, forKey: Self.noHighPowerKey)
                hasHighPower = false
            }
            done = done.filter { now[$0] == modes[$0] }
        }
        let m = await Self.read()
        if !busy { mode = m }
        return done
    }

    /// Back to `modes` straight away, for quitting: no prompt, and nothing to wait for.
    nonisolated static func restoreNow(_ modes: [String: Mode]) {
        for (flag, m) in modes {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
            p.arguments = ["-n", pmset, flag, key ?? "powermode", "\(m.rawValue)"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { continue }
            p.waitUntilExit()
        }
    }

    /// No rule, or one from before 2.0 on a Mac that needs `lowpowermode`.
    private static var ruleOutdated: Bool {
        !ruleInstalled || (key == "lowpowermode" && UserDefaults.standard.integer(forKey: ruleVersionKey) < ruleVersion)
    }

    /// Removes the sudoers rule (asks for the admin password).
    func removePermission() {
        Task {
            _ = await Self.admin("/bin/rm -f \(Self.rulePath)")
            permissionInstalled = Self.ruleInstalled
        }
    }

    // MARK: Plumbing

    private nonisolated static func read() async -> Mode? {
        let out = await run(pmset, ["-g"])?.output ?? ""
        // `pmset -g` lists the settings in use for the current source; "powermode" only appears on Macs that have it.
        for line in out.split(separator: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count >= 2, parts[0] == "powermode" || parts[0] == "lowpowermode", let n = Int(parts[1]) {
                key = String(parts[0])
                return Mode(rawValue: n)
            }
        }
        return nil
    }

    private nonisolated static func runSudo(flag: String, mode: Mode) async -> Bool {
        // -n: never prompt; without the rule this just fails.
        if key == "lowpowermode" && mode == .high { return false }
        return await run("/usr/bin/sudo", ["-n", pmset, flag, key ?? "powermode", "\(mode.rawValue)"])?.status == 0
    }

    /// Writes the rule to a temporary file, checks it with visudo, and installs it root-owned 0440. Only for a plain
    /// account name, so nothing odd can reach the rule or the shell.
    private static func installRule() async -> Bool {
        let user = NSUserName()
        guard !user.isEmpty, user.allSatisfy({ $0.isLetter || $0.isNumber || "._-".contains($0) }) else { return false }
        let commands = ["-b", "-c"].flatMap { f in
            (0...2).map { "\(pmset) \(f) powermode \($0)" } + (0...1).map { "\(pmset) \(f) lowpowermode \($0)" }
        }.joined(separator: ", ")
        let rule = "# Installed by Islet: lets \(user) switch the Energy Mode without a password. Remove in Islet's Settings.\n"
            + "\(user) ALL=(root) NOPASSWD: \(commands)\n"
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("islet-powermode-\(UUID().uuidString)")
        guard (try? rule.write(to: tmp, atomically: true, encoding: .utf8)) != nil else { return false }
        defer { try? FileManager.default.removeItem(at: tmp) }
        let script = "/usr/sbin/visudo -cf '\(tmp.path)' && /usr/bin/install -m 0440 -o root -g wheel '\(tmp.path)' \(rulePath)"
        let ok = await admin(script)
        if ok { UserDefaults.standard.set(ruleVersion, forKey: ruleVersionKey) }
        return ok
    }

    /// Runs a shell command as root behind the standard macOS admin prompt.
    private static func admin(_ command: String) async -> Bool {
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        return await Task.detached {
            var err: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&err)
            return err == nil
        }.value
    }

    private nonisolated static func run(_ path: String, _ args: [String]) async -> (status: Int32, output: String)? {
        await Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = args
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return nil }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}
