import AppKit
import CoreLocation
import CoreWLAN
import Network

struct WiFiNetwork: Identifiable, Equatable {
    var ssid: String
    var rssi: Int
    var secured: Bool
    var known: Bool
    /// WPA/WPA2/WPA3 Enterprise (802.1X): joined with a username and password.
    var enterprise = false
    /// A phone's Personal Hotspot: one this Mac has seen as a hotspot before, or named like one.
    var hotspot = false
    var id: String { ssid }
    /// 1...3 bars.
    var bars: Int { rssi > -60 ? 3 : (rssi > -72 ? 2 : 1) }
}

/// Wi-Fi: power, the connected network, nearby networks and joining (CoreWLAN). Network names need Location
/// Services. Events fire when the connected network changes (debounced, never for nil), saying whether it is a phone's
/// Personal Hotspot.
@MainActor @Observable
final class WiFiController: NSObject, CWEventDelegate, CLLocationManagerDelegate {
    private(set) var powerOn = false
    private(set) var ssid: String?
    /// The connected network is a phone's Personal Hotspot (macOS marks the link expensive, or the address is in the
    /// iPhone hotspot range).
    private(set) var hotspot = false
    private(set) var networks: [WiFiNetwork] = []
    /// The connected network's row, read from the interface itself, so the page shows it the moment it opens; a scan
    /// may not have seen it yet (joined since the last one), and its signal is the live one.
    private(set) var current: WiFiNetwork?
    private(set) var scanning = false
    /// When the list last came from a scan (not the quick cached one); nil before the first or with Wi-Fi off.
    private(set) var lastScan: Date?
    private(set) var joining: String?
    /// The join in progress is one the user can cancel (`joining` is also set while disconnecting).
    private(set) var canCancelJoin = false
    @ObservationIgnored private var attempt: ConnectAttempt?
    /// Joins run one at a time, so one that was cancelled is over (and taken down) before the next touches the radio.
    @ObservationIgnored private let joinQueue = DispatchQueue(label: "islet.wifi.join", qos: .userInitiated)
    /// Cancelled joins still finishing in the background: no scans meanwhile, as the radio is busy.
    @ObservationIgnored private var windingDown = 0
    /// Phones nearby offering Instant Hotspot (found over Bluetooth while the Wi-Fi panel is open).
    private(set) var instantHotspots: [InstantHotspot] = []
    @ObservationIgnored private let hotspotBrowser = InstantHotspotBrowser()
    @ObservationIgnored private var browseStop: Task<Void, Never>?
    /// A stop that came while a join was asking the phone: the session must stay until the join is over.
    @ObservationIgnored private var stopBrowsingAfterJoin = false
    @ObservationIgnored private var hotspotJoin = false
    private(set) var locationStatus = CLAuthorizationStatus.notDetermined
    /// Low Data Mode is on for the network the Mac is on (readable, not changeable: RESEARCH.md "Wi-Fi details").
    private(set) var lowData = false
    var error: String?

    @ObservationIgnored var onConnected: ((_ ssid: String, _ hotspot: Bool) -> Void)?
    /// A join started from the panel, step by step, for the notch to show once the panel closes; nil when it's cancelled.
    @ObservationIgnored var onProgress: ((ConnectionProgress?) -> Void)?
    @ObservationIgnored private let path = NWPathMonitor(requiredInterfaceType: .wifi)
    /// The network macOS marked expensive (metered), taken when the path changed. Tied to a name so a stale flag from
    /// the last network (a hotspot) doesn't stick to the next one.
    @ObservationIgnored private var expensiveSSID: String?
    @ObservationIgnored private let location = CLLocationManager()
    @ObservationIgnored private var lastAnnounced: String?
    /// The network the user just picked in the panel: joining it isn't news, so no notice.
    @ObservationIgnored private var requested: String?
    /// v2: the first version could record an ordinary network right after leaving a hotspot.
    private static let hotspotsKey = "wifiKnownHotspots2"
    /// Networks seen as a Personal Hotspot while connected, so the list can mark them when they're only in range.
    @ObservationIgnored private var knownHotspots = Set(UserDefaults.standard.stringArray(forKey: hotspotsKey) ?? [])
    @ObservationIgnored private var settleTask: Task<Void, Never>?

    var locationAllowed: Bool { locationStatus == .authorizedAlways || locationStatus == .authorized }
    /// On a network whose name macOS won't tell without Location access: the Wi-Fi interface has an address but no
    /// network name. Shown as "Location needed", not "Not connected".
    private(set) var nameHidden = false

    /// For the tile and quick info: the network, "Location needed", "Not connected", or nil when Wi-Fi is off.
    var shortStatus: String? {
        guard powerOn else { return nil }
        return ssid ?? (nameHidden ? "Location needed" : "Not connected")
    }
    /// Joined to a network, named or not.
    var isConnected: Bool { powerOn && (ssid != nil || nameHidden) }
    /// The phone whose hotspot this Mac is on, with its cellular bars and battery, while Instant Hotspot browsing
    /// finds it (sharingd keeps reporting a phone while the Mac is joined to it).
    var connectedPhone: InstantHotspot? {
        guard hotspot, let ssid else { return nil }
        return instantHotspots.first { $0.name == ssid }
    }

    func start() {
        location.delegate = self
        locationStatus = location.authorizationStatus
        refresh()
        lastAnnounced = ssid
        let client = CWWiFiClient.shared()
        client.delegate = self
        for t in [CWEventType.ssidDidChange, .powerDidChange, .linkDidChange] { try? client.startMonitoringEvent(with: t) }
        path.pathUpdateHandler = { [weak self] p in
            let expensive = p.status == .satisfied && p.isExpensive
            let constrained = p.status == .satisfied && p.isConstrained
            Task { @MainActor in
                self?.lowData = constrained
                self?.expensiveSSID = expensive ? CWWiFiClient.shared().interface()?.ssid() : nil
                self?.refresh()
            }
        }
        path.start(queue: .global(qos: .utility))
    }

    func refresh() {
        locationStatus = location.authorizationStatus
        let i = CWWiFiClient.shared().interface()
        powerOn = i?.powerOn() ?? false
        ssid = powerOn ? i?.ssid() : nil
        let address = i?.interfaceName.flatMap(Self.ipv4)
        nameHidden = powerOn && ssid == nil && !locationAllowed && address != nil
        let phoneAddress = address.map(Self.isPhoneHotspotAddress) == true
        let phone = ssid.map { s in instantHotspots.contains { $0.name == s } } ?? false
        hotspot = ssid != nil && (phoneAddress || phone || expensiveSSID == ssid)
        let now = ssid.flatMap { s in i.map { Self.row(s, interface: $0, known: knownHotspots) } }
        if now != current { current = now }
        // Remembered only on firm evidence (an iPhone hotspot address, or a phone offering Instant Hotspot), never
        // on the metered flag alone.
        if let ssid, phoneAddress || phone, !knownHotspots.contains(ssid) {
            knownHotspots.insert(ssid)
            UserDefaults.standard.set(Array(knownHotspots), forKey: Self.hotspotsKey)
        }
    }

    /// The connected network as the list shows it. It is saved (macOS keeps every network it joins).
    private static func row(_ ssid: String, interface i: CWInterface, known hotspots: Set<String>) -> WiFiNetwork {
        let security = i.security()
        return WiFiNetwork(ssid: ssid, rssi: i.rssiValue(), secured: security != .none && security != .unknown, known: true,
                           enterprise: enterpriseSecurity.contains(security),
                           hotspot: hotspots.contains(ssid) || looksLikeHotspot(ssid))
    }

    nonisolated static let enterpriseSecurity: [CWSecurity] = [.enterprise, .wpaEnterprise, .wpaEnterpriseMixed, .wpa2Enterprise,
                                                                .wpa3Enterprise, .dynamicWEP]

    /// Default names of phone hotspots ("Marco's iPhone", "AndroidAP...").
    nonisolated static func looksLikeHotspot(_ ssid: String) -> Bool {
        ["iphone", "ipad", "androidap", "android ap"].contains { ssid.lowercased().contains($0) }
    }

    /// iPhone and iPad Personal Hotspots hand out 172.20.10.2-14.
    nonisolated static func isPhoneHotspotAddress(_ a: String) -> Bool { a.hasPrefix("172.20.10.") }

    /// The interface's IPv4 address, once DHCP has given it one.
    nonisolated static func ipv4(_ interface: String) -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = p.pointee
            guard String(cString: ifa.ifa_name) == interface, let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            return String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        return nil
    }

    /// Starts looking for Instant Hotspot phones, for a minute (the panel calls this each time it shows Wi-Fi).
    func browseHotspots() {
        hotspotBrowser.onChange = { [weak self] list in self?.instantHotspots = list }
        hotspotBrowser.start()
        browseStop?.cancel()
        browseStop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            self?.stopBrowsingHotspots()
        }
    }

    func stopBrowsingHotspots() {
        // Letting go of the session mid-join drops sharingd's answer; do it once the join is over.
        if joining != nil, hotspotJoin { stopBrowsingAfterJoin = true; return }
        stopBrowsingAfterJoin = false
        browseStop?.cancel(); browseStop = nil
        hotspotBrowser.stop()
    }

    /// Asks the phone to turn on its hotspot, then joins it with the name and password it hands back.
    func join(_ h: InstantHotspot) async {
        guard joining == nil else { return }
        let attempt = begin(h.name)
        hotspotJoin = true
        defer { end(attempt) }
        report(h.name, hotspot: true, .working("Asking \(h.name)…"))
        let answer = await hotspotBrowser.enable(h)
        guard !attempt.isCancelled else { return }
        switch answer {
        case .failed(let message):
            finish(h.name, hotspot: true, message: message)
        case .on(let ssid, let password):
            let target = ssid ?? h.name
            requested = target
            report(h.name, hotspot: true, .working("Joining \(h.name)…"))
            // The phone takes a few seconds to start broadcasting, so keep looking for it.
            var message = await associate(ssid: target, password: password, enterprise: false, username: nil, attempts: 8,
                                          attempt: attempt)
            if message == nil, !(await connected(to: target, attempt)) { message = "\(h.name) didn't connect. Try again." }
            guard !attempt.isCancelled else { return }
            finish(h.name, hotspot: true, message: message)
        }
    }

    private func begin(_ name: String) -> ConnectAttempt {
        let a = ConnectAttempt()
        attempt = a
        error = nil; joining = name; requested = name; canCancelJoin = true
        return a
    }

    /// The join is over. A cancelled one has already handed back, and another may be going by now.
    private func end(_ a: ConnectAttempt) {
        guard attempt === a else { return }
        attempt = nil
        joining = nil; canCancelJoin = false; hotspotJoin = false
        if stopBrowsingAfterJoin { stopBrowsingHotspots() }
    }

    /// Stops the join in progress. The page is free at once. macOS can't be interrupted while it associates, so if it
    /// gets on the network after this, it's taken off again (and macOS rejoins a saved network on its own). Stopped
    /// before then, while still looking for the network or asking the phone, the Mac never leaves the one it's on.
    func cancelJoin() {
        guard let a = attempt else { return }
        a.cancel()
        end(a)
        onProgress?(nil)
        windingDown += 1
        // Behind the join on its queue, so it sees how that ended. `requested` stays until then: a moment on the
        // cancelled network is no news.
        joinQueue.async { [weak self] in
            // Not if the Mac is on another network by now (picked in the menu bar, say). No name: it can't be read.
            if let joined = a.joinedNetwork, let iface = CWWiFiClient.shared().interface(), (iface.ssid() ?? joined) == joined {
                iface.disassociate()
            }
            Task { @MainActor in
                guard let self else { return }
                self.windingDown -= 1
                if self.attempt == nil { self.requested = nil }
                self.refresh()
            }
        }
    }

    /// Waits up to 15 s for the Mac to be on `ssid`.
    private func connected(to ssid: String, _ attempt: ConnectAttempt) async -> Bool {
        for _ in 0..<15 where !attempt.isCancelled {
            refresh()
            if self.ssid == ssid { return true }
            try? await Task.sleep(for: .seconds(1))
        }
        return false
    }

    private func report(_ name: String, hotspot: Bool, _ state: ConnectionProgress.State, askPassword: WiFiNetwork? = nil) {
        onProgress?(ConnectionProgress(name: name, hotspot: hotspot, state: state, askPassword: askPassword))
    }

    /// `askPassword`: the join failed for want of the right password, so the notch can offer to take it (2.0).
    private func finish(_ name: String, hotspot: Bool, message: String?, askPassword: WiFiNetwork? = nil) {
        if message != nil { requested = nil }
        error = message
        report(name, hotspot: hotspot, message.map { .failed($0) } ?? .done, askPassword: message == nil ? nil : askPassword)
    }

    // What a join says when the password (or the sign-in) is missing or wrong.
    nonisolated static let needsPassword = "This network needs a password."
    nonisolated static let wrongPassword = "Couldn't join. Check the password."
    nonisolated static let needsSignIn = "Sign in to join."
    nonisolated static let wrongSignIn = "Couldn't sign in. Check the username and password."
    nonisolated static let secretMessages: Set<String> = [needsPassword, wrongPassword, needsSignIn, wrongSignIn]

    /// Finds `ssid` and associates, off the main thread. Returns an error message, or nil. Retries a missing or
    /// failing network `attempts` times (a hotspot that is still starting up). Stops between steps once cancelled.
    private func associate(ssid: String, password: String?, enterprise: Bool, username: String?, attempts: Int,
                           attempt: ConnectAttempt) async -> String? {
        let ssidData = Data(ssid.utf8)
        return await withCheckedContinuation { cont in
            joinQueue.async {
                var last = "\(ssid) isn't in range."
                for n in 0..<attempts where !attempt.isCancelled {
                    if n > 0 { Thread.sleep(forTimeInterval: 1.5) }
                    // Pressed during the wait: no point in a scan that takes seconds.
                    if attempt.isCancelled { break }
                    guard let iface = CWWiFiClient.shared().interface() else { continue }
                    // The list is made by a scan for every network; this asked for this one by name, which comes back empty
                    // for a network that doesn't answer a direct probe (guest networks, some 5 GHz channels) or when the
                    // radio is busy with another scan. So when it finds nothing, look through a full scan and then what
                    // macOS already saw: the list showed it, so it is in range.
                    guard let target = ((try? iface.scanForNetworks(withSSID: ssidData)) ?? []).first
                        ?? ((try? iface.scanForNetworks(withSSID: nil)) ?? []).first(where: { $0.ssid == ssid })
                        ?? (iface.cachedScanResults() ?? []).first(where: { $0.ssid == ssid }) else { continue }
                    // The last moment at which cancelling leaves the Mac on the network it has.
                    if attempt.isCancelled { break }
                    do {
                        if enterprise {
                            try iface.associate(toEnterpriseNetwork: target, identity: nil, username: username, password: password)
                        } else {
                            try iface.associate(to: target, password: password)
                        }
                        attempt.markJoined(ssid)
                        cont.resume(returning: nil); return
                    } catch {
                        if password == nil { last = enterprise ? Self.needsSignIn : Self.needsPassword }
                        else { last = enterprise ? Self.wrongSignIn : Self.wrongPassword }
                    }
                }
                cont.resume(returning: last)
            }
        }
    }

    /// Leaves the current network. macOS may join another saved one on its own afterwards.
    func disconnect() async {
        guard joining == nil, let current = ssid else { return }
        joining = current; error = nil
        defer { joining = nil }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            joinQueue.async {
                CWWiFiClient.shared().interface()?.disassociate()
                cont.resume()
            }
        }
        try? await Task.sleep(for: .milliseconds(500))
        refresh()
        await scan()
    }

    /// The Wi-Fi interface's name (en0), for the helper's steps.
    var interfaceName: String? { CWWiFiClient.shared().interface()?.interfaceName }

    /// The networks macOS has saved, in its own order (needs Location for the names, like the list).
    func savedNetworks() -> [String] {
        CWWiFiClient.shared().interface()?.configuration()?.networkProfiles.array
            .compactMap { ($0 as? CWNetworkProfile)?.ssid }.filter { !$0.isEmpty } ?? []
    }

    /// A network was forgotten: it's no longer marked saved in the list.
    func forgotten(_ ssid: String) {
        networks = networks.map { n in var n = n; if n.ssid == ssid { n.known = false }; return n }
    }

    func requestLocation() { location.requestWhenInUseAuthorization() }

    func setPower(_ on: Bool) {
        do { try CWWiFiClient.shared().interface()?.setPower(on) } catch { self.error = "Couldn't change Wi-Fi: \(error.localizedDescription)" }
        refresh()
    }

    /// Scans for nearby networks (about two seconds). Asks for Location access the first time.
    func scan() async {
        refresh()
        guard powerOn else { networks = []; lastScan = nil; return }
        if locationStatus == .notDetermined { requestLocation(); return }
        guard locationAllowed else { return }
        // One scan at a time (a second one fails as busy), and none while a speed test measures the link.
        guard !scanning, joining == nil, windingDown == 0, !SpeedTest.shared.running else { return }
        scanning = true; defer { scanning = false }
        let current = ssid
        // A full scan takes several seconds; show what macOS already knows straight away, when the list is empty or
        // older than macOS's own (it scans in the background).
        if networks.isEmpty || lastScan.map({ Date().timeIntervalSince($0) > 20 }) ?? true, let iface = CWWiFiClient.shared().interface() {
            let known = Set(iface.configuration()?.networkProfiles.array.compactMap { ($0 as? CWNetworkProfile)?.ssid } ?? [])
            let cached = Self.convert(Array(iface.cachedScanResults() ?? []), known: known, hotspots: knownHotspots, current: current)
            if !cached.isEmpty { networks = cached }
        }
        let hotspots = knownHotspots
        let result: [WiFiNetwork]? = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let iface = CWWiFiClient.shared().interface()
                let known = Set(iface?.configuration()?.networkProfiles.array.compactMap { ($0 as? CWNetworkProfile)?.ssid } ?? [])
                // A failed scan (busy, radio changing) keeps the list that is showing instead of blanking it.
                guard let found = try? iface?.scanForNetworks(withSSID: nil) else { cont.resume(returning: nil); return }
                cont.resume(returning: Self.convert(Array(found), known: known, hotspots: hotspots, current: current))
            }
        }
        if let result { networks = result; lastScan = Date() }
    }

    nonisolated static func convert(_ found: [CWNetwork], known: Set<String>, hotspots: Set<String>, current: String?) -> [WiFiNetwork] {
        var best: [String: WiFiNetwork] = [:]
        for n in found {
            guard let s = n.ssid, !s.isEmpty else { continue }
            let enterprise = enterpriseSecurity.contains { n.supportsSecurity($0) }
                && ![CWSecurity.personal, .wpaPersonal, .wpaPersonalMixed, .wpa2Personal, .wpa3Personal, .wpa3Transition]
                    .contains { n.supportsSecurity($0) }
            let item = WiFiNetwork(ssid: s, rssi: n.rssiValue, secured: !n.supportsSecurity(.none), known: known.contains(s),
                                   enterprise: enterprise, hotspot: hotspots.contains(s) || looksLikeHotspot(s))
            if let old = best[s], old.rssi >= item.rssi { continue }
            best[s] = item
        }
        return best.values.sorted { ($0.ssid == current ? 0 : 1, -$0.rssi) < ($1.ssid == current ? 0 : 1, -$1.rssi) }
    }

    enum JoinResult { case connected, cancelled, failed }

    /// Joins a network (a failure's message is in `error`). Secured networks need the password, Enterprise ones the
    /// username too. A saved network can be tried with neither: macOS uses what it has stored.
    func join(_ network: WiFiNetwork, username: String? = nil, password: String?) async -> JoinResult {
        guard joining == nil else { return .cancelled }
        let attempt = begin(network.ssid)
        defer { end(attempt) }
        report(network.ssid, hotspot: network.hotspot, .working("Joining \(network.ssid)…"))
        var message = await associate(ssid: network.ssid, password: password, enterprise: network.enterprise,
                                      username: username, attempts: 3, attempt: attempt)
        if message == nil, !(await connected(to: network.ssid, attempt)) { message = "\(network.ssid) didn't connect. Try again." }
        guard !attempt.isCancelled else { return .cancelled }
        let ask = network.secured && message.map { Self.secretMessages.contains($0) } == true
        finish(network.ssid, hotspot: network.hotspot, message: message, askPassword: ask ? network : nil)
        return message == nil ? .connected : .failed
    }

    // MARK: Events (delivered off the main thread)

    nonisolated func ssidDidChangeForWiFiInterface(withName interfaceName: String) { Task { @MainActor in self.changed() } }
    nonisolated func linkDidChangeForWiFiInterface(withName interfaceName: String) { Task { @MainActor in self.changed() } }
    nonisolated func powerStateDidChangeForWiFiInterface(withName interfaceName: String) { Task { @MainActor in self.changed() } }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.locationStatus = status
            self.refresh() // the name shows (or hides) straight away
            if self.locationAllowed { await self.scan() }
        }
    }

    private func changed() {
        let before = ssid
        refresh()
        // A speed test (or its result) belongs to the network it ran on.
        if ssid != before || !powerOn { SpeedTest.shared.reset() }
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.refresh()
            guard let now = self.ssid, now != self.lastAnnounced else { return }
            // Wait (a few seconds at most) for an address, which is what tells a Personal Hotspot apart.
            for _ in 0..<8 {
                if let name = CWWiFiClient.shared().interface()?.interfaceName, Self.ipv4(name) != nil { break }
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
            }
            self.refresh()
            guard self.ssid == now else { return }
            self.lastAnnounced = now
            if self.requested == now { self.requested = nil; return }
            self.onConnected?(now, self.hotspot)
        }
    }
}
