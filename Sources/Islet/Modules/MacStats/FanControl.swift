import Foundation
import Observation
import OSLog
import ServiceManagement

/// Fan control (DESIGN.md "Mac Stats (1.7)", Fans page; "Fan profiles (2.0)"): installs the root fan helper with
/// `SMAppService`, asks it for Automatic, a speed, Full Speed or the Cool curve, and checks in while it holds the fans, so the helper gives them back as soon
/// as the app goes away (RESEARCH.md "Mac Stats").
@MainActor @Observable
final class FanControl {
    static let shared = FanControl()
    private static let log = Logger(subsystem: "com.marcogad.islet", category: "fans")

    /// Settings > Mac Stats > "Let me control the fans".
    static let enabledKey = "macStatsFanControl"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    enum Helper: Equatable {
        case notInstalled
        /// Registered; waiting for the switch in System Settings > General > Login Items.
        case needsApproval
        case ready
        case failed(String)
    }

    enum Mode: Equatable {
        case automatic
        case manual(rpm: Double)
        case full
        /// The Cool profile's curve (`FanCurve`), run by the helper; `chill` for the stronger one.
        case cool(chill: Bool)
    }

    private(set) var helper: Helper = .notInstalled
    private(set) var mode: Mode = .automatic
    /// Taking the fans over takes a few seconds the first time.
    private(set) var busy = false
    /// What went wrong last, or why the helper gave the fans back on its own.
    private(set) var note: String?
    /// Cool: what the helper sees and decided, read with each check-in (every 3 s), for the Fans page.
    private(set) var cool: CoolStatus?

    struct CoolStatus: Equatable {
        var smoothed: Double
        var raw: Double?
        var driver: String?
        var partCelsius: Double?
        var engaged: Bool
        var targetRPM: Double
        /// The chip's load (0...1) when it's getting busy and Get ahead of heat is on.
        var load: Double? = nil
    }

    /// Quiet hours' limit is holding the fans down now.
    private(set) var capped = false
    /// The options on top of the profile (`FanOptions`), sent with every heartbeat.
    @ObservationIgnored private var options = (cap: 0.0, preCool: false, comfort: false)

    /// Sets the options on top of the profile. A limit keeps the app checking in even while macOS has the fans,
    /// since the helper may step in.
    func setOptions(cap: Double, preCool: Bool, comfort: Bool) {
        let new = (cap: cap, preCool: preCool, comfort: comfort)
        let changed = new != options
        options = new
        if cap <= 0 { capped = false }
        guard helper == .ready, FanControl.isEnabled else { return }
        if cap > 0 || mode != .automatic {
            // The heartbeat carries the options from here on.
            if changed { sendOptions() }
            startHeartbeat()
        } else if changed, connection != nil {
            // Nothing held and no limit: tell a connected helper, but don't connect just for this.
            sendOptions()
            stopHeartbeat()
        }
    }

    private var optionsDictionary: NSDictionary {
        [FanOptions.cap: options.cap, FanOptions.preCool: options.preCool, FanOptions.comfort: options.comfort]
    }

    /// Only to a helper known to be this version's: an older one doesn't know the call.
    private func sendOptions() {
        guard helperVersionChecked, let proxy = proxy() else { return }
        proxy.setOptions(optionsDictionary)
    }

    @ObservationIgnored private var connection: NSXPCConnection?
    /// Counts requests, so an older one's late answer can't undo a newer choice.
    @ObservationIgnored private var request = 0
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    /// Whether the running helper is this version's (checked once per connection).
    @ObservationIgnored private var helperVersionChecked = false
    /// An older helper turned a request down: no connecting until then, so it can reach its minute with none and quit.
    @ObservationIgnored private var outdatedUntil: Date?
    static let outdatedWait: TimeInterval = 70
    static let outdatedNote = "The fan helper from the last build is still running. It quits by itself within a minute, and Cool starts then."
    /// The helper is registered but never answers: launchd can't start it (seen 2026-12-02 on the M4 Pro: a
    /// registration left over from an older copy of the app, "Could not find and/or execute program"). Only
    /// registering it again fixes that.
    static let brokenNote = "The fan helper isn't starting. Reinstall it to fix this."
    private static let brokenKey = "fanHelperBroken"
    /// Kept across launches: macOS still calls the helper allowed, so only this says it isn't working.
    private var broken: Bool {
        get { UserDefaults.standard.bool(forKey: Self.brokenKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.brokenKey) }
    }
    /// A request is out and nothing has come back yet.
    @ObservationIgnored private var awaitingReply = false
    /// The request waiting on that check.
    @ObservationIgnored private var pendingSend: ((FanHelperProtocol, @escaping (Bool, String?) -> Void) -> Void)?
    /// Told when an older helper turned a request down, so a profile can try again once it has quit.
    @ObservationIgnored var onHelperOutdated: (() -> Void)?
    /// Told when the helper gave the fans back on its own (hot, asleep, the helper stopped), so the profile follows.
    @ObservationIgnored var onHandedBack: (() -> Void)?
    @ObservationIgnored private let service = SMAppService.daemon(plistName: FanHelperInfo.plistName)

    init() {
        refresh()
        repairIfBroken()
    }

    /// A helper found not starting last time is registered again at launch, once per build, so nobody has to find
    /// Reinstall: macOS then asks for it to be allowed in Login Items.
    private func repairIfBroken() {
        let key = "fanHelperRepairedBuild"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        guard FanControl.isEnabled, broken, UserDefaults.standard.string(forKey: key) != build else { return }
        UserDefaults.standard.set(build, forKey: key)
        Self.log.info("re-registering the fan helper at launch (build \(build))")
        install()
    }

    /// Re-reads the helper's registration (it can change in System Settings at any time).
    func refresh() {
        switch service.status {
        case .enabled: helper = broken ? .failed(Self.brokenNote) : .ready
        case .requiresApproval: helper = .needsApproval
        case .notRegistered, .notFound: helper = .notInstalled
        @unknown default: helper = .notInstalled
        }
        if helper != .ready { dropConnection() }
    }

    /// Registers the helper. macOS then asks for it to be allowed in Login Items, which takes the admin password.
    func install() {
        // A registration that doesn't work is taken away first, so launchd forgets where it looked for the helper.
        guard !broken && service.status != .enabled else {
            dropConnection()
            Task {
                try? await service.unregister()
                broken = false
                register()
            }
            return
        }
        register()
    }

    private func register() {
        do {
            try service.register()
        } catch {
            // Already registered but not yet allowed comes back as an error too.
            if service.status != .requiresApproval { helper = .failed(error.localizedDescription) }
        }
        refresh()
        if helper == .needsApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    /// No answer came before the connection dropped or the wait ran out: the helper isn't running.
    private func helperNotAnswering() {
        guard awaitingReply else { return }
        awaitingReply = false
        Self.log.error("the fan helper isn't answering")
        broken = true
        helper = .failed(Self.brokenNote)
        busy = false
        // The profile stays chosen, so its page shows what's wrong and the Reinstall button.
        mode = .automatic
        stopHeartbeat(force: true)
        connection?.invalidate()
        connection = nil
    }

    func openLoginItems() { SMAppService.openSystemSettingsLoginItems() }

    /// Gives the fans back first, then removes the helper.
    func remove() {
        setAutomatic { [weak self] in
            guard let self else { return }
            self.dropConnection()
            try? self.service.unregister()
            self.refresh()
        }
    }

    // MARK: - Fans

    func setAutomatic(then done: (() -> Void)? = nil) {
        request += 1
        stopHeartbeat()
        mode = .automatic
        cool = nil
        busy = false
        note = nil
        // Nothing to give back to an older helper that never took them (and connecting would keep it running).
        if let until = outdatedUntil, Date() < until { done?(); return }
        guard let proxy = proxy() else { done?(); return }
        // XPC answers on its own queue: the reply must not inherit the main actor.
        nonisolated(unsafe) let done = done
        proxy.setAutomatic { @Sendable _ in Task { @MainActor in done?() } }
    }

    /// Both fans at `rpm`. A change while already manual is quick; the first takes a few seconds.
    func setManual(rpm: Double) {
        mode = .manual(rpm: rpm)
        send { proxy, reply in proxy.setSpeed(rpm, reply: reply) }
    }

    func setFull() {
        mode = .full
        send { proxy, reply in proxy.setFullSpeed(reply: reply) }
    }

    /// The Cool profile. Quick: the helper takes the fans itself once the CPU is warm enough.
    func setCool(chill: Bool) {
        mode = .cool(chill: chill)
        send { proxy, reply in proxy.setCool(chill, reply: reply) }
    }

    private func send(_ call: @escaping (FanHelperProtocol, @escaping (Bool, String?) -> Void) -> Void) {
        // Any connection now would keep the old helper alive, and it only quits after a minute with none.
        if let until = outdatedUntil, Date() < until {
            request += 1
            mode = .automatic
            busy = false
            note = Self.outdatedNote
            return
        }
        outdatedUntil = nil
        guard let proxy = proxy() else { mode = .automatic; return }
        request += 1
        let sent = request
        busy = true
        note = nil
        Self.log.info("request \(sent) for \(String(describing: self.mode)), helper checked: \(self.helperVersionChecked)")
        // Never left waiting: an answer that doesn't come (a stuck takeover, a lost reply) frees the page after 30 s.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard let self, sent == self.request, self.busy else { return }
            Self.log.error("request \(sent) got no answer in 30 s")
            self.busy = false
            if self.awaitingReply { self.helperNotAnswering() } else { self.note = "The fan helper didn't answer. Try again." }
        }
        // An older helper still running from before an update doesn't know the newer calls: let it go (it quits a
        // minute after its last connection) and say so, rather than sending it something it can't answer.
        guard helperVersionChecked else {
            pendingSend = call
            awaitingReply = true
            proxy.status { @Sendable [weak self] status in
                let version = status[FanHelperStatus.version] as? Int ?? 0
                Task { @MainActor [weak self] in
                    Self.log.info("helper version \(version) (request \(sent))")
                    self?.awaitingReply = false
                    self?.broken = false
                    guard let self, sent == self.request else { return }
                    let call = self.pendingSend
                    self.pendingSend = nil
                    if version >= FanHelperInfo.version, let call {
                        self.helperVersionChecked = true
                        self.request -= 1
                        self.send(call)
                    } else {
                        self.busy = false
                        self.mode = .automatic
                        self.connection?.invalidate()
                        self.connection = nil
                        self.note = Self.outdatedNote
                        self.outdatedUntil = Date().addingTimeInterval(Self.outdatedWait)
                        self.onHelperOutdated?()
                    }
                }
            }
            return
        }
        startHeartbeat()
        awaitingReply = true
        call(proxy) { @Sendable [weak self] ok, message in
            Task { @MainActor [weak self] in
                // Only the newest request's answer counts: one pressed over says nothing about the fans now.
                Self.log.info("request \(sent) answered: \(ok) \(message ?? "")")
                self?.awaitingReply = false
                guard let self, sent == self.request else { return }
                self.busy = false
                if !ok {
                    self.note = message ?? (MacStats.shared.oneFan ? "The fan couldn't be changed." : "The fans couldn't be changed.")
                    self.mode = .automatic
                    self.stopHeartbeat()
                }
            }
        }
    }

    /// Checks in while the helper holds the fans, and notices when it gave them back on its own (the Mac got hot).
    private func startHeartbeat() {
        guard heartbeat == nil else { return }
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(FanHelperInfo.heartbeatInterval))
                guard let self, !Task.isCancelled, let proxy = self.proxy() else { return }
                if self.helperVersionChecked { proxy.setOptions(self.optionsDictionary) }
                proxy.heartbeat()
                let asked = self.request
                proxy.status { @Sendable [weak self] status in
                    let helperMode = status[FanHelperStatus.mode] as? String
                    let reason = status[FanHelperStatus.reason] as? String
                    let version = status[FanHelperStatus.version] as? Int ?? 0
                    let capped = status[FanHelperStatus.capped] as? Bool ?? false
                    let cool = (status[FanHelperStatus.reading] as? Double).map {
                        CoolStatus(smoothed: $0, raw: status[FanHelperStatus.raw] as? Double,
                                   driver: status[FanHelperStatus.driver] as? String,
                                   partCelsius: status[FanHelperStatus.partCelsius] as? Double,
                                   engaged: status[FanHelperStatus.engaged] as? Bool ?? false,
                                   targetRPM: status[FanHelperStatus.rpm] as? Double ?? 0,
                                   load: status[FanHelperStatus.load] as? Double)
                    }
                    Task { @MainActor [weak self] in
                        self?.cool = helperMode == "cool" ? cool : nil
                        self?.capped = capped
                        if version >= FanHelperInfo.version { self?.helperVersionChecked = true }
                        guard let self, !self.busy, asked == self.request, helperMode == "automatic", self.mode != .automatic else { return }
                        self.mode = .automatic
                        self.note = reason
                        self.stopHeartbeat()
                        self.onHandedBack?()
                    }
                }
            }
        }
    }

    /// Stops checking in, unless quiet hours' limit still needs the helper (`force` stops it anyway: the helper is
    /// gone or not to be trusted).
    private func stopHeartbeat(force: Bool = false) {
        if !force && options.cap > 0 && helper == .ready { return }
        heartbeat?.cancel()
        heartbeat = nil
    }

    private func proxy() -> FanHelperProtocol? {
        guard helper == .ready else { return nil }
        if connection == nil {
            let c = NSXPCConnection(machServiceName: FanHelperInfo.machService, options: .privileged)
            c.remoteObjectInterface = NSXPCInterface(with: FanHelperProtocol.self)
            // Only our own helper.
            c.setCodeSigningRequirement(FanHelperInfo.helperRequirement)
            // The helper went away: it gives the fans back when it starts again, so they're automatic.
            let lost: @Sendable () -> Void = { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.awaitingReply { self.helperNotAnswering(); return }
                    self.connection = nil
                    self.helperVersionChecked = false
                    if self.mode != .automatic {
                        self.mode = .automatic
                        self.note = MacStats.shared.oneFan ? "The fan helper stopped, so macOS has the fan again." : "The fan helper stopped, so macOS has the fans again."
                        self.onHandedBack?()
                    }
                    self.busy = false
                    self.stopHeartbeat(force: true)
                }
            }
            c.invalidationHandler = lost
            c.interruptionHandler = lost
            c.resume()
            connection = c
        }
        // XPC calls this on its own queue: it must not inherit the main actor (that traps, seen 2026-12-02).
        return connection?.remoteObjectProxyWithErrorHandler { @Sendable [weak self] error in
            let text = error.localizedDescription
            Task { @MainActor [weak self] in
                guard let self else { return }
                Self.log.error("fan helper connection failed: \(text)")
                // Right after an update the helper from the last build can still be running, and its replaced
                // binary no longer passes the signature check: treat it like an outdated helper and try again once
                // it has quit, rather than calling the helper broken.
                let wasWaiting = self.awaitingReply
                self.awaitingReply = false
                self.pendingSend = nil
                self.busy = false
                self.connection?.invalidate()
                self.connection = nil
                self.helperVersionChecked = false
                self.stopHeartbeat(force: true)
                if self.mode != .automatic { self.mode = .automatic }
                if wasWaiting {
                    self.note = Self.outdatedNote
                    self.outdatedUntil = Date().addingTimeInterval(Self.outdatedWait)
                    self.onHelperOutdated?()
                } else {
                    self.note = "The fan helper didn't answer: \(text)"
                }
            }
        } as? FanHelperProtocol
    }

    private func dropConnection() {
        stopHeartbeat(force: true)
        connection?.invalidate()
        connection = nil
        helperVersionChecked = false
        mode = .automatic
    }
}
