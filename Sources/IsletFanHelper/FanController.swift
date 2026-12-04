import Foundation
import os

/// Holds the fans at a speed and always gives them back. Everything runs on one serial queue.
///
/// Taking over (RESEARCH.md "Mac Stats", spike results): `Ftst` = 1 (the test unlock), then each fan's mode `F<n>Md` = 1,
/// which the SMC refuses for about 6 s after the unlock, then the target `F<n>Tg`. A fan already in mode 1 is left as
/// it is: the SMC refuses to write a mode a fan already has. Giving back (`giveBack`): each fan's mode to 0 while the
/// unlock is still on, then `Ftst` = 0 (RESEARCH.md "Fans stuck in mode 1", 2026-12-03).
///
/// It gives the fans back when the app goes away or stops checking in, when the CPU gets hot, before sleep, on SIGTERM,
/// and once when it starts, in case a crash left them held.
///
/// Cool (2.0): the helper follows a curve from the CPU temperature (`FanCurve`). Cool takes the fans only once the CPU
/// reaches the curve's start and gives them back to macOS (which stops them) once it has cooled below the release point
/// for a while; Chill holds them all along, never below their minimum. Through all of that the mode stays `cool`. At the hand-back temperature it holds them at
/// full speed rather than giving them back, since that's already the most cooling there is.
final class FanController {
    /// `capped`: quiet hours, while macOS has the fans (Automatic, Quiet): the helper holds them at the limit only while
    /// macOS would run them faster, and gives them back when that passes.
    enum Mode: String { case automatic, manual, full, cool, capped }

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
    /// When the app last checked in. Behind a lock and set straight from the XPC thread, not the queue: a takeover holds
    /// the queue for up to 20 s, and a check-in waiting behind it would make the app look gone (seen 2026-12-03: "Dynamic
    /// Peninsula stopped answering" right after a takeover that took long).
    private let heardLock = NSLock()
    private var _lastHeard = Date()
    private var lastHeard: Date {
        get { heardLock.withLock { _lastHeard } }
        set { heardLock.withLock { _lastHeard = newValue } }
    }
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
    /// The helper's own executable as it was when it started, and where to look for it again (owner, 2026-12-03). An
    /// update moves a new app over /Applications/Dynamic Peninsula.app, so this path then names a different file; the
    /// helper in memory is old code, and quits at the next check instead of waiting out the idle minute.
    private let executablePath = Bundle.main.executablePath.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
    private lazy var startedAs = executablePath.flatMap(ExecutableIdentity.read)
    private let log = Logger(subsystem: "com.marcogad.islet.fanhelper", category: "update")
    /// Cool: whether the helper holds the fans now (false while macOS has them, below the curve's start).
    private var engaged = false
    /// Cool: since when the CPU has been at or below the release point while engaged.
    private var coolSince: Date?
    /// Cool's curve: `.cool` or `.chill`.
    private var curve = FanCurve.cool
    /// The options on top of the profile (`FanOptions`).
    private var cap: Double = 0
    private var preCool = false
    private var comfort = false
    private let palmKeys: [String]
    private let bottomKeys: [String]
    /// The chip's load (0...1) over the last check, and since when it has been busy (`FanPreCool`).
    private var load: Double?
    private var busySince: Date?
    private var lastTicks: [UInt32]?
    /// Quiet hours while macOS has the fans: the chip's reading when the limit took them, how many checks in a row
    /// macOS has run them over the limit, and a pause after the limit lifted for heat.
    private var cappedAt: Double?
    private var overCap = 0
    private var capPausedUntil = Date.distantPast
    /// The limit is holding a fan below what the curve or macOS would want.
    private var capping = false

    init?() {
        guard let smc = SMC() else { return nil }
        self.smc = smc
        fans = Int(smc.number("FNum") ?? 0)
        let all = smc.allKeys()
        cpuKeys = all.filter { $0.hasPrefix("Tp") || $0.hasPrefix("Te") }
        gpuKeys = all.filter { $0.hasPrefix("Tg") }
        zoneKeys = FanZone.all.map { z in all.filter { k in z.prefixes.contains { k.hasPrefix($0) } } }
        palmKeys = FanComfort.palmKeys.filter(all.contains)
        bottomKeys = FanComfort.bottomKeys.filter(all.contains)
    }

    func start() {
        _ = startedAs   // read before anything can replace the file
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
            if let load, busySince != nil { d[FanHelperStatus.load] = load }
        }
        d[FanHelperStatus.capped] = capping || mode == .capped
        return d as NSDictionary
    }

    /// Safe from any thread.
    func heard() { lastHeard = Date() }

    /// The options on top of the profile; they come with every heartbeat.
    func setOptions(cap newCap: Double, preCool newPreCool: Bool, comfort newComfort: Bool) {
        lastHeard = Date()
        let changed = newCap != cap || newPreCool != preCool || newComfort != comfort
        cap = max(newCap, 0)
        preCool = newPreCool
        comfort = newComfort
        guard changed else { return }
        if mode == .capped && cap == 0 { handBack(nil) }
        if mode == .cool && engaged { followCurve() }
        if mode == .manual { apply() }
    }

    /// The limit for a fan, when quiet hours hold one and it isn't too hot for it.
    private func limit(lo: Double, hi: Double) -> Double? {
        guard cap > 0, (cpuAverage() ?? 0) < FanHelperInfo.handBackCelsius else { return nil }
        return min(max(cap, lo), hi)
    }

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
        if mode == .manual || mode == .full || mode == .capped || (mode == .cool && engaged) {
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
            guard smc.write("Ftst", [1]) else { return .failed(fans == 1 ? "The fan can't be changed." : "The fans can't be changed.") }
            unlocked = true
        }
        // The mode is refused for a few seconds after the unlock (about 6 s on an M4 Pro), longer right after the
        // fans were given back.
        var taken = false
        for _ in 0..<40 where !taken {
            if overtaken(request) { return .overtaken }
            taken = (0..<fans).allSatisfy { smc.number("F\($0)Md") == 1 || smc.write("F\($0)Md", [1]) }
            if !taken { Thread.sleep(forTimeInterval: 0.5) }
        }
        guard taken else {
            handBack(nil, force: true)
            return .failed(fans == 1 ? "macOS didn't hand over the fan. Try again in a few seconds." : "macOS didn't hand over the fans. Try again in a few seconds.")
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
        var capped = false
        defer { capping = capped }
        for i in 0..<fans {
            let lo = smc.number("F\(i)Mn") ?? 0, hi = smc.number("F\(i)Mx") ?? 0
            var wanted = (cpuAverage() ?? 0) >= FanHelperInfo.handBackCelsius ? hi : (curve.target(celsius: t, min: lo, max: hi) ?? lo)
            if let l = limit(lo: lo, hi: hi), wanted > l { wanted = l; capped = true }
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
        let surfaces = comfort && !(palmKeys.isEmpty && bottomKeys.isEmpty)
        if surfaces {
            // Comfort: the surfaces you touch set the pace; the chip only once it nears its own limits.
            for (zone, keys) in [(FanZone.palmRest, palmKeys), (FanZone.bottomCase, bottomKeys)] {
                let xs = keys.compactMap { smc.number($0) }.filter { $0 >= 10 && $0 < 80 }
                if let t = xs.max() { parts.append((curve.equivalent(t, of: zone), zone.name, t)) }
            }
            if let chip = hottest() { parts.append((curve.equivalent(chip, of: .chipSafety), "Chip", chip)) }
        } else if let chip = hottest() {
            parts.append((chip, "Chip", chip))
        }
        if preCool, let load, busySince.map({ Date().timeIntervalSince($0) >= FanPreCool.seconds }) == true,
           let busy = FanPreCool.reading(load: load, curve: curve) {
            parts.append((busy, "Busy", load * 100))
        }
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
        if engaged || unlocked { giveBack() }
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
        var capped = false
        defer { capping = capped }
        for i in 0..<fans {
            let lo = smc.number("F\(i)Mn") ?? 0, hi = smc.number("F\(i)Mx") ?? 0
            let wanted = rpm.isFinite ? rpm : lo
            var value = mode == .full ? hi : min(max(wanted, lo), hi)
            if let l = limit(lo: lo, hi: hi), value > l { value = l; capped = true }
            ok = smc.writeFloat("F\(i)Tg", value) && ok
        }
        return ok
    }

    /// Gives the fans back to macOS. `reason` says why when the helper did it on its own.
    func handBack(_ reason: String?, force: Bool = false) {
        guard mode != .automatic || unlocked || force else { return }
        giveBack()
        unlocked = false
        engaged = false
        coolSince = nil
        cappedAt = nil
        overCap = 0
        capping = false
        if mode != .automatic, let reason { self.reason = reason }
        mode = .automatic
        rpm = 0
    }

    /// Hands the fans to the SMC's own control (RESEARCH.md "Fans stuck in mode 1"; probes on the M4 Pro, macOS 27.2.1,
    /// 2026-12-03). With the unlock still on, each fan in mode 1 goes to mode 0, then `Ftst` = 0. The SMC refuses a mode
    /// change while a fan's target is 0, so such a target is raised to the fan's minimum first. The old way (targets to 0,
    /// then `Ftst` = 0) left the modes at 1 with the fans stopped: nothing ran them, and every later takeover was refused.
    /// Also frees fans found stuck like that (the helper does this when it starts).
    private func giveBack() {
        let held = (0..<max(fans, 0)).filter { smc.number("F\($0)Md") == 1 }
        if !held.isEmpty {
            if smc.number("Ftst") != 1 { smc.write("Ftst", [1]) }
            for i in held where (smc.number("F\(i)Tg") ?? 0) < 1 {
                _ = smc.writeFloat("F\(i)Tg", smc.number("F\(i)Mn") ?? 1_000)
            }
            // Accepted at once from fans that were held; right after a fresh unlock it can take several seconds.
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline {
                let left = held.filter { smc.number("F\($0)Md") == 1 }
                if left.isEmpty { break }
                for i in left { smc.write("F\(i)Md", [0]) }
                if held.allSatisfy({ smc.number("F\($0)Md") != 1 }) { break }
                Thread.sleep(forTimeInterval: 0.5)
            }
        }
        smc.write("Ftst", [0])
    }

    /// Before sleep: the fans go back to macOS. Cool stays chosen and picks up again after the wake.
    func willSleep() {
        if mode == .cool { release(force: true) } else { handBack("The Mac went to sleep") }
    }

    /// After a wake the app hasn't had a chance to check in yet: don't count the sleep against it.
    func didWake() { lastHeard = Date() }

    private func check() {
        // Checked every tick (2 s), connected or not. The new app reconnects and launchd starts the new helper.
        if let executablePath, ExecutableIdentity.replaced(started: startedAs, now: ExecutableIdentity.read(executablePath)) {
            handBack(fans == 1 ? "Dynamic Peninsula was updated, so macOS took the fan back"
                               : "Dynamic Peninsula was updated, so macOS took the fans back")
            log.notice("Dynamic Peninsula was updated (\(executablePath, privacy: .public) changed): fans handed back, exiting")
            exit(0)
        }
        measureLoad()
        if mode == .capped {
            checkCapped()
        } else if mode == .automatic, cap > 0, connections > 0, Date() > capPausedUntil {
            // Quiet hours while macOS has the fans: step in only once macOS runs them over the limit for a while.
            let over = (0..<fans).contains { (smc.number("F\($0)Ac") ?? 0) > cap + 150 }
            overCap = over ? overCap + 1 : 0
            if overCap >= 2, Date().timeIntervalSince(lastHeard) <= FanHelperInfo.heartbeatTimeout {
                overCap = 0
                if case .taken = takeOver(request: currentRequest()), mode == .automatic, cap > 0 {
                    mode = .capped
                    cappedAt = hottest()
                    holdAtCap()
                }
            }
        } else if mode == .cool {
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
                handBack(fans == 1 ? "The Mac got hot, so macOS took the fan back" : "The Mac got hot, so macOS took the fans back")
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

    /// Quiet hours, holding the fans for macOS: at the limit until the chip has cooled off a little from when the
    /// limit stepped in (macOS would slow them by then), or straight back when it gets too hot.
    private func checkCapped() {
        if Date().timeIntervalSince(lastHeard) > FanHelperInfo.heartbeatTimeout {
            handBack(nil)
        } else if cap == 0 {
            handBack(nil)
        } else if let t = cpuAverage(), t >= FanHelperInfo.handBackCelsius {
            handBack(nil)
            // Let macOS cool it properly before limiting again.
            capPausedUntil = Date().addingTimeInterval(120)
        } else if let start = cappedAt, let now = hottest(), now <= start - 6 {
            handBack(nil)
        } else {
            if (0..<fans).contains(where: { smc.number("F\($0)Md") != 1 }) {
                for i in 0..<fans { smc.write("F\(i)Md", [1]) }
            }
            holdAtCap()
        }
    }

    private func holdAtCap() {
        for i in 0..<fans {
            let lo = smc.number("F\(i)Mn") ?? 0, hi = smc.number("F\(i)Mx") ?? 0
            let value = min(max(cap, lo), hi)
            if smc.number("F\(i)Tg") != value { _ = smc.writeFloat("F\(i)Tg", value) }
        }
        rpm = smc.number("F0Tg") ?? 0
    }

    /// The chip's load since the last check, from the kernel's tick counts; and since when it has been busy.
    private func measureLoad() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard ok == KERN_SUCCESS else { load = nil; return }
        let t = info.cpu_ticks
        let ticks = [t.0, t.1, t.2, t.3] // user, system, idle, nice
        defer { lastTicks = ticks }
        guard let last = lastTicks else { return }
        let d = zip(ticks, last).map { Double($0 &- $1) }
        let total = d.reduce(0, +)
        guard total > 0 else { return }
        let l = (d[0] + d[1] + d[3]) / total
        load = l
        if l >= FanPreCool.busy { if busySince == nil { busySince = Date() } } else { busySince = nil }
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
