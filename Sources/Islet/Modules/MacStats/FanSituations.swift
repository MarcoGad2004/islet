import AppKit
import CoreAudio
import CoreMediaIO
import IOKit.ps

/// The fan options added on 2026-12-03 (owner; DESIGN.md "Fan profiles (2.0)"):
///
/// - Auto: the profile follows the situation. Rules are checked in order and the first that fits wins: chosen apps
///   open, on the power adapter, on battery, otherwise. A new choice has to hold for `settle` seconds first, so
///   plugging in for a moment or opening an app briefly doesn't flip the fans back and forth.
/// - Quiet hours: between two times (and, if chosen, while the mic or camera is in use) the fans stay under a speed,
///   whatever the profile. The helper lifts the limit when the chip gets too hot.
/// - Get ahead of heat and Keep cool where you touch: Cool and Chill options, run by the helper.
enum FanSituations {
    /// What Auto can choose.
    enum Choice: String, Codable, CaseIterable, Sendable {
        case macOS, quiet, cool, chill

        var title: String {
            switch self {
            case .macOS: "macOS"
            case .quiet: "Quiet"
            case .cool: "Cool"
            case .chill: "Chill"
            }
        }
    }

    struct Rules: Codable, Equatable, Sendable {
        /// Bundle identifiers of the apps that count, and what they pick.
        var apps: [String] = ["com.apple.dt.Xcode", "com.apple.FinalCut", "com.valvesoftware.steam"]
        var appsChoice: Choice = .cool
        var adapter: Choice = .chill
        var battery: Choice = .quiet
        var otherwise: Choice = .macOS
    }

    struct QuietHours: Codable, Equatable, Sendable {
        var on = false
        /// Minutes after midnight.
        var from = 22 * 60
        var to = 8 * 60
        var micOrCamera = true
        var cap: Double = 3500
        /// Fan limit (owner, 2026-12-09): the limit holds all the time, not only between the hours. Optional so a
        /// setting saved before it still reads.
        var always: Bool?

        /// Whether the limit holds at `minute` (after midnight); the mic or camera is checked apart.
        func holds(minute: Int) -> Bool { on && (always == true || covers(minute: minute)) }

        /// Whether `minute` (after midnight) falls between `from` and `to`, across midnight too.
        func covers(minute: Int) -> Bool {
            from == to ? true : from < to ? (minute >= from && minute < to) : (minute >= from || minute < to)
        }
    }

    /// A new Auto choice waits this long before it's taken.
    static let settle: TimeInterval = 30
    /// How often the situation is checked.
    static let interval: TimeInterval = 5

    /// The first rule that fits, and why (for the page).
    /// `onAdapter` is nil on a Mac without a battery: "Otherwise" decides there.
    static func choose(_ rules: Rules, running: Set<String>, onAdapter: Bool?) -> (Choice, String) {
        if let app = rules.apps.first(where: running.contains) {
            return (rules.appsChoice, appName(app) + " is open")
        }
        switch onAdapter {
        case true?: return (rules.adapter, "On the power adapter")
        case false?: return (rules.battery, "On battery")
        case nil: return (rules.otherwise, "No app from the list is open")
        }
    }

    static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// Whether the Mac runs from the power adapter; nil when it has no battery.
    static var onAdapter: Bool? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            return (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        }
        return nil
    }

    // MARK: Mic and camera

    /// Whether any app is using a microphone or a camera now.
    static var micOrCameraInUse: Bool { micInUse || cameraInUse }

    private static var micInUse: Bool {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return false }
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr else { return false }
        return running != 0
    }

    private static var cameraInUse: Bool {
        var address = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        var size = UInt32(0)
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0 else { return false }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used = UInt32(0)
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, size, &used, &devices) == noErr
        else { return false }
        address.mSelector = CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere)
        return devices.contains { device in
            var running = UInt32(0)
            var got = UInt32(0)
            return CMIOObjectGetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &got, &running) == noErr
                && running != 0
        }
    }
}

// MARK: - FanProfiles

extension FanProfiles {
    private static let autoKey = "fanProfileAuto"
    private static let rulesKey = "fanProfileAutoRules"
    private static let quietHoursKey = "fanQuietHours"
    private static let preCoolKey = "fanPreCool"
    private static let comfortKey = "fanComfort"
    static let noiseKey = "fanNoiseInMenuBar"

    /// Reads the options kept from last time.
    func loadExtras() {
        let d = UserDefaults.standard
        auto = d.bool(forKey: Self.autoKey)
        if let data = d.data(forKey: Self.rulesKey), let r = try? JSONDecoder().decode(FanSituations.Rules.self, from: data) {
            autoRules = r
        }
        if let data = d.data(forKey: Self.quietHoursKey),
           let q = try? JSONDecoder().decode(FanSituations.QuietHours.self, from: data) {
            quietHours = q
        }
        preCool = d.bool(forKey: Self.preCoolKey)
        comfort = d.bool(forKey: Self.comfortKey)
        noiseInMenuBar = d.bool(forKey: Self.noiseKey)
    }

    func saveExtras() {
        let d = UserDefaults.standard
        d.set(auto, forKey: Self.autoKey)
        d.set(try? JSONEncoder().encode(autoRules), forKey: Self.rulesKey)
        d.set(try? JSONEncoder().encode(quietHours), forKey: Self.quietHoursKey)
        d.set(preCool, forKey: Self.preCoolKey)
        d.set(comfort, forKey: Self.comfortKey)
        d.set(noiseInMenuBar, forKey: Self.noiseKey)
    }

    /// Checks the situation every few seconds: Auto's choice and quiet hours.
    func startWatching() {
        watch?.invalidate()
        let t = Timer(timeInterval: FanSituations.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        watch = t
        // After the launch has picked the last profile up again.
        Task { @MainActor [weak self] in self?.tick() }
    }

    // MARK: Choosing

    /// Auto picked on the page: the situation decides from now on, at once.
    func selectAuto() {
        guard !auto else { return }
        auto = true
        applied = nil
        pending = nil
        saveExtras()
        tick(now: true)
    }

    func setAutoRules(_ rules: FanSituations.Rules) {
        guard rules != autoRules else { return }
        autoRules = rules
        saveExtras()
        if auto { tick(now: true) }
    }

    func setQuietHours(_ q: FanSituations.QuietHours) {
        guard q != quietHours else { return }
        quietHours = q
        saveExtras()
        tick()
    }

    func setPreCool(_ on: Bool) { preCool = on; saveExtras(); sendOptions() }
    func setComfort(_ on: Bool) { comfort = on; saveExtras(); sendOptions() }
    func setNoiseInMenuBar(_ on: Bool) { noiseInMenuBar = on; saveExtras() }

    // MARK: Checking

    /// `now`: take Auto's choice without waiting (just chosen, or its rules changed).
    func tick(now: Bool = false) {
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        let q = quietHours
        let quiet = q.holds(minute: minute) || (q.on && q.always != true && q.micOrCamera && FanSituations.micOrCameraInUse)
        if quiet != quietNow { quietNow = quiet }
        sendOptions()
        guard auto else { return }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let (choice, reason) = FanSituations.choose(autoRules, running: running, onAdapter: FanSituations.onAdapter)
        appliedReason = reason
        guard choice != applied else { pending = nil; return }
        if !now && applied != nil {
            if pending?.choice != choice { pending = (choice, Date()); return }
            guard let since = pending?.since, Date().timeIntervalSince(since) >= FanSituations.settle else { return }
        }
        pending = nil
        applied = choice
        take(choice)
    }

    private func take(_ choice: FanSituations.Choice) {
        switch choice {
        case .macOS: apply(.automatic)
        case .quiet: apply(.quiet)
        case .cool, .chill:
            let wantChill = choice == .chill
            // Cool's own setting follows Auto's pick, without ending Auto.
            if chill != wantChill {
                chill = wantChill
                save()
                if profile == .cool && canUseHelper { FanControl.shared.setCool(chill: wantChill) }
            }
            // Cool needs the fan helper: without it, Auto leaves the fans to macOS.
            apply(canUseHelper ? .cool : .automatic)
        }
    }

    /// The options the helper runs on top of the profile.
    func sendOptions() {
        let cap = quietNow ? quietHours.cap : 0
        FanControl.shared.setOptions(cap: cap, preCool: preCool, comfort: comfort)
    }
}
