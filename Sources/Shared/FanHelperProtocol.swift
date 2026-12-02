import Foundation
import Security

// Shared by Dynamic Peninsula and its fan helper (RESEARCH.md "Mac Stats", spike results): the helper runs as root
// through `SMAppService.daemon` and is the only thing that writes the SMC.

enum FanHelperInfo {
    static let machService = "com.marcogad.islet.fanhelper"
    static let plistName = "com.marcogad.islet.fanhelper.plist"
    /// Raised when the protocol changes, so an older helper still registered is replaced.
    static let version = 3

    /// Only Dynamic Peninsula may talk to the helper, and the app only trusts that helper: each must be signed by the
    /// same team as the one checking. Development builds are signed by one team and releases (Developer ID) by another,
    /// so the team comes from our own signature rather than being written here.
    static var appRequirement: String { requirement(identifier: "com.marcogad.islet") }
    static var helperRequirement: String { requirement(identifier: "com.marcogad.islet.fanhelper") }

    private static func requirement(identifier: String) -> String {
        // An unsigned build has no team: then nothing matches, and the fans can't be changed.
        let team = ownTeam() ?? "unsigned"
        return #"anchor apple generic and certificate leaf[subject.OU] = "\#(team)" and identifier "\#(identifier)""#
    }

    /// The team that signed this process.
    static func ownTeam() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Hand the fans back when the app hasn't been heard from for this long while it holds them.
    static let heartbeatTimeout: TimeInterval = 10
    /// The app checks in this often while it holds them.
    static let heartbeatInterval: TimeInterval = 3
    /// Hand the fans back to macOS at this average CPU temperature (°C), whatever speed was set.
    static let handBackCelsius: Double = 90

    /// Cool's release: the helper gives the fans back to macOS once the CPU has been at or under the curve's
    /// `release` temperature this long, so they don't start and stop at the edge.
    static let coolReleaseSeconds: TimeInterval = 30
}

/// The Cool profile's fan curves (owner, 2026-12-02; made stronger and Chill added the same day). The fans start at
/// their minimum at `start` and reach their maximum at `full`. Cool: below `start` macOS has them (off when cool), and
/// the helper gives them back after a while at or under `release`. Chill: they never stop; below `start` they sit at
/// their minimum.
struct FanCurve: Equatable, Sendable {
    let start: Double
    let full: Double
    /// nil: never given back (Chill).
    let release: Double?

    static let cool = FanCurve(start: 50, full: 75, release: 45)
    static let chill = FanCurve(start: 45, full: 65, release: nil)

    static func of(chill: Bool) -> FanCurve { chill ? .chill : .cool }

    /// The target for a CPU temperature, or nil below the start when macOS should have the fans (Cool).
    func target(celsius t: Double, min lo: Double, max hi: Double) -> Double? {
        guard t >= start else { return release == nil ? lo : nil }
        let f = Swift.min(1, (t - start) / (full - start))
        return lo + (hi - lo) * f
    }
}

/// Keys of the helper's status dictionary.
enum FanHelperStatus {
    static let mode = "mode"           // "automatic", "manual", "full" or "cool"
    static let rpm = "rpm"             // the target while manual
    static let reason = "reason"       // why the fans were last handed back by the helper itself, if they were
    static let version = "version"
}

@objc(IsletFanHelperProtocol)
protocol FanHelperProtocol {
    func status(reply: @escaping (NSDictionary) -> Void)
    /// Both fans at `rpm` (kept within each fan's range). Taking them over takes a few seconds the first time.
    func setSpeed(_ rpm: Double, reply: @escaping (Bool, String?) -> Void)
    func setFullSpeed(reply: @escaping (Bool, String?) -> Void)
    /// The Cool profile: the helper follows `FanCurve.cool` (or `.chill`) from the CPU temperature. Cool takes the fans
    /// only while it's warm enough to need them and gives them back to macOS below that; Chill holds them throughout.
    func setCool(_ chill: Bool, reply: @escaping (Bool, String?) -> Void)
    /// Gives the fans back to macOS.
    func setAutomatic(reply: @escaping (Bool) -> Void)
    /// The app is still there; without one every `heartbeatTimeout` seconds the helper hands the fans back.
    func heartbeat()
}
