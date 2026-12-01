import Foundation

/// Whether Full Disk Access is allowed (Messages needs it). macOS has no API for asking, so it tries to open a file
/// only Full Disk Access can read: Messages' database, or the privacy database when there's no Messages history.
enum FullDiskAccess {
    static var granted: Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for rel in ["Library/Messages/chat.db", "Library/Application Support/com.apple.TCC/TCC.db"] {
            let path = home.appendingPathComponent(rel).path
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let fd = open(path, O_RDONLY)
            if fd >= 0 { close(fd); return true }
            return false
        }
        return false
    }
}
