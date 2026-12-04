import Foundation
import Security

// Shared by Dynamic Peninsula and its fan helper (RESEARCH.md "Mac Stats", spike results): the helper runs as root
// through `SMAppService.daemon` and is the only thing that writes the SMC.

enum FanHelperInfo {
    static let machService = "com.marcogad.islet.fanhelper"
    static let plistName = "com.marcogad.islet.fanhelper.plist"
    /// Raised when the protocol changes, so an older helper still registered is replaced.
    static let version = 7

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
    /// Where the fans go back to macOS when the reading falls this low; nil: never given back.
    let release: Double?
    /// The speed the fans never go under while held, as a multiple of the fan's own minimum (1: the minimum). A
    /// multiple, not a fixed speed, because minimums differ between Macs.
    var floor: Double = 1

    /// Owner, 2026-12-02: both hold the fans all the time. Cool keeps them at their lowest speed (about 2,300 rpm),
    /// Chill at 1.3 times that (about 3,000 rpm on an M4 Pro), and each ramps up from there as needed.
    static let cool = FanCurve(start: 50, full: 75, release: nil)
    static let chill = FanCurve(start: 45, full: 65, release: nil, floor: 1.3)

    static func of(chill: Bool) -> FanCurve { chill ? .chill : .cool }

    /// What the curves follow (owner, 2026-12-02: hot spots, not the CPU average): the mean of the hottest quarter of
    /// the CPU and GPU sensors that read sensibly. Closer to what macOS reacts to than the average, without one odd
    /// sensor (some read 75°C at idle) setting the fans off on its own.
    /// Another part's temperature put on this curve's scale: its `start` lands on the curve's start, its `full` on
    /// the curve's full, so whichever part needs cooling most can set the speed.
    func equivalent(_ celsius: Double, of zone: FanZone) -> Double {
        start + (celsius - zone.start) / (zone.full - zone.start) * (full - start)
    }

    /// Smoothing (owner, 2026-12-02: no fluttering as one part's temperature jumps every second): readings come in
    /// every 2 s; a rise counts for 35% of the gap, a fall for 12% (about 10 s and 30 s to settle).
    static func smooth(_ previous: Double?, _ reading: Double) -> Double {
        guard let previous else { return reading }
        return previous + (reading > previous ? 0.35 : 0.12) * (reading - previous)
    }

    /// The fan target's steps: at most this much per 2 s up and down, and nothing written for less than `deadband`.
    static let rampUp: Double = 400
    static let rampDown: Double = 200
    static let deadband: Double = 60

    /// The next target from the last one written: no faster than the ramps, and the same while within the deadband.
    static func ramp(from last: Double?, to wanted: Double) -> Double {
        guard let last else { return wanted }
        let step = Swift.min(Swift.max(wanted - last, -rampDown), rampUp)
        return abs(wanted - last) < deadband ? last : last + step
    }

    static func reading(_ celsius: [Double]) -> Double? {
        let xs = celsius.filter { $0 >= 10 && $0 < 130 }.sorted(by: >)
        guard !xs.isEmpty else { return nil }
        let top = xs.prefix(Swift.max(1, xs.count / 4))
        return top.reduce(0, +) / Double(top.count)
    }

    /// The lowest speed this curve holds a fan at, from the fan's own minimum and maximum.
    func base(min lo: Double, max hi: Double) -> Double { Swift.min(lo * Swift.max(floor, 1), hi) }

    /// The target for a temperature, or nil below the start when macOS should have the fans (a curve with a release).
    func target(celsius t: Double, min lo: Double, max hi: Double) -> Double? {
        let b = base(min: lo, max: hi)
        guard t >= start else { return release == nil ? b : nil }
        let f = Swift.min(1, (t - start) / (full - start))
        return b + (hi - b) * f
    }
}

/// Parts besides the chip that Cool watches, each with its own "warm" and "hot" (SMC key prefixes; the battery keeps
/// below about 45°C, the SSD below about 70°C).
struct FanZone: Sendable {
    let name: String
    let prefixes: [String]
    let start: Double
    let full: Double

    static let battery = FanZone(name: "Battery", prefixes: ["TB"], start: 35, full: 45)
    static let ssd = FanZone(name: "SSD", prefixes: ["TH0x"], start: 55, full: 70)
    static let all = [battery, ssd]

    /// Comfort (owner, 2026-12-03): the case you touch. An M4 Pro has no sensor on the palm rest surface itself; the
    /// survey (RESEARCH.md "Comfort sensors") found four in the case near the palm rests (`TaLT`, `TaRT`, `TaLW`,
    /// `TaRW`) that follow the case's warmth: about 28°C at idle. From 34°C the case starts to feel warm, by 40°C hot.
    /// A Mac without them falls back to the chip.
    static let palmRest = FanZone(name: "Palm rest", prefixes: FanComfort.palmKeys, start: 33, full: 37)
    static let bottomCase = FanZone(name: "Case", prefixes: FanComfort.bottomKeys, start: 34, full: 40)
    /// Comfort still watches the chip, but only to keep it safe: from 80°C, full speed by 95°C.
    static let chipSafety = FanZone(name: "Chip", prefixes: [], start: 80, full: 95)
}

/// The options that apply on top of a profile (owner, 2026-12-03), sent by the app with every heartbeat.
enum FanOptions {
    /// Quiet hours: the fans no faster than this (rpm); 0 for no limit. Lifts at `FanHelperInfo.handBackCelsius`.
    static let cap = "cap"
    /// Get ahead of heat: Cool and Chill start rising as soon as the chip stays busy.
    static let preCool = "preCool"
    /// Keep cool where you touch: Cool and Chill follow the palm rest and bottom case instead of the chip.
    static let comfort = "comfort"
}

/// Surface sensors (exact SMC keys; from the M4 Pro survey, 2026-12-03). No palm rest surface sensor was found
/// (`Ts0P`/`Ts1P` didn't move under resting palms), so `palmKeys` is empty until one is.
enum FanComfort {
    static let palmKeys: [String] = []
    static let bottomKeys: [String] = ["TaLT", "TaRT", "TaLW", "TaRW"]
}

/// Get ahead of heat: how busy the chip must be (share of all cores) and for how long before the fans rise early.
enum FanPreCool {
    static let busy = 0.5
    static let seconds: TimeInterval = 4
    /// At full load the busy reading sits this far along the curve (0 = start, 1 = full).
    static let reach = 0.6

    /// The busy reading on a curve's scale for a load (0...1), or nil when not busy enough.
    static func reading(load: Double, curve: FanCurve) -> Double? {
        guard load >= busy else { return nil }
        let f = Swift.min(1, (load - busy) / (1 - busy))
        return curve.start + (curve.full - curve.start) * reach * f
    }
}

/// Keys of the helper's status dictionary.
enum FanHelperStatus {
    static let mode = "mode"           // "automatic", "manual", "full" or "cool"
    static let rpm = "rpm"             // the target while manual
    static let reason = "reason"       // why the fans were last handed back by the helper itself, if they were
    static let version = "version"
    static let reading = "reading"     // Cool: the smoothed temperature the curve follows, on the chip's scale
    static let raw = "raw"             // Cool: this moment's reading before smoothing, on the same scale
    static let driver = "driver"       // Cool: which part set it: "Chip", "Busy", "Battery", "SSD", "Case"
    static let partCelsius = "part"    // Cool: that part's own temperature
    static let engaged = "engaged"     // Cool: whether the helper holds the fans (else macOS has them)
    static let capped = "capped"       // Quiet hours: the limit is holding the fans down now
    static let load = "load"           // Cool: the chip's load (0...1) when getting ahead of heat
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
    /// The options on top of the profile (`FanOptions`). Sent with each heartbeat, so a restarted helper has them.
    func setOptions(_ options: NSDictionary)

    // Wi-Fi (2.0, v5): what needs root in the Wi-Fi page's network details (RESEARCH.md "Wi-Fi details").

    /// The networks macOS has saved, from its own list: `WiFiHelperKey` dictionaries.
    func knownNetworks(reply: @escaping (NSArray) -> Void)
    /// Forgets a saved network and its stored password.
    func forgetNetwork(_ ssid: String, interface: String, reply: @escaping (Bool, String?) -> Void)
    /// Asks the router for a fresh address (DHCP) on the Wi-Fi interface.
    func renewLease(_ interface: String, reply: @escaping (Bool, String?) -> Void)
}

/// Keys of a saved network's dictionary from `knownNetworks`.
enum WiFiHelperKey {
    static let ssid = "ssid"
    static let autoJoin = "autoJoin"
    static let lastJoined = "lastJoined"   // Date, absent when never joined
    static let added = "added"             // Date
}

enum WiFiHelperInput {
    /// A Wi-Fi interface name as macOS gives it (en0, en1...): anything else is refused before it reaches a command.
    static func validInterface(_ s: String) -> Bool {
        s.count <= 5 && s.hasPrefix("en") && s.dropFirst(2).allSatisfy(\.isASCII) && Int(s.dropFirst(2)) != nil
    }
    /// An SSID is 1 to 32 bytes; no NUL (it goes to a command as one argument, never through a shell).
    static func validSSID(_ s: String) -> Bool {
        let n = s.utf8.count
        return n >= 1 && n <= 32 && !s.contains("\0")
    }
}

/// Which file a running program was started from, to notice that the app was replaced under it (owner, 2026-12-03:
/// an update swaps the whole app, so the helper's path then names a new file). Two readings are the same file when
/// the device, inode, size and modification time all match.
struct ExecutableIdentity: Equatable {
    var device: UInt64
    var inode: UInt64
    var size: Int64
    var modifiedSeconds: Int64
    var modifiedNanoseconds: Int64

    /// The file at `path` now, or nil when it is gone or can't be read.
    static func read(_ path: String) -> ExecutableIdentity? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return ExecutableIdentity(device: UInt64(info.st_dev), inode: UInt64(info.st_ino), size: Int64(info.st_size),
                                  modifiedSeconds: Int64(info.st_mtimespec.tv_sec),
                                  modifiedNanoseconds: Int64(info.st_mtimespec.tv_nsec))
    }

    /// Whether the file has been replaced: it is gone, or no longer the file `started` read. A reading that failed at
    /// the start (nil) never counts as replaced, so a helper that couldn't tell never quits on a guess.
    static func replaced(started: ExecutableIdentity?, now: ExecutableIdentity?) -> Bool {
        guard let started else { return false }
        return now != started
    }
}
