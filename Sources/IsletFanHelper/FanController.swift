import Foundation

/// Holds the fans at a speed and always gives them back. Everything runs on one serial queue.
///
/// Taking over (RESEARCH.md "Mac Stats", spike results): `Ftst` = 1 (the test unlock), then each fan's mode `F<n>Md` = 1,
/// which the SMC refuses for about 6 s after the unlock, then the target `F<n>Tg`. Giving back: every target to 0 and
/// `Ftst` = 0; the SMC puts the modes back to automatic itself within a few seconds.
///
/// It gives the fans back when the app goes away or stops checking in, when the CPU gets hot, before sleep, on SIGTERM,
/// and once when it starts, in case a crash left them held.
///
/// Cool (2.0): the helper follows a curve from the CPU temperature (`FanCurve`). Cool takes the fans only once the CPU
/// reaches the curve's start and gives them back to macOS (which stops them) once it has cooled below the release point
/// for a while; Chill holds them all along, never below their minimum. Through all of that the mode stays `cool`. At the hand-back temperature it holds them at
/// full speed rather than giving them back, since that's already the most cooling there is.
final class FanController {
    enum Mode: String { case automatic, manual, full, cool }

    let queue = DispatchQueue(label: "com.marcogad.islet.fanhelper.smc")
    private let smc: SMC
    private let fans: Int
    private let cpuKeys: [String]
    /// The GPU's sensors: Cool follows the hottest of these and the CPU's (owner, 2026-12-02).
    private let gpuKeys: [String]
    /// Each other part's keys (`FanZone.all`).
    private let zoneKeys: [[String]]
    /// Cool: the smoothed reading the curve follows, and each fan's last target (for the ramps).
    private var smoothed: Double?
    private var lastTargets: [Int: Double] = [:]
    /// Cool: this moment's reading, which part gave it, and that part's own temperature (shown on the Fans page).
    private var raw: Double?
    private var driver: String?
    private var partCelsius: Double?
    private(set) var mode: Mode = .automatic
    private var rpm: Double = 0
    private var lastHeard = Date()
    private var reason: String?
    private var timer: DispatchSourceTimer?
    /// `Ftst` is 1 but the modes aren't taken yet: a request that took over was overtaken by a newer one.
    private var unlocked = false
    /// The newest request's number. Bumped as each request arrives, before it waits for the queue, so a takeover still
    /// waiting on the SMC can see it was overtaken (Automatic pressed while Manual was taking over) and stop.
    private let latestLock = NSLock()
    private var _latest = 0
    func arrived() -> Int { latestLock.withLock { _latest += 1; return _latest } }
    private func overtaken(_ request: Int) -> Bool { latestLock.withLock { _latest != request } }
    /// The newest request's number, for the helper's own takeovers: a request from the app arriving meanwhile wins.
    private func currentRequest() -> Int { latestLock.withLock { _latest } }
    /// Connections from the app that are open.
    var connections = 0 {
        didSet { if connections == 0 { idleSince = Date(); handBack("Dynamic Peninsula closed") } }
    }
    private var idleSince = Date()
    /// Cool: whether the helper holds the fans now (false while macOS has them, below the curve's start).
    private var engaged = false
    /// Cool: since when the CPU has been at or below the release point while engaged.
    private var coolSince: Date?
    /// Cool's curve: `.cool` or `.chill`.
    private var curve = FanCurve.cool

    init?() {
        guard let smc = SMC() else { return nil }
        self.smc = smc
        fans = Int(smc.number("FNum") ?? 0)
        let all = smc.allKeys()
        cpuKeys = all.filter { $0.hasPrefix("Tp") || $0.hasPrefix("Te") }
        gpuKeys = all.filter { $0.hasPrefix("Tg") }
        zoneKeys = FanZone.all.map { z in all.filter { k in z.prefixes.contains { k.hasPrefix($0) } } }
    }

    func start() {
        queue.sync { handBack(nil, force: true) }
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 2, repeating: 2)
        t.setEventHandler { [weak self] in self?.check() }
        t.resume()
        timer = t
    }

    func status() -> NSDictionary {
        var d: [String: Any] = [FanHelperStatus.mode: mode.rawValue, FanHelperStatus.rpm: rpm,
                                FanHelperStatus.version: FanHelperInfo.version]
        if let reason { d[FanHelperStatus.reason] = reason }
        if mode == .cool {
            if let smoothed { d[FanHelperStatus.reading] = smoothed }
            if let raw { d[FanHelperStatus.raw] = raw }
            if let driver { d[FanHelperStatus.driver] = driver }
            if let partCelsius { d[FanHelperStatus.partCelsius] = partCelsius }
            d[FanHelperStatus.engaged] = engaged
        }
        return d as NSDictionary
    }

    func heard() { lastHeard = Date() }

    /// Both fans at `target`, kept within each fan's range; `nil` is full speed. `request` is the number `arrived()`
    /// gave it: one overtaken by a newer request stops and leaves the fans to that one.
    func set(_ target: Double?, request: Int) -> (Bool, String?) {
        guard fans > 0 else { return (false, "This Mac has no fans.") }
        guard !overtaken(request) else { return (true, nil) }
        lastHeard = Date()
        reason = nil
        if mode == .cool && !engaged { mode = .automatic }
        if mode == .automatic {
            switch takeOver(request: request) {
            case .overtaken: return (true, nil)
            case .failed(let why): return (false, why)
            case .taken: break
            }
        }
        engaged = false
        coolSince = nil
        mode = target == nil ? .full : .manual
        rpm = target ?? (smc.number("F0Mx") ?? 0)
        return apply() ? (true, nil) : (false, "A fan didn't take the new speed.")
    }

    /// Cool: from now on the helper follows the curve. Takes the fans at once only if the CPU is already warm enough.
    func setCool(chill: Bool, request: Int) -> (Bool, String?) {
        guard fans > 0 else { return (false, "This Mac has no fans.") }
        guard !overtaken(request) else { return (true, nil) }
        lastHeard = Date()
        reason = nil
        curve = .of(chill: chill)
        smoothed = nil
        _ = sample()
        if mode == .manual || mode == .full || (mode == .cool && engaged) {
            // Held already: stay held and let the curve set the speed (the next check may give them back).
            mode = .cool
            engaged = true
            coolSince = nil
            followCurve()
            return (true, nil)
        }
        mode = .cool
        engaged = false
        coolSince = nil
        // Answer first and take the fans just after: the takeover waits several seconds for the SMC, and the app
        // shouldn't sit on that.
        if curve.release == nil || (smoothed ?? 0) >= curve.start {
            queue.async { [self] in
                guard !overtaken(request), mode == .cool, !engaged else { return }
                engage(request: request)
            }
        }
        return (true, nil)
    }

    private enum TakeOver { case taken, overtaken, failed(String) }

    /// `Ftst` = 1, then each fan's mode to manual once the SMC accepts it.
    private func takeOver(request: Int) -> TakeOver {
        // A takeover already started keeps its unlock: writing it again would start the SMC's wait over.
        if !unlocked {
            guard smc.write("Ftst", [1]) else { return .failed("The fans can't be changed.") }
            unlocked = true
        }
        // The mode is refused for a few seconds after the unlock (about 6 s on an M4 Pro), longer right after the
        // fans were given back.
        var taken = false
        for _ in 0..<40 where !taken {
            if overtaken(request) { return .overtaken }
            taken = (0..<fans).allSatisfy { smc.write("F\($0)Md", [1]) }
            if !taken { Thread.sleep(forTimeInterval: 0.5) }
        }
        guard taken else {
            handBack(nil, force: true)
            return .failed("macOS didn't hand over the fans. Try again in a few seconds.")
        }
        unlocked = false
        return .taken
    }

    /// Cool: takes the fans and sets them from the curve. A failed takeover leaves macOS with them; the next check
    /// tries again.
    private func engage(request: Int) {
        guard case .taken = takeOver(request: request) else {
            // `takeOver` may have handed back (mode automatic): Cool is still what was asked for.
            if !overtaken(request) { mode = .cool }
            engaged = false
            return
        }
        guard mode == .cool else { return }
        engaged = true
        coolSince = nil
        // Ramp from where the fans are now (stopped, or macOS's own speed) rather than jumping.
        lastTargets = Dictionary(uniqueKeysWithValues: (0..<fans).map { ($0, smc.number("F\($0)Ac") ?? 0) })
        followCurve()
    }

    /// Cool, engaged: each fan's target from the CPU temperature; full speed at or past the hand-back temperature.
    private func followCurve() {
        let t = smoothed ?? curve.start
        for i in 0..<fans {
            let lo = smc.number("F\(i)Mn") ?? 0, hi = smc.number("F\(i)Mx") ?? 0
            let wanted = (cpuAverage() ?? 0) >= FanHelperInfo.handBackCelsius ? hi : (curve.target(celsius: t, min: lo, max: hi) ?? lo)
            // Never below the minimum (the fan can't turn slower), and gliding towards the curve, not jumping.
            let next = min(max(FanCurve.ramp(from: lastTargets[i].map { max($0, lo) }, to: wanted), lo), hi)
            if lastTargets[i] != next || smc.number("F\(i)Tg") != next { _ = smc.writeFloat("F\(i)Tg", next) }
            lastTargets[i] = next
        }
        rpm = smc.number("F0Tg") ?? 0
    }

    /// Cool: takes a reading of every watched part, puts each on the curve's scale, keeps the one that needs cooling
    /// most, and smooths it (`FanCurve.smooth`). Once per check (every 2 s).
    @discardableResult
    private func sample() -> Double? {
        // (on the curve's scale, the part, its own temperature)
        var parts: [(Double, String, Double)] = []
        if let chip = hottest() { parts.append((chip, "Chip", chip)) }
        for (zone, keys) in zip(FanZone.all, zoneKeys) {
            let xs = keys.compactMap { smc.number($0) }.filter { $0 >= 10 && $0 < 130 }
            if let t = xs.max() { parts.append((curve.equivalent(t, of: zone), zone.name, t)) }
        }
        guard let top = parts.max(by: { $0.0 < $1.0 }) else { return smoothed }
        (raw, driver, partCelsius) = top
        smoothed = FanCurve.smooth(smoothed, top.0)
        return smoothed
    }

    /// Cool: gives the fans to macOS but stays in Cool, to take them again when the CPU warms up.
    func release(force: Bool = false) {
        guard mode == .cool, curve.release != nil || force else { return }
        if engaged || unlocked {
            for i in 0..<max(fans, 0) { _ = smc.writeFloat("F\(i)Tg", 0) }
            smc.write("Ftst", [0])
        }
        unlocked = false
        engaged = false
        coolSince = nil
        lastTargets = [:]
        rpm = 0
    }

    /// Writes each fan's target for the mode held now.
    @discardableResult
    private func apply() -> Bool {
        var ok = true
        for i in 0..<fans {
            let lo = smc.number("F\(i)Mn") ?? 0, hi = smc.number("F\(i)Mx") ?? 0
            let wanted = rpm.isFinite ? rpm : lo
            let value = mode == .full ? hi : min(max(wanted, lo), hi)
            ok = smc.writeFloat("F\(i)Tg", value) && ok
        }
        return ok
    }

    /// Gives the fans back to macOS. `reason` says why when the helper did it on its own.
    func handBack(_ reason: String?, force: Bool = false) {
        guard mode != .automatic || unlocked || force else { return }
        for i in 0..<max(fans, 0) { _ = smc.writeFloat("F\(i)Tg", 0) }
        smc.write("Ftst", [0])
        unlocked = false
        engaged = false
        coolSince = nil
        if mode != .automatic, let reason { self.reason = reason }
        mode = .automatic
        rpm = 0
    }

    /// Before sleep: the fans go back to macOS. Cool stays chosen and picks up again after the wake.
    func willSleep() {
        if mode == .cool { release(force: true) } else { handBack("The Mac went to sleep") }
    }

    /// After a wake the app hasn't had a chance to check in yet: don't count the sleep against it.
    func didWake() { lastHeard = Date() }

    private func check() {
        if mode == .cool {
            if Date().timeIntervalSince(lastHeard) > FanHelperInfo.heartbeatTimeout {
                handBack("Dynamic Peninsula stopped answering")
            } else if let t = sample() {
                if !engaged {
                    if curve.release == nil || t >= curve.start { engage(request: currentRequest()) }
                } else if let r = curve.release, t <= r {
                    if coolSince == nil { coolSince = Date() }
                    if let since = coolSince, Date().timeIntervalSince(since) >= FanHelperInfo.coolReleaseSeconds { release() }
                    else { followCurve() }
                } else {
                    coolSince = nil
                    // The SMC can still be putting a fan back to automatic from just before: take it again.
                    if (0..<fans).contains(where: { smc.number("F\($0)Md") != 1 }) {
                        for i in 0..<fans { smc.write("F\(i)Md", [1]) }
                    }
                    followCurve()
                }
            }
        } else if mode != .automatic {
            if Date().timeIntervalSince(lastHeard) > FanHelperInfo.heartbeatTimeout {
                handBack("Dynamic Peninsula stopped answering")
            } else if let t = cpuAverage(), t >= FanHelperInfo.handBackCelsius {
                handBack("The Mac got hot, so macOS took the fans back")
            } else if (0..<fans).contains(where: { smc.number("F\($0)Md") != 1 }) {
                // The SMC can still be putting a fan back to automatic from just before: take it again.
                for i in 0..<fans { smc.write("F\(i)Md", [1]) }
                apply()
            }
        } else if connections == 0, Date().timeIntervalSince(idleSince) > 60 {
            // Nothing to do: launchd starts it again when the app next connects.
            exit(0)
        }
    }

    /// Cool's reading: the CPU and GPU hot spots (`FanCurve.reading`), as macOS reacts to those rather than the average.
    private func hottest() -> Double? {
        FanCurve.reading((cpuKeys + gpuKeys).compactMap { smc.number($0) })
    }

    private func cpuAverage() -> Double? {
        let xs = cpuKeys.compactMap { smc.number($0) }.filter { $0 >= 10 && $0 < 130 }
        return xs.isEmpty ? nil : xs.reduce(0, +) / Double(xs.count)
    }
}
