import AppKit
import Darwin

/// "Apps Using Significant Energy" (2.0), the list macOS's own battery menu has, which goes when Islet's battery takes
/// its place in the menu bar. macOS keeps its list privately, so it's worked out the same way Activity Monitor's Energy
/// tab is: each process's billed energy (`proc_pid_rusage`), read every minute, added up under its app, averaged over
/// the last ten minutes. Apps only: macOS's own processes aren't listed, as in macOS's menu. Processes of other users
/// (root's daemons) can't be read and don't need to be.
@MainActor @Observable
final class EnergyApps {
    struct App: Identifiable, Equatable {
        /// The app's bundle path.
        var id: String
        var name: String
        /// Average power over the window, in watts.
        var watts: Double
    }

    private(set) var significant: [App] = []

    /// A reading every minute; the list is the average over the last ten.
    nonisolated static let interval: TimeInterval = 60
    nonisolated static let window = 10
    /// An app averaging this much is "significant". macOS's own cut-off isn't published; this one keeps an idle
    /// browser or chat app off the list and puts a game, a video export or a runaway tab on it.
    nonisolated static let threshold = 1.5
    nonisolated static let shown = 5

    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// Each process's billed energy at the last reading, in nanojoules, by pid.
    @ObservationIgnored private var lastTotals: [pid_t: UInt64] = [:]
    @ObservationIgnored private var lastAt: Date?
    /// Each reading's watts by app, newest last.
    @ObservationIgnored private var readings: [[String: Double]] = []

    func start() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                try? await Task.sleep(for: .seconds(Self.interval))
            }
        }
    }

    private func sample() async {
        let now = Date()
        let totals = await Task.detached(priority: .utility) { Self.readTotals() }.value
        defer { lastTotals = totals.mapValues(\.energy); lastAt = now }
        guard let lastAt else { return }
        let seconds = now.timeIntervalSince(lastAt)
        guard seconds > 1 else { return }
        var watts: [String: Double] = [:]
        for (pid, t) in totals {
            // A process new since the last reading has no starting point: it counts from the next one.
            guard let before = lastTotals[pid], t.energy >= before else { continue }
            watts[t.app, default: 0] += Double(t.energy - before) / 1e9 / seconds
        }
        readings.append(watts)
        if readings.count > Self.window { readings.removeFirst(readings.count - Self.window) }
        let list = Self.significant(readings)
        if list != significant { significant = list }
    }

    /// The apps averaging `threshold` or more over the readings (a missing reading counts as 0), most first.
    nonisolated static func significant(_ readings: [[String: Double]]) -> [App] {
        guard !readings.isEmpty else { return [] }
        var sum: [String: Double] = [:]
        for r in readings { for (app, w) in r { sum[app, default: 0] += w } }
        return sum.map { (app: $0.key, watts: $0.value / Double(readings.count)) }
            .filter { $0.watts >= threshold }
            .sorted { $0.watts > $1.watts }
            .prefix(shown)
            .map { App(id: $0.app, name: displayName($0.app), watts: $0.watts) }
    }

    nonisolated static func displayName(_ bundlePath: String) -> String {
        let name = FileManager.default.displayName(atPath: bundlePath)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// The app a process belongs to: the outermost `.app` in its path (a helper inside Chrome.app counts as Chrome).
    /// System apps count; plain daemons and command-line tools don't.
    nonisolated static func appBundle(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app", options: .backwards) : nil)
        else { return nil }
        let bundle = String(path[..<r.upperBound]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return "/" + bundle
    }

    /// Every readable process that belongs to an app: its billed energy so far.
    nonisolated private static func readTotals() -> [pid_t: (app: String, energy: UInt64)] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [:] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let n = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard n > 0 else { return [:] }
        var out: [pid_t: (app: String, energy: UInt64)] = [:]
        var buffer = [UInt8](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(n)) where pid > 0 {
            var info = rusage_info_v4()
            let r = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard r == 0, info.ri_billed_energy > 0 else { continue }
            let len = proc_pidpath(pid, &buffer, UInt32(buffer.count))
            guard len > 0, let app = appBundle(String(decoding: buffer.prefix(Int(len)), as: UTF8.self)) else { continue }
            out[pid] = (app, info.ri_billed_energy)
        }
        return out
    }
}
