import Foundation
import Observation

/// The Wi-Fi page's root steps (2.0): Auto-Join, Forget and Renew Lease go through Dynamic Peninsula's helper, the
/// same one the fans use (one approval in Login Items covers both). Its own connection, opened when needed and let go
/// after a while, so the helper can quit when nothing uses it.
@MainActor @Observable
final class WiFiHelper {
    static let shared = WiFiHelper()

    struct Saved: Equatable {
        var autoJoin: Bool
        var lastJoined: Date?
    }

    /// macOS's saved networks with their Auto-Join, by name; nil before the helper has answered (or without it).
    private(set) var saved: [String: Saved]?
    /// What was asked and is running: "forget:<ssid>", "renew", "autojoin:<ssid>".
    private(set) var busy: String?

    @ObservationIgnored private var connection: NSXPCConnection?
    @ObservationIgnored private var idle: Task<Void, Never>?
    @ObservationIgnored private var versionOK = false

    /// The helper is installed and allowed.
    var available: Bool { FanControl.shared.helper == .ready }

    /// Registers the helper (macOS then asks for it to be allowed in Login Items).
    func install() { FanControl.shared.install() }

    func loadSaved() {
        FanControl.shared.refresh() // allowed or removed in Login Items since it was last read
        withProxy({ [weak self] _ in self?.saved = nil }) { proxy, done in
            proxy.knownNetworks { @Sendable list in
                var out: [String: Saved] = [:]
                for case let d as NSDictionary in list {
                    guard let ssid = d[WiFiHelperKey.ssid] as? String else { continue }
                    out[ssid] = Saved(autoJoin: d[WiFiHelperKey.autoJoin] as? Bool ?? true, lastJoined: d[WiFiHelperKey.lastJoined] as? Date)
                }
                let result = out
                Task { @MainActor [weak self] in self?.saved = result; done() }
            }
        }
    }

    func setAutoJoin(_ ssid: String, _ on: Bool) async -> String? {
        let old = saved?[ssid]
        saved?[ssid]?.autoJoin = on
        let error = await call("autojoin:\(ssid)") { proxy, reply in proxy.setAutoJoin(ssid, enabled: on, reply: reply) }
        if error != nil { saved?[ssid] = old }
        return error
    }

    func forget(_ ssid: String, interface: String) async -> String? {
        let error = await call("forget:\(ssid)") { proxy, reply in proxy.forgetNetwork(ssid, interface: interface, reply: reply) }
        if error == nil { saved?[ssid] = nil }
        return error
    }

    func renewLease(_ interface: String) async -> String? {
        await call("renew") { proxy, reply in proxy.renewLease(interface, reply: reply) }
    }

    // MARK: Connection

    /// One step through the helper: nil when it worked, else what to say.
    private func call(_ what: String, _ send: @escaping @MainActor @Sendable (FanHelperProtocol, @escaping @Sendable (Bool, String?) -> Void) -> Void) async -> String? {
        guard busy == nil else { return "Another change is still being made." }
        busy = what
        defer { busy = nil }
        return await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            let once = Once()
            let finish: @MainActor @Sendable (String?) -> Void = { message in
                guard !once.done else { return }
                once.done = true
                cont.resume(returning: message)
            }
            // Never left waiting.
            Task { @MainActor in try? await Task.sleep(for: .seconds(20)); finish("Dynamic Peninsula's helper didn't answer. Try again.") }
            withProxy({ message in finish(message) }) { proxy, done in
                send(proxy) { @Sendable ok, message in
                    Task { @MainActor in finish(ok ? nil : (message ?? "That didn't work.")); done() }
                }
            }
        }
    }

    /// Hands `body` the helper once it's known to be this version; `failed` gets what to say otherwise.
    private func withProxy(_ failed: @escaping @MainActor @Sendable (String) -> Void,
                           _ body: @escaping @MainActor @Sendable (FanHelperProtocol, @escaping @MainActor @Sendable () -> Void) -> Void) {
        guard available else { failed("This needs Dynamic Peninsula's helper."); return }
        if connection == nil {
            let c = NSXPCConnection(machServiceName: FanHelperInfo.machService, options: .privileged)
            let iface = NSXPCInterface(with: FanHelperProtocol.self)
            // The saved networks come back as dictionaries of names, flags and dates.
            iface.setClasses(NSSet(array: [NSArray.self, NSDictionary.self, NSString.self, NSNumber.self, NSDate.self]) as! Set<AnyHashable>,
                             for: #selector(FanHelperProtocol.knownNetworks(reply:)), argumentIndex: 0, ofReply: true)
            c.remoteObjectInterface = iface
            c.setCodeSigningRequirement(FanHelperInfo.helperRequirement)
            let lost: @Sendable () -> Void = { Task { @MainActor [weak self] in self?.connection = nil; self?.versionOK = false } }
            c.invalidationHandler = lost
            c.interruptionHandler = lost
            c.resume()
            connection = c
        }
        guard let c = connection, let proxy = c.remoteObjectProxyWithErrorHandler({ @Sendable _ in
            Task { @MainActor in failed("Dynamic Peninsula's helper didn't answer. Try again.") }
        }) as? FanHelperProtocol else { failed("Dynamic Peninsula's helper didn't answer. Try again."); return }
        nonisolated(unsafe) let p = proxy
        let go: @MainActor @Sendable () -> Void = { [weak self] in body(p) { self?.letGoLater() } }
        if versionOK { go(); return }
        // A helper from an older build doesn't know these calls; it quits a minute after the fans' last use.
        proxy.status { @Sendable status in
            let version = status[FanHelperStatus.version] as? Int ?? 0
            Task { @MainActor [weak self] in
                guard version >= FanHelperInfo.version else {
                    failed("Dynamic Peninsula's helper is updating. Try again in a minute.")
                    self?.connection?.invalidate(); self?.connection = nil
                    return
                }
                self?.versionOK = true
                go()
            }
        }
    }

    /// Lets the connection go 30 s after the last step, so the helper isn't kept running for nothing.
    private func letGoLater() {
        idle?.cancel()
        idle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, let self, self.busy == nil else { return }
            self.connection?.invalidate(); self.connection = nil; self.versionOK = false
        }
    }
}

/// Whether a continuation has been resumed (only touched on the main actor).
private final class Once: @unchecked Sendable { var done = false }
