import AppKit
import Darwin
import Foundation

/// The startup disk's split (as macOS's Storage settings names it) and the other drives, with Eject.
struct StartupDisk: Sendable, Equatable {
    var name = "Macintosh HD"
    var total: Int64 = 0
    /// What Finder and System Settings call available: free space plus what macOS can purge when it needs room.
    var available: Int64 = 0
    /// Space nothing is using.
    var free: Int64 = 0
    /// Cached files macOS removes on its own when space runs low (iCloud copies, caches it manages).
    var purgeable: Int64 { max(0, available - free) }
    /// Your apps and files: what the Data volume uses, less the purgeable part.
    var appsAndFiles: Int64 = 0
    /// The system, its snapshots, the recovery and VM volumes: the rest of the container.
    var macOS: Int64 { max(0, total - free - appsAndFiles - purgeable) }

    /// The bar's parts as fractions of the whole, in the prototype's order.
    var fractions: (apps: Double, macOS: Double, purgeable: Double) {
        guard total > 0 else { return (0, 0, 0) }
        let t = Double(total)
        return (Double(appsAndFiles) / t, Double(macOS) / t, Double(purgeable) / t)
    }

    static func read() -> StartupDisk {
        var d = StartupDisk()
        let root = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                         .volumeAvailableCapacityForImportantUsageKey, .volumeLocalizedNameKey]
        guard let v = try? root.resourceValues(forKeys: keys) else { return d }
        d.name = v.volumeLocalizedName ?? d.name
        d.total = Int64(v.volumeTotalCapacity ?? 0)
        d.free = Int64(v.volumeAvailableCapacity ?? 0)
        d.available = max(d.free, v.volumeAvailableCapacityForImportantUsage ?? 0)
        // The Data volume's own use; without it, everything used counts as apps and files.
        let dataUsed = spaceUsed("/System/Volumes/Data") ?? (d.total - d.free)
        d.appsAndFiles = max(0, dataUsed - d.purgeable)
        return d
    }

    /// An APFS volume's own used space (`ATTR_VOL_SPACEUSED`): the container's free space is shared by every volume
    /// in it, so this is the only way to tell the Data volume's part from the system's.
    static func spaceUsed(_ path: String) -> Int64? {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_SPACEUSED)
        // The reply: a UInt32 length, then the off_t packed straight after it (4-byte alignment, not Swift's 8).
        var buffer = [UInt8](repeating: 0, count: 16)
        let status = buffer.withUnsafeMutableBytes { raw in
            getattrlist(path, &list, raw.baseAddress, raw.count, 0)
        }
        guard status == 0 else { return nil }
        let used = buffer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) }
        return used > 0 ? used : nil
    }
}

/// A drive besides the startup disk: an external disk, a backup drive, a disk image.
struct Drive: Sendable, Equatable, Identifiable {
    var url: URL
    var name: String
    var total: Int64
    var available: Int64
    var ejectable: Bool
    var isStartup: Bool
    var id: String { url.path }

    static func all() -> [Drive] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
                                      .volumeAvailableCapacityKey, .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey,
                                      .volumeIsRootFileSystemKey, .volumeIsBrowsableKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.volumeIsBrowsable != false else { return nil }
            let root = v.volumeIsRootFileSystem == true
            let available = max(Int64(v.volumeAvailableCapacity ?? 0), v.volumeAvailableCapacityForImportantUsage ?? 0)
            return Drive(url: url, name: v.volumeLocalizedName ?? url.lastPathComponent, total: Int64(v.volumeTotalCapacity ?? 0),
                         available: available, ejectable: !root && (v.volumeIsEjectable == true || v.volumeIsRemovable == true || v.volumeIsInternal == false),
                         isStartup: root)
        }
        .sorted { ($0.isStartup ? 0 : 1, $0.name) < ($1.isStartup ? 0 : 1, $1.name) }
    }

    /// Ejects it the way Finder does. Fails (false) while an app has a file open on it.
    @MainActor func eject() -> Bool {
        (try? NSWorkspace.shared.unmountAndEjectDevice(at: url)) != nil
    }
}
