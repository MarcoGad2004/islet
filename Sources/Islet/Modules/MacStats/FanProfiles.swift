import Foundation
import Observation

/// Fan profiles (DESIGN.md "Fan profiles (2.0)", owner 2026-12-02): Automatic, Quiet, Cool and Manual on the
/// Temperature & Fans page. Two levers the app already has, combined:
///
/// - Quiet: Low Power Mode on every power source (`PowerModeController`), the fans left to macOS. Less power means
///   less heat, so they rarely start. Never forces the fans off.
/// - Cool: the fan helper's curve (`FanControl.setCool`, `FanCurve`), Energy Mode untouched, with a Cool | Chill choice
///   (Chill: the fans never stop and ramp sooner) and an optional "Also use High Power" switch (off by default; only on
///   Macs with High Power).
/// - Manual: one speed for both fans (`FanControl.setManual`); its far end is full speed.
///
/// Whatever a profile changed in Energy Mode is put back when another profile is chosen and when the app quits.
/// Changing Energy Mode by hand ends Quiet (or Cool's High Power), and the person's choice stands. Quiet and Cool are
/// remembered and picked up again at the next launch; Manual isn't.
@MainActor @Observable
final class FanProfiles {
    static let shared = FanProfiles()

    enum Profile: String, CaseIterable {
        case automatic, quiet, cool, manual

        var title: String {
            switch self {
            case .automatic: "macOS"
            case .quiet: "Quiet"
            case .cool: "Cool"
            case .manual: "Manual"
            }
        }

        /// Cool and Manual need the fan helper; Automatic and Quiet don't.
        var needsHelper: Bool { self == .cool || self == .manual }
    }

    private(set) var profile: Profile = .automatic
    /// Cool's "Also use High Power".
    private(set) var highPower = false
    /// Cool's stronger curve, Chill (owner, 2026-12-02).
    var chill = false
    /// Energy Mode is being changed.
    private(set) var busy = false
    /// A problem with Energy Mode (the fans' own problems are `FanControl.note`).
    private(set) var note: String?
    /// High Power took on the power adapter only.
    private(set) var highPowerAdapterOnly = false

    // MARK: 2.0 options (owner, 2026-12-03; FanSituations.swift)

    /// Auto: the profile follows the situation (`FanSituations`).
    var auto = false
    var autoRules = FanSituations.Rules()
    /// What Auto last chose, why, and since when a different choice has been waiting (so it doesn't flip-flop).
    var applied: FanSituations.Choice?
    var appliedReason: String?
    @ObservationIgnored var pending: (choice: FanSituations.Choice, since: Date)?
    /// Quiet hours.
    var quietHours = FanSituations.QuietHours()
    /// Quiet hours are on now.
    var quietNow = false
    /// Cool and Chill: Get ahead of heat; Keep cool where you touch.
    var preCool = false
    var comfort = false
    /// How loud, in the menu bar.
    var noiseInMenuBar = false
    @ObservationIgnored var watch: Timer?

    @ObservationIgnored private let fans = FanControl.shared
    @ObservationIgnored private let power = PowerModeController.shared
    /// Energy Mode on each power source before a profile changed it, to put back. Kept across launches, so a crash
    /// with Quiet on still knows what to go back to.
    private var saved: [String: PowerModeController.Mode]? {
        get {
            guard let d = UserDefaults.standard.dictionary(forKey: Self.savedKey) as? [String: Int] else { return nil }
            return d.compactMapValues(PowerModeController.Mode.init(rawValue:))
        }
        set { UserDefaults.standard.set(newValue?.mapValues(\.rawValue), forKey: Self.savedKey) }
    }
    @ObservationIgnored private var retry: Task<Void, Never>?
    /// Energy Mode changes run one after another, so a quick change of mind can't finish out of order.
    @ObservationIgnored private var energyTask: Task<Void, Never>?

    private static let profileKey = "fanProfile"
    private static let highPowerKey = "fanProfileHighPower"
    private static let chillKey = "fanProfileChill"
    private static let savedKey = "fanProfileSavedEnergyMode"

    init() {
        fans.onHandedBack = { [weak self] in self?.fansHandedBack() }
        fans.onHelperOutdated = { [weak self] in self?.helperOutdated() }
        power.onUserChange = { [weak self] _ in self?.energyChangedByHand() }
    }

    // MARK: - Choosing

    /// The profile chosen on the page. `manualRPM` is where Manual starts. Choosing one by hand ends Auto.
    func select(_ new: Profile, manualRPM: Double = 3000) {
        endAuto()
        apply(new, manualRPM: manualRPM)
    }

    /// Ends Auto and remembers that it's off, so it doesn't come back at the next launch (it used to: only the profile
    /// was saved, and Auto's own setting stayed on; owner, 2026-12-03).
    private func endAuto() {
        guard auto else { return }
        auto = false
        applied = nil
        pending = nil
        saveExtras()
    }

    func apply(_ new: Profile, manualRPM: Double = 3000) {
        let old = profile
        guard new != old else { return }
        let hadHighPower = old == .cool && highPower
        profile = new
        if new != .cool { highPower = false }
        note = nil
        highPowerAdapterOnly = false
        save()

        switch new {
        case .automatic, .quiet: if fans.mode != .automatic { fans.setAutomatic() }
        case .cool: if canUseHelper { fans.setCool(chill: chill) }
        case .manual: if canUseHelper { fans.setManual(rpm: manualRPM) }
        }
        if new == .quiet {
            queueEnergy { await self.setEnergy(.low) }
        } else if old == .quiet || hadHighPower {
            queueEnergy { await self.restoreEnergy() }
        }
    }

    /// Cool's "Also use High Power".
    func setHighPower(_ on: Bool) {
        guard profile == .cool, on != highPower else { return }
        highPower = on
        note = nil
        highPowerAdapterOnly = false
        save()
        queueEnergy { if on { await self.setEnergy(.high) } else { await self.restoreEnergy() } }
    }

    /// Cool's Cool | Chill.
    func setChill(_ on: Bool) {
        guard on != chill else { return }
        if profile == .cool { endAuto() }
        chill = on
        save()
        if profile == .cool && canUseHelper { fans.setCool(chill: on) }
    }

    /// Manual's slider let go.
    func setManual(rpm: Double) {
        guard profile == .manual else { return }
        fans.setManual(rpm: rpm)
    }

    /// The Stats panel's chip: "macOS", "Quiet", "Cool", "Chill", "Manual".
    var chipTitle: String {
        switch profile {
        case .automatic: "macOS"
        case .cool where chill: "Chill"
        default: profile.title
        }
    }

    /// Whether Cool and Manual can run now: "Let me control the fans" on and the helper allowed.
    var canUseHelper: Bool { FanControl.isEnabled && fans.helper == .ready }

    // MARK: - Keeping in step

    /// At launch: Quiet and Cool carry on from last time, without asking for anything.
    func resumeOnLaunch() {
        loadExtras()
        startWatching()
        profile = Profile(rawValue: UserDefaults.standard.string(forKey: Self.profileKey) ?? "") ?? .automatic
        highPower = profile == .cool && UserDefaults.standard.bool(forKey: Self.highPowerKey)
        chill = UserDefaults.standard.bool(forKey: Self.chillKey)
        guard profile != .automatic else { return }
        // Without the Energy Mode rule, picking it up again would ask for the password at launch: start Automatic.
        if (profile == .quiet || highPower) && !PowerModeController.ruleInstalled {
            profile = .automatic
            highPower = false
            save()
            return
        }
        if profile == .cool && canUseHelper { fans.setCool(chill: chill) }
        if profile == .quiet { queueEnergy { await self.setEnergy(.low) } }
        if highPower { queueEnergy { await self.setEnergy(.high) } }
    }

    /// When the page opens: the helper may have been allowed meanwhile, and Energy Mode changed in System Settings.
    func refresh() {
        fans.refresh()
        if profile == .cool && canUseHelper && fans.mode != .cool(chill: chill) && !fans.busy { fans.setCool(chill: chill) }
        guard profile == .quiet || highPower, !busy else { return }
        Task {
            let now = await PowerModeController.readSources()
            guard !busy, !now.isEmpty else { return }
            if profile == .quiet && now.values.contains(where: { $0 != .low }) { energyChangedByHand() }
            if profile == .cool && highPower && !now.values.contains(.high) { energyChangedByHand() }
        }
    }

    /// Fan control was turned off, or there's nowhere left to see the fans: back to macOS.
    func fansTakenAway() {
        if profile.needsHelper { select(.automatic) } else if fans.mode != .automatic { fans.setAutomatic() }
    }

    /// Quitting: the fans go back (the helper would do it anyway) and Energy Mode goes back to how it was, at once.
    /// The profile itself is remembered for the next launch.
    func prepareForQuit() {
        retry?.cancel()
        fans.setAutomatic()
        if let saved {
            PowerModeController.restoreNow(saved)
            self.saved = nil
        }
    }

    // MARK: - Energy Mode

    private func queueEnergy(_ op: @escaping @MainActor () async -> Void) {
        let previous = energyTask
        energyTask = Task { @MainActor in
            await previous?.value
            await op()
        }
    }

    private func setEnergy(_ m: PowerModeController.Mode) async {
        let current = await PowerModeController.readSources()
        guard !current.isEmpty else {
            note = "This Mac has no Energy Mode."
            undoEnergyProfile()
            return
        }
        // Keep the first "before": a profile switching to another one still goes back to how it was at the start.
        if saved == nil { saved = current }
        busy = true
        let done = await power.setForProfile(current.mapValues { _ in m })
        busy = false
        // Chosen something else meanwhile: put it back (that choice's own restore may have run before this finished).
        guard (m == .low && profile == .quiet) || (m == .high && profile == .cool && highPower) else {
            await restoreEnergy()
            return
        }
        if done.isEmpty {
            switch m {
            case .high: note = power.hasHighPower ? "High Power couldn't be turned on." : "This Mac doesn't have High Power."
            default: note = PowerModeController.ruleInstalled ? "Low Power couldn't be turned on."
                : "Not changed: Quiet needs your admin password once."
            }
            undoEnergyProfile()
            await restoreEnergy()
        } else if m == .high, current["-b"] != nil, !done.contains("-b") {
            highPowerAdapterOnly = true
        }
    }

    private func restoreEnergy() async {
        guard let saved else { return }
        busy = true
        _ = await power.setForProfile(saved)
        busy = false
        self.saved = nil
    }

    /// Energy Mode didn't take: Quiet becomes Automatic; Cool loses its High Power.
    private func undoEnergyProfile() {
        if profile == .quiet { profile = .automatic }
        highPower = false
        save()
    }

    /// Changed on the battery page or in System Settings: that choice stands, and the profile that set it ends.
    private func energyChangedByHand() {
        guard profile == .quiet || (profile == .cool && highPower) else { return }
        saved = nil
        if profile == .quiet { profile = .automatic } else { highPower = false }
        highPowerAdapterOnly = false
        save()
    }

    // MARK: - The fans

    /// The helper gave the fans back on its own (too hot for Manual, the helper stopped, the app went quiet).
    private func fansHandedBack() {
        guard profile.needsHelper else { return }
        let hadHighPower = highPower
        profile = .automatic
        highPower = false
        save()
        if hadHighPower { queueEnergy { await self.restoreEnergy() } }
    }

    /// An older helper from before an update is still running: try Cool again once it has quit.
    private func helperOutdated() {
        guard profile == .cool else { return }
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(FanControl.outdatedWait + 2))
            guard let self, !Task.isCancelled, self.profile == .cool, self.canUseHelper else { return }
            self.fans.setCool(chill: self.chill)
        }
    }

    func save() {
        let kept = profile == .quiet || profile == .cool
        UserDefaults.standard.set(kept ? profile.rawValue : nil, forKey: Self.profileKey)
        UserDefaults.standard.set(profile == .cool && highPower, forKey: Self.highPowerKey)
        UserDefaults.standard.set(chill, forKey: Self.chillKey)
    }
}
