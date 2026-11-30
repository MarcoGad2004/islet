import AppKit
import Observation

/// The icons of iPhone apps whose notifications are mirrored to the Mac (2.0, owner 2026-11-30). macOS's banner only
/// names the app, and an iPhone-only app has no icon on the Mac, so the icon is looked up once in Apple's public App
/// Store search by the app's exact name, downloaded, and kept in Application Support. Only the app's name is sent.
/// Offline, or with no app of exactly that name, the notification keeps the iPhone glyph (as in 1.7.6), and the name
/// isn't asked again for a day.
@MainActor @Observable
final class IPhoneAppIcons {
    static let shared = IPhoneAppIcons()

    /// Icons found so far, by the app's name as the banner shows it.
    private(set) var icons: [String: NSImage] = [:]
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private var missed: [String: Date] = [:]

    nonisolated private static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Islet/iPhone app icons", isDirectory: true)
    }()

    /// The icon for this iPhone app, if known; otherwise it's looked up in the background and shows when it arrives.
    func icon(for app: String) -> NSImage? {
        let name = app.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        if let i = icons[name] { return i }
        lookUp(name) // not here: this is called while views draw, so the icon arrives on the next turn
        return nil
    }

    nonisolated private static func file(_ name: String) -> URL {
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return folder.appendingPathComponent(safe + ".png")
    }

    private func lookUp(_ name: String) {
        guard !asking.contains(name) else { return }
        if let m = missed[name], Date().timeIntervalSince(m) < 24 * 3600 { return }
        asking.insert(name)
        Task {
            var image = await Self.saved(name)
            if image == nil { image = await Self.fetch(name) }
            asking.remove(name)
            if let image { icons[name] = image } else { missed[name] = Date() }
        }
    }

    nonisolated private static func saved(_ name: String) async -> NSImage? { NSImage(contentsOf: file(name)) }

    /// Apple's search: the first iPhone app named exactly `name`, and its 512 pt artwork.
    nonisolated private static func fetch(_ name: String) async -> NSImage? {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [URLQueryItem(name: "term", value: name), URLQueryItem(name: "entity", value: "software"),
                        URLQueryItem(name: "limit", value: "10")]
        guard let url = c.url,
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 6)),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return nil }
        guard let hit = results.first(where: { ($0["trackName"] as? String)?.caseInsensitiveCompare(name) == .orderedSame }),
              let art = (hit["artworkUrl512"] ?? hit["artworkUrl100"]) as? String,
              let artURL = URL(string: art),
              let (png, _) = try? await URLSession.shared.data(for: URLRequest(url: artURL, timeoutInterval: 6)),
              let raw = NSImage(data: png) else { return nil }
        // App Store artwork is a square; the Mac draws app icons rounded, so it gets the same continuous corners.
        let image = rounded(raw)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let out = rep.representation(using: .png, properties: [:]) {
            try? out.write(to: file(name))
        }
        return image
    }

    nonisolated private static func rounded(_ image: NSImage) -> NSImage {
        let side: CGFloat = 128
        let out = NSImage(size: NSSize(width: side, height: side))
        out.lockFocus()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: side, height: side), xRadius: side * 0.225, yRadius: side * 0.225).addClip()
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        out.unlockFocus()
        return out
    }
}
