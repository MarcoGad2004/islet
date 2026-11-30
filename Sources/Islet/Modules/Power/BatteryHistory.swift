import AppKit
import Foundation

/// The charge over the last ten days (one day before 2.0), for the battery stats' chart and 2.0's usage chart, and when the charger last came out. Islet records a
/// sample whenever the charge or the charger changes and every few minutes in between, kept in Application Support.
/// The time Islet wasn't running is filled in from powerd's log (`pmset -g log`), which notes the charge at every
/// sleep, wake and power change.
@MainActor @Observable
final class BatteryHistory {
    struct Sample: Codable, Equatable {
        var time: Date
        var percent: Int
        var onAC: Bool
        /// Whether the display was on (2.0, for Screen On time in the usage chart); nil in samples from before 2.0
        /// and from powerd's log.
        var screenOn: Bool? = nil
    }

    /// Oldest first, the last `keep` only.
    private(set) var samples: [Sample] = []
    /// When the Mac last went onto its battery; nil while it's on the charger, or when that isn't known.
    private(set) var unpluggedAt: Date?

    /// Ten days, like System Settings' battery chart (2.0; it was a day).
    nonisolated static let keep: TimeInterval = 10 * 24 * 3600
    /// A sample at least this often while nothing changes, so the chart's line runs to now.
    nonisolated static let interval: TimeInterval = 5 * 60

    @ObservationIgnored private var lastSaved = Date.distantPast
    @ObservationIgnored private var backfilled = false
    @ObservationIgnored private let file: URL?
    /// The display's state, kept from the screens' sleep and wake notices.
    @ObservationIgnored private var screenOn = true
    @ObservationIgnored private var lastState: PowerMonitor.State?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(file: URL? = BatteryHistory.defaultFile) {
        self.file = file
        let center = NSWorkspace.shared.notificationCenter
        for (name, on) in [(NSWorkspace.screensDidSleepNotification, false), (NSWorkspace.screensDidWakeNotification, true)] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screenChanged(on) }
            })
        }
        guard let file, let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        samples = saved.samples
        unpluggedAt = saved.unpluggedAt
    }

    private struct Saved: Codable {
        var samples: [Sample]
        var unpluggedAt: Date?
    }

    nonisolated static var defaultFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Islet", isDirectory: true).appendingPathComponent("BatteryHistory.json")
    }

    /// The display went to sleep or woke: a sample then, so Screen On time starts and stops on the minute.
    func screenChanged(_ on: Bool) {
        guard on != screenOn else { return }
        screenOn = on
        if let lastState { record(lastState) }
    }

    /// The battery's state now. A new sample when the charge, the charger or the display changed, or `interval` has
    /// passed.
    func record(_ state: PowerMonitor.State, at now: Date = Date()) {
        guard state.hasBattery else { return }
        lastState = state
        let sample = Sample(time: now, percent: state.percent, onAC: state.onAC, screenOn: screenOn)
        let last = samples.last
        if state.onAC { unpluggedAt = nil } else if last?.onAC == true { unpluggedAt = now }
        guard last == nil || last!.percent != sample.percent || last!.onAC != sample.onAC || last!.screenOn != sample.screenOn
                || now.timeIntervalSince(last!.time) >= Self.interval else { return }
        samples.append(sample)
        trim(now)
        // A few hundred samples a day (about 200 KB for ten days): written each time, so little is lost to a quit or
        // a crash.
        save(force: true)
    }

    /// The last `hours` of samples, with the charge now at the end so the line reaches the right edge.
    func recent(hours: Double, now: Date = Date(), current: PowerMonitor.State?) -> [Sample] {
        let start = now.addingTimeInterval(-hours * 3600)
        var out = samples.filter { $0.time >= start }
        // Carry the last charge before the window to its left edge.
        if let before = samples.last(where: { $0.time < start }) {
            out.insert(Sample(time: start, percent: before.percent, onAC: before.onAC), at: 0)
        }
        if let current, current.hasBattery { out.append(Sample(time: now, percent: current.percent, onAC: current.onAC)) }
        return out
    }

    // MARK: Usage (2.0's Settings-style chart)

    /// One bar of the usage chart: an hour (last 24 hours) or a day (last 10 days).
    struct Usage: Equatable, Identifiable {
        var start: Date
        var end: Date
        /// Minutes the display was on.
        var screenMinutes: Double
        /// Points of charge used on battery.
        var batteryUsed: Int
        var id: Date { start }
    }

    /// A stretch between two samples longer than this is a gap (Islet not running, or the Mac asleep): no screen time
    /// is counted across it.
    nonisolated static let longestStretch: TimeInterval = 15 * 60

    /// The last 24 hours, an hour a bar, ending with the hour now.
    func hourlyUsage(now: Date = Date(), calendar: Calendar = .current) -> [Usage] {
        let top = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        let buckets = (0..<24).reversed().map { i -> DateInterval in
            let start = top.addingTimeInterval(-Double(i) * 3600)
            return DateInterval(start: start, duration: 3600)
        }
        return Self.usage(samples, buckets: buckets, now: now)
    }

    /// The last 10 days, a day a bar, ending with today.
    func dailyUsage(now: Date = Date(), calendar: Calendar = .current) -> [Usage] {
        let today = calendar.startOfDay(for: now)
        let buckets = (0..<10).reversed().compactMap { i -> DateInterval? in
            guard let start = calendar.date(byAdding: .day, value: -i, to: today),
                  let end = calendar.date(byAdding: .day, value: 1, to: start) else { return nil }
            return DateInterval(start: start, end: end)
        }
        return Self.usage(samples, buckets: buckets, now: now)
    }

    /// Screen time and charge used in each bucket. Each stretch between two samples counts as the earlier one's state;
    /// a drop in charge between two samples on battery counts in the bucket where the later one falls.
    nonisolated static func usage(_ samples: [Sample], buckets: [DateInterval], now: Date) -> [Usage] {
        var out = buckets.map { Usage(start: $0.start, end: $0.end, screenMinutes: 0, batteryUsed: 0) }
        guard let last = samples.last else { return out }
        // The last sample's state carries on to now.
        let ends = Array(samples.dropFirst()) + [Sample(time: max(now, last.time), percent: last.percent, onAC: last.onAC)]
        for (a, b) in zip(samples, ends) {
            let length = b.time.timeIntervalSince(a.time)
            guard length > 0 else { continue }
            if a.screenOn == true, length <= longestStretch {
                for (i, bucket) in buckets.enumerated() {
                    let overlap = min(b.time, bucket.end).timeIntervalSince(max(a.time, bucket.start))
                    if overlap > 0 { out[i].screenMinutes += overlap / 60 }
                }
            }
            if !a.onAC, !b.onAC, b.percent < a.percent, let i = buckets.firstIndex(where: { $0.start <= b.time && b.time < $0.end }) {
                out[i].batteryUsed += a.percent - b.percent
            }
        }
        return out
    }

    /// Fill gaps (and the time since the charger came out) from powerd's log, once per launch and only when there is
    /// a gap: reading the log takes a few seconds of CPU, off the main thread.
    func backfillIfNeeded(now: Date = Date()) {
        guard !backfilled else { return }
        let gap = samples.last.map { now.timeIntervalSince($0.time) > Self.interval * 3 } ?? true
        let starts = samples.first.map { $0.time > now.addingTimeInterval(-12 * 3600) } ?? true
        guard gap || starts || (unpluggedAt == nil && samples.last?.onAC == false) else { return }
        backfilled = true
        Task { [weak self] in
            let logged = await Self.readLog()
            self?.merge(logged, now: Date())
        }
    }

    /// Log samples go where Islet has none of its own (more than `interval` from any of them).
    func merge(_ logged: [Sample], now: Date) {
        let start = now.addingTimeInterval(-Self.keep)
        let own = samples
        let extra = logged.filter { l in
            l.time >= start && l.time <= now && !own.contains { abs($0.time.timeIntervalSince(l.time)) < Self.interval }
        }
        if !extra.isEmpty {
            samples = (own + extra).sorted { $0.time < $1.time }
        }
        // On battery now: the charger came out just after the last time anything saw it in. The log goes back
        // further than the chart, so it can also tell a day and more on battery.
        if let last = samples.last, !last.onAC {
            let all = (samples + logged).sorted { $0.time < $1.time }
            if let i = all.lastIndex(where: { $0.onAC }), i + 1 < all.count { unpluggedAt = all[i + 1].time }
        }
        trim(now)
        save(force: true)
    }

    private func trim(_ now: Date) {
        let start = now.addingTimeInterval(-Self.keep)
        if let i = samples.firstIndex(where: { $0.time >= start }), i > 1 { samples.removeFirst(i - 1) }
    }

    private func save(force: Bool) {
        guard let file, force || Date().timeIntervalSince(lastSaved) > 60 else { return }
        lastSaved = Date()
        let saved = Saved(samples: samples, unpluggedAt: unpluggedAt)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: file, options: .atomic) }
    }

    // MARK: powerd's log

    private nonisolated static func readLog() async -> [Sample] {
        await Task.detached(priority: .utility) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            p.arguments = ["-g", "log"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return [] }
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return parseLog(String(decoding: data, as: UTF8.self), since: Date().addingTimeInterval(-BatteryHistory.keep))
        }.value
    }

    /// Lines like `2026-11-23 09:37:41 -0700 Sleep ... Using Batt (Charge:41%) 95 secs` or
    /// `... Summary- [...] Using AC(Charge: 41)`.
    nonisolated static func parseLog(_ text: String, since: Date) -> [Sample] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        var out: [Sample] = []
        for line in text.split(separator: "\n") where line.contains("Using ") && line.contains("Charge:") {
            guard line.count > 25, let time = formatter.date(from: String(line.prefix(25))), time >= since,
                  let using = line.range(of: "Using ") else { continue }
            let rest = line[using.upperBound...]
            let onAC: Bool
            if rest.hasPrefix("AC") { onAC = true } else if rest.hasPrefix("Batt") { onAC = false } else { continue }
            guard let c = rest.range(of: "Charge:") else { continue }
            let digits = rest[c.upperBound...].drop { $0 == " " }.prefix { $0.isNumber }
            guard let percent = Int(digits), (0...100).contains(percent) else { continue }
            out.append(Sample(time: time, percent: percent, onAC: onAC))
        }
        return out.sorted { $0.time < $1.time }
    }
}
