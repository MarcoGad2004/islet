import Darwin
import Foundation

/// Measuring and removing files for the cleanup, with the safety rules in one place (StorageModel.swift has the
/// list). Everything here runs off the main thread, at utility priority, as the user: no helper, no root.
enum StorageFiles {
    static let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    static var library: URL { home.appendingPathComponent("Library", isDirectory: true) }

    /// Files changed this recently are left alone: something may be writing them now.
    static let quietFor: TimeInterval = 3600

    private static let keys: Set<URLResourceKey> = [
        .isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        .contentModificationDateKey, .volumeIdentifierKey, .linkCountKey, .isPackageKey,
    ]

    // MARK: Measuring

    /// The space a file or folder takes on disk: allocated size, hard links counted once, symlinks not followed,
    /// never crossing onto another volume, iCloud placeholders counted as nothing (they take no space).
    static func allocatedSize(of url: URL, cancelled: () -> Bool = { false }) -> Int64 {
        var seen = Set<FileIdentity>()
        return allocatedSize(of: url, seen: &seen, cancelled: cancelled)
    }

    /// Walks with `fts` (stat only, no Foundation objects per file: several times faster than a directory enumerator
    /// on folders like DerivedData or a simulator's hundred thousand files). Physical, so symlinks aren't followed, and
    /// `FTS_XDEV`, so it never crosses onto another volume.
    static func allocatedSize(of url: URL, seen: inout Set<FileIdentity>, cancelled: () -> Bool = { false }) -> Int64 {
        guard let root = strdup(url.path) else { return 0 }
        defer { free(root) }
        var paths: [UnsafeMutablePointer<CChar>?] = [root, nil]
        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else { return 0 }
        defer { fts_close(fts) }
        var total: Int64 = 0
        var n = 0
        while let entry = fts_read(fts) {
            n += 1
            if n % 4096 == 0, cancelled() { break }
            let info = Int32(entry.pointee.fts_info)
            guard info == FTS_F || info == FTS_DEFAULT, let st = entry.pointee.fts_statp?.pointee else { continue }
            if st.st_nlink > 1 {
                guard seen.insert(FileIdentity(device: st.st_dev, inode: st.st_ino)).inserted else { continue }
            }
            total += Int64(st.st_blocks) * 512
        }
        return total
    }

    private static func fileSize(_ url: URL, _ v: URLResourceValues, seen: inout Set<FileIdentity>) -> Int64 {
        if (v.linkCount ?? 1) > 1, let id = FileIdentity(url) {
            guard seen.insert(id).inserted else { return 0 }
        }
        return Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? 0)
    }

    /// A file's device and inode, to count hard links once.
    struct FileIdentity: Hashable, Sendable {
        let device: Int32
        let inode: UInt64
        init(device: Int32, inode: UInt64) {
            self.device = device
            self.inode = inode
        }
        init?(_ url: URL) {
            var s = stat()
            guard lstat(url.path, &s) == 0 else { return nil }
            device = s.st_dev
            inode = s.st_ino
        }
    }

    // MARK: What may be touched

    /// Whether `url` is inside `root` (both standardized, so "..": can't climb out).
    static func isInside(_ url: URL, _ root: URL) -> Bool {
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        let r = root.standardizedFileURL.resolvingSymlinksInPath().path
        return p == r || p.hasPrefix(r.hasSuffix("/") ? r : r + "/")
    }

    /// The checks every removal passes, whatever asked for it: inside the home folder, on the home folder's volume,
    /// not a symlink, not one of the folders macOS itself owns.
    static func mayRemove(_ url: URL) -> Bool {
        let url = url.standardizedFileURL
        guard isInside(url, home), url.path != home.path else { return false }
        guard let v = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .volumeIdentifierKey]),
              v.isSymbolicLink != true else { return false }
        if let mine = try? home.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier,
           let theirs = v.volumeIdentifier, "\(mine)" != "\(theirs)" { return false }
        // Never the top-level folders themselves (Library, Documents, Caches…), only things inside them.
        let protected = ["Library", "Library/Caches", "Library/Logs", "Library/Developer", "Library/Application Support",
                         "Library/Containers", "Library/Group Containers", "Library/Mobile Documents", "Documents",
                         "Desktop", "Downloads", "Pictures", "Movies", "Music", "Applications", ".Trash"]
        let relative = String(url.path.dropFirst(home.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if protected.contains(relative) { return false }
        // iCloud Drive and the Library's system folders are never cleaned here.
        if relative.hasPrefix("Library/Mobile Documents") || relative.hasPrefix("Library/CloudStorage") { return false }
        return true
    }

    /// An iCloud file that isn't on this Mac: reading it would download it, and it takes no space here.
    static func isDataless(_ url: URL) -> Bool {
        var s = stat()
        guard lstat(url.path, &s) == 0 else { return false }
        return s.st_flags & 0x4000_0000 != 0 // SF_DATALESS
    }

    // MARK: Removing

    /// Deletes everything inside or at `url` that has been quiet for `quietFor`, and the folders left empty. Returns
    /// what it freed. Something changed in the last hour, or that can't be removed, is skipped and named in `skipped`.
    /// `keepTop`: empty a folder but leave the folder itself (a cache folder an app expects to exist).
    static func delete(_ url: URL, keepTop: Bool = false, now: Date = Date(), skipped: inout [String]) -> Int64 {
        guard mayRemove(url) || (keepTop && isInside(url, home) && url.standardizedFileURL.path != home.path) else {
            skipped.append("\(url.path): not a place cleanup may touch")
            return 0
        }
        let fm = FileManager.default
        guard let top = try? url.resourceValues(forKeys: keys) else { return 0 }
        var seen = Set<FileIdentity>()
        if top.isDirectory != true || top.isSymbolicLink == true {
            if let changed = top.contentModificationDate, now.timeIntervalSince(changed) < quietFor {
                skipped.append("\(url.path): changed in the last hour")
                return 0
            }
            let size = top.isSymbolicLink == true ? 0 : fileSize(url, top, seen: &seen)
            do { try fm.removeItem(at: url); return size } catch { skipped.append("\(url.path): \(error.localizedDescription)"); return 0 }
        }
        // A whole folder quiet for the hour goes in one removal (fast for DerivedData's many thousand files).
        if !keepTop, newest(in: url, after: now.addingTimeInterval(-quietFor)) == nil {
            let size = allocatedSize(of: url, seen: &seen)
            do { try fm.removeItem(at: url); return size } catch { /* fall through to one at a time */ }
            seen.removeAll()
        }
        var freed: Int64 = 0
        var folders: [URL] = []
        guard let walker = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [],
                                         errorHandler: { _, _ in true }) else { return 0 }
        var touchedRecently = 0
        for case let child as URL in walker {
            guard let v = try? child.resourceValues(forKeys: keys) else { continue }
            if v.isDirectory == true && v.isSymbolicLink != true { folders.append(child); continue }
            if let changed = v.contentModificationDate, now.timeIntervalSince(changed) < quietFor { touchedRecently += 1; continue }
            let size = v.isSymbolicLink == true ? 0 : fileSize(child, v, seen: &seen)
            if (try? fm.removeItem(at: child)) != nil { freed += size }
        }
        if touchedRecently > 0 { skipped.append("\(url.path): \(touchedRecently) files changed in the last hour") }
        // Deepest first, so a folder is empty by the time it's reached; only empty ones go.
        for folder in folders.sorted(by: { $0.path.count > $1.path.count }) {
            if (try? fm.contentsOfDirectory(atPath: folder.path))?.isEmpty == true { try? fm.removeItem(at: folder) }
        }
        if !keepTop, (try? fm.contentsOfDirectory(atPath: url.path))?.isEmpty == true { try? fm.removeItem(at: url) }
        return freed
    }

    /// The first file under `url` changed after `date`, if any (stops at the first).
    static func newest(in url: URL, after date: Date) -> URL? {
        guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.contentModificationDateKey],
                                                          options: [], errorHandler: { _, _ in true }) else { return nil }
        for case let child as URL in walker {
            if let d = try? child.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d > date {
                return child
            }
        }
        return nil
    }

    /// Moves your own files to the Trash (Finder's Put Back works). Returns the ones moved and their size.
    static func moveToTrash(_ urls: [URL], skipped: inout [String]) -> (moved: [URL], bytes: Int64) {
        var moved: [URL] = []
        var bytes: Int64 = 0
        for url in urls {
            guard isInside(url, home) || url.path.hasPrefix("/Applications/") else { skipped.append("\(url.path): outside your folders"); continue }
            let size = allocatedSize(of: url)
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                moved.append(url)
                bytes += size
            } catch {
                skipped.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return (moved, bytes)
    }

    /// The children of a folder (not hidden ones), or nothing if it isn't there or can't be read.
    static func children(_ url: URL, hidden: Bool = false) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys),
                                                     options: hidden ? [] : [.skipsHiddenFiles])) ?? []
    }

    static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}
