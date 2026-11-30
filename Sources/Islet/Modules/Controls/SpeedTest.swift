import CoreWLAN
import Foundation
import SwiftUI

/// A speed test run with macOS's own `networkQuality` tool (no account, no third party). It touches the network only
/// when the user presses Run speed test in the Wi-Fi panel. It runs download then upload (`-s`) under a pseudo-terminal
/// (`script`), because the tool only prints its running figures to a terminal; those become `live`. The result comes
/// from the JSON it writes to a temporary file (`-c<file>`), or from the summary it prints if there is none.
@MainActor @Observable
final class SpeedTest {
    static let shared = SpeedTest()

    /// The tool and its arguments; tests point it at something harmless.
    @ObservationIgnored private let tool: String
    @ObservationIgnored private let toolArguments: [String]?
    /// How long a run may go without a figure before it is given up as stalled (a captive portal, DNS that never
    /// answers): `-M` doesn't bound that, and the tool can wait for minutes.
    @ObservationIgnored private let stallLimit: Double
    init(tool: String = "/usr/bin/networkQuality", arguments: [String]? = nil, stallAfter: Double = 15) {
        self.tool = tool; toolArguments = arguments; stallLimit = stallAfter
    }

    struct Result: Equatable {
        /// Megabits per second.
        var download: Double
        var upload: Double
        /// Idle round-trip time in milliseconds.
        var latency: Double
        /// The round trip while the download loads the link (60,000 / its responsiveness in RPM), in ms; nil if the
        /// tool gave none.
        var busyLatency: Double? = nil
    }

    enum State: Equatable { case idle, running, done(Result), failed(String) }

    /// One redraw of the tool's running line: throughput in Mbps and responsiveness in round trips a minute (RPM),
    /// for the download and the upload.
    struct Figures: Equatable {
        var download: Double
        var downloadRPM: Double
        var upload: Double
        var uploadRPM: Double
    }

    /// The figures so far while a test runs: download, then upload (Mbps), and when each phase began.
    struct Live: Equatable {
        var download: Double = 0
        var upload: Double = 0
        /// The ping right now, in ms: the round trip while the link is loaded (60,000 / the phase's RPM), so higher
        /// than the idle latency the result reports. nil until the tool has measured one.
        var ping: Double?
        var uploading = false
        var since = Date()
    }

    private(set) var state = State.idle {
        didSet { if state != oldValue { live = state == .running ? Live() : nil; show() } }
    }
    private(set) var live: Live?
    private func show() { Self.showInIsland?(Self.progress(state, live: live)) }
    /// The notch's compact state while the panel is closed (nil takes it away). Set by the app delegate.
    static var showInIsland: ((ConnectionProgress?) -> Void)?
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var timedOut = false
    @ObservationIgnored private var stalled = false
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var stallWatch: Task<Void, Never>?
    /// Where this run's JSON goes; deleted when it ends.
    @ObservationIgnored private var jsonFile: URL?

    /// Longest a run may take before it is stopped. `-M 24` bounds the test itself, not a stalled start (captive portal, DNS).
    private static let limit: Double = 40
    /// About how long each phase takes, for the notch's bar (it fills half per phase, and jumps to the end when done).
    static let phaseSeconds: Double = 10

    var running: Bool { state == .running }

    static func mbps(_ v: Double) -> String { mbpsNumber(v) + " Mbps" }
    /// "71.9", or "212" from 100 up.
    static func mbpsNumber(_ v: Double) -> String { v >= 100 ? "\(Int(v.rounded()))" : String(format: "%.1f", v) }
    /// "84 ms", or "1.4 s" from a second up.
    static func ms(_ v: Double) -> String { v >= 1000 ? String(format: "%.1f s", v / 1000) : "\(Int(v.rounded())) ms" }
    /// "↓ 193 Mbps  ↑ 30.6 Mbps  47 ms  (busy 84 ms)": the idle ping, then the ping while the download loaded the link.
    static func summary(_ r: Result) -> String {
        let s = "↓ \(mbps(r.download))  ↑ \(mbps(r.upload))  \(ms(r.latency))"
        return r.busyLatency.map { "\(s)  (busy \(ms($0)))" } ?? s
    }

    /// What the notch says while it runs: the download climbing, then the upload beside the final download.
    static func liveText(_ l: Live?) -> String {
        guard let l, l.download > 0 else { return "Testing speed…" }
        let speeds = l.uploading ? "↓ \(mbps(l.download))  ↑ \(l.upload > 0 ? mbps(l.upload) : "…")" : "↓ \(mbps(l.download))"
        return l.ping.map { "\(speeds)  \(Int($0.rounded())) ms" } ?? speeds
    }

    private static func progress(_ s: State, live: Live?) -> ConnectionProgress? {
        let tint = Color(hex: 0x0A84FF)
        switch s {
        case .idle: return nil
        case .running:
            let l = live ?? Live()
            return ConnectionProgress(name: "Speed test", hotspot: false, state: .working(liveText(l)), icon: "speedometer",
                                      tint: l.uploading ? .speedUpload : .speedDownload,
                                      speed: SpeedPhase(uploading: l.uploading, since: l.since, download: l.download,
                                                        upload: l.upload, ping: l.ping))
        case .done(let r):
            return ConnectionProgress(name: "Speed test", hotspot: false, state: .done, icon: "speedometer", tint: .isletGreen,
                                      doneText: summary(r), hold: 5)
        case .failed(let e):
            return ConnectionProgress(name: "Speed test", hotspot: false, state: .failed(e), icon: "speedometer", tint: tint)
        }
    }

    func run() {
        guard !running else { return }
        guard FileManager.default.isExecutableFile(atPath: tool) else {
            state = .failed("Speed test needs macOS 12 or later."); return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: toolArguments == nil ? "/usr/bin/script" : tool)
        let json = toolArguments == nil ? FileManager.default.temporaryDirectory.appendingPathComponent("islet-speedtest-\(UUID().uuidString).json") : nil
        p.arguments = toolArguments ?? Self.arguments(json: json!)
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        // Launched here, not later on another thread, so Stop always has a running process to end.
        do { try p.run() } catch { state = .failed("Couldn't run the speed test."); return }
        state = .running
        process = p; cancelled = false; timedOut = false; stalled = false; jsonFile = json
        observeEnds()
        let handle = out.fileHandleForReading
        nonisolated(unsafe) let proc = p
        // A plain thread reads it: the wait would otherwise hold one of Swift concurrency's few threads for the whole test.
        // It reads as it comes, passing the running figures on at most 5 times a second.
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var data = Data()
            var sent = Date.distantPast
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                data.append(chunk)
                guard Date().timeIntervalSince(sent) > 0.2,
                      let figures = Self.parseLive(String(decoding: chunk, as: UTF8.self)) else { continue }
                sent = Date()
                Task { @MainActor in self.update(proc, figures) }
            }
            proc.waitUntilExit()
            Task { @MainActor in self.finish(proc, data) }
        }
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.limit))
            guard !Task.isCancelled, let self, self.process === p, p.isRunning else { return }
            self.timedOut = true
            p.terminate()
        }
        stallWatch?.cancel()
        stallWatch = Task { [weak self, stallLimit] in
            try? await Task.sleep(for: .seconds(stallLimit))
            guard !Task.isCancelled, let self, self.process === p, p.isRunning, (self.live?.download ?? 0) == 0 else { return }
            self.stalled = true
            p.terminate()
        }
    }

    /// While a test runs, the Mac locking, sleeping or the app quitting ends it. (Closing the panel does not.)
    @ObservationIgnored private var endObservers: [(NotificationCenter, NSObjectProtocol)] = []
    private func observeEnds() {
        guard endObservers.isEmpty else { return }
        let ws = NSWorkspace.shared.notificationCenter
        for (center, name) in [(ws, NSWorkspace.willSleepNotification), (NotificationCenter.default, NSApplication.willTerminateNotification)] {
            endObservers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            }))
        }
        let dist = DistributedNotificationCenter.default()
        endObservers.append((dist, dist.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }))
    }

    func cancel() {
        guard let p = process, p.isRunning else { return }
        cancelled = true
        p.terminate()
    }

    /// Stops a running test and forgets the last result (leaving the Wi-Fi page, another network): a result belongs to
    /// the network it was measured on.
    func reset() {
        if running { cancel() } else if state != .idle { state = .idle }
    }

    /// `script` gives networkQuality a terminal, so it prints its figures as it goes. `-s`: download, then upload
    /// (one at a time, so each has its own figure and colour). `-I <interface>`: measure the Wi-Fi link the panel is
    /// about, not whatever route is the default.
    /// `-c<file>` (attached: the tool takes no space there) writes the result as JSON, while the terminal still gets
    /// the running line.
    private static func arguments(json: URL) -> [String] {
        var a = ["-q", "/dev/null", "/usr/bin/networkQuality", "-s", "-M", "24", "-c" + json.path]
        if let name = CWWiFiClient.shared().interface()?.interfaceName { a += ["-I", name] }
        return a
    }

    private func update(_ p: Process, _ figures: Figures) {
        guard process === p, state == .running, var l = live else { return }
        if !l.uploading && figures.upload > 0 { l.uploading = true; l.since = Date() }
        l.download = figures.download
        l.upload = figures.upload
        let rpm = l.uploading ? figures.uploadRPM : figures.downloadRPM
        if rpm > 0 { l.ping = 60_000 / rpm } // the upload's first readings have none yet: the download's stays
        guard l != live else { return }
        live = l
        show()
    }

    private func finish(_ p: Process, _ data: Data) {
        guard process === p else { return }
        process = nil
        watchdog?.cancel(); watchdog = nil
        stallWatch?.cancel(); stallWatch = nil
        endObservers.forEach { $0.0.removeObserver($0.1) }; endObservers = []
        let json = jsonFile.flatMap { try? Data(contentsOf: $0) }
        if let jsonFile { try? FileManager.default.removeItem(at: jsonFile) }
        jsonFile = nil
        if cancelled { state = .idle; return }
        if stalled { state = .failed(Self.unreachable); return }
        if timedOut { state = .failed("The speed test timed out."); return }
        state = json.flatMap(Self.parseJSON) ?? Self.parseSummary(String(decoding: data, as: UTF8.self))
    }

    nonisolated static let unreachable = "Couldn't reach Apple's test server."

    /// The JSON `-c` writes: throughput in bits per second, `base_rtt` (the idle latency) in ms, responsiveness in
    /// RPM; or `error_code` and `error_domain` when it failed. nil if it is neither (then the printed summary is used).
    nonisolated static func parseJSON(_ data: Data) -> State? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func num(_ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
        if let dl = num("dl_throughput"), let ul = num("ul_throughput") {
            let rpm = num("dl_responsiveness") ?? 0
            return .done(Result(download: dl / 1_000_000, upload: ul / 1_000_000, latency: num("base_rtt") ?? 0,
                                busyLatency: rpm > 0 ? 60_000 / rpm : nil))
        }
        if let code = num("error_code") { return .failed(message(code: Int(code), domain: o["error_domain"] as? String)) }
        return nil
    }

    /// What a failure means, from the tool's error.
    nonisolated static func message(code: Int, domain: String?) -> String {
        guard domain == NSURLErrorDomain else { return "Couldn't run the speed test." }
        switch code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff:
            return "Not connected to the internet."
        // A captive portal answers for the test server with its own sign-in page and certificate.
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid, NSURLErrorAppTransportSecurityRequiresSecureConnection:
            return "This network may need you to sign in."
        case NSURLErrorTimedOut, NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost,
             NSURLErrorDNSLookupFailed, NSURLErrorResourceUnavailable:
            return unreachable
        default: return "The speed test failed (error \(code))."
        }
    }

    /// The newest "Downlink: 71.2 Mbps, 186 RPM - Uplink: 0.000 Mbps, 0 RPM" in what the tool printed (it redraws
    /// one line with carriage returns).
    nonisolated static func parseLive(_ text: String) -> Figures? {
        for line in text.split(whereSeparator: { $0 == "\r" || $0 == "\n" }).reversed() {
            // Only a whole line (a read can end mid-number).
            guard line.hasSuffix("RPM") else { continue }
            if let d = number(after: "Downlink: ", in: line), let u = number(after: "Uplink: ", in: line),
               let dr = number(after: " Mbps, ", in: line.prefix { $0 != "-" }), let ur = number(after: " Mbps, ", in: line) {
                return Figures(download: d, downloadRPM: dr, upload: u, uploadRPM: ur)
            }
        }
        return nil
    }

    /// The summary the tool ends with: "Uplink capacity: 16.162 Mbps", "Downlink capacity: 211.804 Mbps",
    /// "Idle Latency: 66.557 milliseconds | 901 RPM", and the download's RPM from "Downlink Responsiveness: … | 140 RPM)".
    nonisolated static func parseSummary(_ text: String) -> State {
        guard let dl = number(after: "Downlink capacity: ", in: Substring(text)),
              let ul = number(after: "Uplink capacity: ", in: Substring(text)) else {
            if text.localizedCaseInsensitiveContains("error") || text.isEmpty { return .failed("No connection, or the test was blocked.") }
            return .failed("Couldn't run the speed test.")
        }
        let rtt = number(after: "Idle Latency: ", in: Substring(text)) ?? 0
        let rpm = text.range(of: "Downlink Responsiveness: ", options: .backwards)
            // To the line's end (`isNewline`: "\r\n" is one Character).
            .flatMap { number(after: "| ", in: text[$0.upperBound...].prefix { !$0.isNewline }) } ?? 0
        return .done(Result(download: dl, upload: ul, latency: rtt, busyLatency: rpm > 0 ? 60_000 / rpm : nil))
    }

    private nonisolated static func number(after label: String, in text: Substring) -> Double? {
        guard let r = text.range(of: label, options: .backwards) else { return nil }
        return Double(text[r.upperBound...].prefix { $0.isNumber || $0 == "." })
    }
}
