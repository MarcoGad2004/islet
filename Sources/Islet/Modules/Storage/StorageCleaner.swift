import Foundation

/// Does what a Clear or a Review asks: deletes the rows that rebuild or download again, moves your own files to the
/// Trash, and deletes simulators and emulators through their tools. Everything it removes goes in `CleanupLog`.
/// Every path is re-checked against the row's own places right before it goes, so nothing a scan didn't come from
/// can be removed, whatever the page passes in.
struct StorageCleaner: Sendable {
    var scanner: StorageScanner

    /// Clear: everything in a Clear row, measured again now (not the page's possibly hour-old list).
    func clear(_ kind: CleanupKind) -> CleanupResult {
        var result = CleanupResult()
        switch kind {
        case .appCaches:
            let caches = StorageFiles.library.appendingPathComponent("Caches")
            for item in scanner.appCacheItems() {
                guard let url = item.url, url.deletingLastPathComponent().standardizedFileURL == caches.standardizedFileURL else { continue }
                remove(url, keepTop: true, into: &result)
            }
        case .logs:
            let logs = StorageFiles.library.appendingPathComponent("Logs")
            for item in scanner.logItems() {
                guard let url = item.url, StorageFiles.isInside(url, logs) else { continue }
                remove(url, into: &result)
            }
        case .xcodeBuildData:
            for item in scanner.xcodeBuildItems() {
                guard let url = item.url, StorageFiles.isInside(url, scanner.derivedData) || scanner.xcodeCaches.contains(where: { StorageFiles.isInside(url, $0) })
                else { continue }
                remove(url, into: &result)
            }
        case .deviceSupport:
            for item in scanner.deviceSupportItems() {
                guard let url = item.url, scanner.deviceSupportFolders.contains(where: { StorageFiles.isInside(url, $0) && url.standardizedFileURL != $0.standardizedFileURL })
                else { continue }
                remove(url, into: &result)
            }
        case .packageCaches:
            for (_, url) in scanner.packageCaches where StorageFiles.exists(url) {
                remove(url, into: &result)
            }
        default:
            result.skipped.append("\(kind.title) is cleaned through Review")
        }
        CleanupLog.record(kind: kind, result: result)
        return result
    }

    /// Review: the picked items of a Review row. Your own files go to the Trash; simulators and emulators are deleted
    /// through their tools. Only ids the row lists right now are acted on.
    func review(_ kind: CleanupKind, picked ids: Set<String>) -> CleanupResult {
        var result = CleanupResult()
        guard kind.action == .review, let row = scanner.row(kind) else { return result }
        let items = row.items.filter { ids.contains($0.id) }
        switch kind.reviewDisposal {
        case .moveToTrash:
            var skipped: [String] = []
            let (moved, bytes) = StorageFiles.moveToTrash(items.compactMap(\.url), skipped: &skipped)
            result.removed = moved.map(\.path)
            result.freed = bytes
            result.skipped = skipped
            result.movedToTrash = true
        case .deleteThroughTool:
            for item in items {
                switch kind {
                case .simulators:
                    if StorageTools.deleteSimulator(item.id) {
                        result.freed += item.bytes
                        result.removed.append("Simulator \(item.name) (\(item.id))")
                    } else {
                        result.skipped.append("\(item.name): simctl couldn't delete it")
                    }
                case .androidEmulators:
                    var skipped: [String] = []
                    let freed = StorageTools.deleteEmulator(item.id, skipped: &skipped)
                    if freed > 0 { result.removed.append("Emulator \(item.name)") }
                    result.freed += freed
                    result.skipped += skipped
                default: break
                }
            }
        }
        CleanupLog.record(kind: kind, result: result)
        return result
    }

    private func remove(_ url: URL, keepTop: Bool = false, into result: inout CleanupResult) {
        let freed = StorageFiles.delete(url, keepTop: keepTop, skipped: &result.skipped)
        if freed > 0 {
            result.freed += freed
            result.removed.append(url.path)
        }
    }
}

/// Every clean, with its paths, for "Cleaned in the last 30 days…". Kept 30 days, in Application Support.
enum CleanupLog {
    struct Entry: Codable, Sendable, Identifiable {
        var date: Date
        var kind: String
        var title: String
        var freed: Int64
        var movedToTrash: Bool
        var paths: [String]
        var id: Date { date }
    }

    static var file: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.marcogad.islet", isDirectory: true)
            .appendingPathComponent("Cleanup Log.json")
    }

    private static let lock = NSLock()

    static func entries(now: Date = Date()) -> [Entry] {
        guard let file, let data = try? Data(contentsOf: file),
              let all = try? JSONDecoder().decode([Entry].self, from: data) else { return [] }
        return all.filter { now.timeIntervalSince($0.date) < 30 * 86400 }.sorted { $0.date > $1.date }
    }

    static func record(kind: CleanupKind, result: CleanupResult, now: Date = Date()) {
        guard !result.removed.isEmpty, let file else { return }
        lock.lock()
        defer { lock.unlock() }
        var all = entries(now: now)
        all.insert(Entry(date: now, kind: kind.rawValue, title: kind.title, freed: result.freed,
                         movedToTrash: result.movedToTrash, paths: result.removed), at: 0)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(all) { try? data.write(to: file, options: .atomic) }
    }
}
