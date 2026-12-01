import AppKit
import Foundation

/// The optional low-space alert (off by default): when the startup disk has under 10 GB available, the notch says so
/// once and offers the biggest row Clear can free ("Clear 11 GB of Xcode build data?"). It checks every 15 minutes
/// and after wake, only while turned on, and alerts again only after space has gone back above 12 GB.
@MainActor
final class LowSpaceAlert {
    static let shared = LowSpaceAlert()
    static let settingKey = "storageLowSpaceAlert"
    static let threshold: Int64 = 10_000_000_000
    static let rearmAbove: Int64 = 12_000_000_000

    /// Shows the alert in the notch: what's available, and the row to offer (nil: nothing safe to clear).
    var present: ((_ available: Int64, _ offer: CleanupRow?) -> Void)?

    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var armed = true

    static var isOn: Bool { UserDefaults.standard.bool(forKey: settingKey) }

    /// Starts or stops the checks to match the setting. Call at launch and when the setting changes.
    func apply() {
        if Self.isOn { start() } else { stop() }
    }

    private func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 15 * 60, repeats: true) { _ in MainActor.assumeIsolated { LowSpaceAlert.shared.check() } }
        t.tolerance = 60
        RunLoop.main.add(t, forMode: .common)
        timer = t
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { LowSpaceAlert.shared.check() }
        }
        check()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    func check() {
        let available = StartupDisk.read().available
        if available > Self.rearmAbove { armed = true }
        guard armed, available > 0, available < Self.threshold else { return }
        armed = false
        // Only now measure, and only the rows Clear can do in one press.
        let scanner = StorageScanner(runningApps: Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)),
                                     ownBundleID: Bundle.main.bundleIdentifier ?? "com.marcogad.islet")
        Task.detached(priority: .utility) {
            let rows = CleanupKind.allCases.filter { $0.action == .clear }.compactMap { scanner.row($0) }
            let offer = rows.filter { $0.bytes >= 500_000_000 }.max { $0.bytes < $1.bytes }
            await MainActor.run { LowSpaceAlert.shared.present?(available, offer) }
        }
    }
}
