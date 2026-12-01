import Foundation

// Storage cleanup (2.0): what the Storage page lists and how each row may be cleaned. The approved proposal is
// https://claude.ai/artifact/4fqasUTRrjEbu1RvA3yUQT, folded into the 2.0 prototype's Storage page.
//
// Three tiers decide what a row can do:
// - rebuilds itself (caches, build data, logs): Clear deletes outright, so the space comes back at once.
// - downloads again (package caches, device support, simulators, emulators): deleted outright too, with a line saying
//   what comes back and how; per-item ones (simulators, emulators) are picked in Review.
// - yours (downloads, large files, apps, archives): never one click. Review lists them; picked items go to the Trash.
// Nothing outside the home folder is touched except through Apple's or the tool's own command, never system files,
// never another app's data while it's open, never a file changed in the last hour, never iCloud files that aren't
// downloaded, never anything on another volume.

/// How a row's items come back after they're cleaned.
enum CleanupTier: String, Sendable, Codable {
    case rebuilds
    case downloadsAgain
    case yours
}

/// The page's two lists: everyone's, and the Developer group shown only when one of its tools is on this Mac.
enum CleanupGroup: String, Sendable, Codable {
    case everyone
    case developer
}

/// One row of the Clean up list.
enum CleanupKind: String, CaseIterable, Sendable, Codable, Identifiable {
    // Everyone
    case largeFiles
    case appCaches
    case unusedApps
    case logs
    case oldDownloads
    // Developer
    case simulators
    case xcodeBuildData
    case deviceSupport
    case androidEmulators
    case packageCaches
    case archives

    var id: String { rawValue }

    var title: String {
        switch self {
        case .largeFiles: "Large files"
        case .appCaches: "App caches"
        case .unusedApps: "Unused apps"
        case .logs: "Logs and crash reports"
        case .oldDownloads: "Old downloads"
        case .simulators: "Simulators"
        case .xcodeBuildData: "Xcode build data"
        case .deviceSupport: "Device support"
        case .androidEmulators: "Android emulators"
        case .packageCaches: "Package caches"
        case .archives: "Archives"
        }
    }

    var group: CleanupGroup {
        switch self {
        case .largeFiles, .appCaches, .unusedApps, .logs, .oldDownloads: .everyone
        default: .developer
        }
    }

    var tier: CleanupTier {
        switch self {
        case .appCaches, .logs, .xcodeBuildData: .rebuilds
        case .packageCaches, .deviceSupport, .simulators, .androidEmulators: .downloadsAgain
        case .largeFiles, .unusedApps, .oldDownloads, .archives: .yours
        }
    }

    /// Whether the row clears in one press (Clear) or lists its items to pick from (Review).
    var action: CleanupAction {
        switch self {
        case .appCaches, .logs, .xcodeBuildData, .packageCaches, .deviceSupport: .clear
        default: .review
        }
    }

    /// What happens to the items picked in Review: your own files go to the Trash; simulators and emulators are
    /// deleted through their tool, since the Trash would only keep a copy their tool no longer knows about.
    var reviewDisposal: ReviewDisposal {
        switch self {
        case .simulators, .androidEmulators: .deleteThroughTool
        default: .moveToTrash
        }
    }
}

enum CleanupAction: String, Sendable { case clear, review }
enum ReviewDisposal: String, Sendable { case moveToTrash, deleteThroughTool }

/// One thing a row would clean: a folder or file, or a simulator or emulator the tool deletes by its id.
struct CleanupItem: Identifiable, Sendable, Hashable {
    /// The path, or for a simulator its UDID and for an emulator its name.
    var id: String
    var name: String
    /// Space actually allocated on disk, hard links counted once.
    var bytes: Int64
    /// Shown under the name: "Last opened Aug 20", "Half-finished · January", "Project gone".
    var detail: String
    /// The file to show in Finder, if there is one.
    var url: URL?
    /// Last opened or used, for sorting and the detail line.
    var lastUsed: Date?
    /// Called out first in Review (installers and half-finished downloads), or pre-picked (unavailable simulators).
    var suggested = false
}

/// A row as measured: its size, its one-line consequence and, for Review rows, its items.
struct CleanupRow: Identifiable, Sendable, Equatable {
    var kind: CleanupKind
    var bytes: Int64
    /// The second line, e.g. "Rebuilt the next time you build · Cadence 4 GB".
    var detail: String
    var items: [CleanupItem]
    var id: CleanupKind { kind }

    static func == (a: CleanupRow, b: CleanupRow) -> Bool {
        a.kind == b.kind && a.bytes == b.bytes && a.detail == b.detail && a.items.map(\.id) == b.items.map(\.id)
    }
}

/// Everything the Storage page shows below the drive: rows per group, the Trash, and when it was measured.
struct CleanupReport: Sendable, Equatable {
    var rows: [CleanupRow] = []
    var trashBytes: Int64?
    var measured = Date.distantPast
    /// Rows macOS wouldn't let us read (the Trash without Full Disk Access).
    var needsFullDiskAccess = false

    func rows(in group: CleanupGroup) -> [CleanupRow] {
        rows.filter { $0.kind.group == group }.sorted { $0.bytes > $1.bytes }
    }
    /// What Clear rows would free now, for the "4.3 GB to clear now" caption.
    var clearableBytes: Int64 {
        rows.filter { $0.kind.action == .clear }.reduce(0) { $0 + $1.bytes }
    }
    /// The biggest row Clear can free in one press, for the low-space alert.
    var biggestClearable: CleanupRow? {
        rows.filter { $0.kind.action == .clear && $0.bytes > 0 }.max { $0.bytes < $1.bytes }
    }
}

/// What a clean did, for the result chip ("Freed 11 GB") and the log.
struct CleanupResult: Sendable, Equatable {
    var freed: Int64 = 0
    var removed: [String] = []
    /// Items left alone and why (open app, changed in the last hour, couldn't be removed).
    var skipped: [String] = []
    var movedToTrash = false
}

enum StorageFormat {
    /// "Zero KB", "820 MB", "4.3 GB", "127 GB": the prototype's sizes, decimal like Finder.
    static func bytes(_ b: Int64) -> String {
        let gb = Double(b) / 1e9
        if b <= 0 { return "Zero KB" }
        if gb >= 10 { return "\(Int(gb.rounded())) GB" }
        if gb >= 1 { return String(format: "%.1f GB", gb) }
        let mb = Double(b) / 1e6
        if mb >= 1 { return "\(Int(mb.rounded())) MB" }
        return "\(max(1, Int((Double(b) / 1e3).rounded()))) KB"
    }

    /// "yesterday", "3 weeks ago", "in July", "in March 2025": how Review says when something was last used.
    static func when(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        if days <= 0 { return "today" }
        if days == 1 { return "yesterday" }
        if days < 7 { return "\(days) days ago" }
        if days < 30 { let w = days / 7; return w == 1 ? "a week ago" : "\(w) weeks ago" }
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate(cal.component(.year, from: date) == cal.component(.year, from: now) ? "MMMM" : "MMMM yyyy")
        return "in \(f.string(from: date))"
    }
}
