import AppKit
import Foundation
import Observation

/// What the Storage page and the Stats panel's Storage card read, and what their buttons call. Sizes are measured
/// only when the Storage page opens (kept for an hour, Refresh measures again); the startup disk's split is read
/// whenever the Stats panel opens (one system call). Nothing runs while neither is showing, except the low-space
/// check when it's turned on.
@MainActor @Observable
final class StorageCenter {
    static let shared = StorageCenter()

    /// The startup disk, for the card and the page's bar.
    private(set) var disk = StartupDisk()
    private(set) var drives: [Drive] = []
    private(set) var report: CleanupReport?
    private(set) var scanning = false
    /// Per row: what it's doing or what it did ("Clearing…", "Freed 11 GB", "In the Trash").
    private(set) var rowState: [CleanupKind: RowState] = [:]
    private(set) var trashState: RowState?

    enum RowState: Equatable {
        case working
        case freed(Int64)
        case movedToTrash(Int64)
        case failed(String)
    }

    /// How long a measurement is trusted before the page measures again on its own.
    static let freshFor: TimeInterval = 3600

    private var scanTask: Task<Void, Never>?
    private var mountObservers: [NSObjectProtocol] = []

    // MARK: Reading

    /// The disk and drives: cheap, read on every opening of the panel or page.
    func readDisk() {
        disk = StartupDisk.read()
        drives = Drive.all()
    }

    /// The Storage page opened: measure unless a measurement under an hour old is kept. Drives are followed while
    /// the page is open, so one plugged in or ejected shows at once.
    func pageOpened() {
        readDisk()
        if report.map({ Date().timeIntervalSince($0.measured) > Self.freshFor }) ?? true { refresh() }
        if mountObservers.isEmpty {
            let nc = NSWorkspace.shared.notificationCenter
            for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
                mountObservers.append(nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { StorageCenter.shared.readDisk() }
                })
            }
        }
    }

    func pageClosed() {
        for observer in mountObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        mountObservers.removeAll()
    }

    /// Measures every row again (Refresh, or a stale measurement).
    func refresh() {
        scanTask?.cancel()
        scanning = true
        let scanner = makeScanner()
        // Rows already measured stay until their new size arrives; the first time, each row appears as it's measured.
        if report == nil { report = CleanupReport() }
        scanTask = Task.detached(priority: .utility) {
            let report = scanner.scan(cancelled: { Task.isCancelled }, onRow: { row in
                Task { @MainActor in
                    let center = StorageCenter.shared
                    guard center.scanning, var r = center.report else { return }
                    r.rows.removeAll { $0.kind == row.kind }
                    r.rows.append(row)
                    center.report = r
                }
            })
            await MainActor.run {
                guard !Task.isCancelled else { return }
                let center = StorageCenter.shared
                center.report = report
                center.scanning = false
                center.rowState = center.rowState.filter { if case .working = $0.value { return true } else { return false } }
                center.trashState = nil
            }
        }
    }

    private func makeScanner() -> StorageScanner {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return StorageScanner(runningApps: running, ownBundleID: Bundle.main.bundleIdentifier ?? "com.marcogad.islet")
    }

    // MARK: Cleaning

    /// Clear a Clear row: deletes it outright (it rebuilds itself or downloads again), then measures that row again.
    func clear(_ kind: CleanupKind) {
        guard kind.action == .clear, rowState[kind] != .working else { return }
        rowState[kind] = .working
        let cleaner = StorageCleaner(scanner: makeScanner())
        Task.detached(priority: .userInitiated) {
            let result = cleaner.clear(kind)
            let row = cleaner.scanner.row(kind)
            await MainActor.run { StorageCenter.shared.finished(kind, result, row: row) }
        }
    }

    /// Review's button: the picked items go to the Trash (or, for simulators and emulators, through their tool).
    func review(_ kind: CleanupKind, picked: Set<String>) {
        guard kind.action == .review, !picked.isEmpty, rowState[kind] != .working else { return }
        rowState[kind] = .working
        let cleaner = StorageCleaner(scanner: makeScanner())
        Task.detached(priority: .userInitiated) {
            let result = cleaner.review(kind, picked: picked)
            let row = cleaner.scanner.row(kind)
            await MainActor.run { StorageCenter.shared.finished(kind, result, row: row) }
        }
    }

    private func finished(_ kind: CleanupKind, _ result: CleanupResult, row: CleanupRow?) {
        if result.removed.isEmpty, let why = result.skipped.first {
            rowState[kind] = .failed(why)
        } else {
            rowState[kind] = result.movedToTrash ? .movedToTrash(result.freed) : .freed(result.freed)
        }
        if var report {
            report.rows.removeAll { $0.kind == kind }
            if let row { report.rows.append(row) }
            if result.movedToTrash { report.trashBytes = (report.trashBytes ?? 0) + result.freed }
            self.report = report
        }
        readDisk()
    }

    /// Empties the Trash through Finder (its sound, and its handling of locked items and other drives' Trash).
    /// Falls back to removing ~/.Trash's contents if Finder can't be asked.
    func emptyTrash() {
        guard trashState != .working else { return }
        trashState = .working
        let before = report?.trashBytes ?? 0
        Task.detached(priority: .userInitiated) {
            var err: NSDictionary?
            NSAppleScript(source: "tell application \"Finder\" to empty trash")?.executeAndReturnError(&err)
            if err != nil {
                var skipped: [String] = []
                for item in StorageFiles.children(StorageFiles.home.appendingPathComponent(".Trash"), hidden: true) {
                    _ = StorageFiles.delete(item, now: .distantFuture, skipped: &skipped)
                }
            }
            let trash = StorageFiles.home.appendingPathComponent(".Trash")
            let left = StorageFiles.allocatedSize(of: trash)
            await MainActor.run {
                let center = StorageCenter.shared
                center.trashState = .freed(max(0, before - left))
                center.report?.trashBytes = left
                center.readDisk()
            }
        }
    }

    func eject(_ drive: Drive) -> Bool {
        let ok = drive.eject()
        readDisk()
        return ok
    }

    // MARK: Elsewhere

    /// "Photos, Messages and iCloud": macOS manages these, so the row opens its Storage settings.
    func openStorageSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") { NSWorkspace.shared.open(url) }
    }

    func showInFinder(_ item: CleanupItem) {
        guard let url = item.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    var log: [CleanupLog.Entry] { CleanupLog.entries() }

    /// For the render test: shows a made-up measurement without reading any folders.
    func showForRendering(_ report: CleanupReport) {
        scanTask?.cancel()
        scanning = false
        self.report = report
    }
}
