import CoreServices
import Foundation

/// Finds and measures what each Clean up row would clean. Only ever reads, and only the fixed places each row names;
/// it walks the home folder only to find large files to show. Runs when the Storage page opens (and on Refresh), at
/// utility priority, never on a timer.
struct StorageScanner: Sendable {
    /// Bundle IDs of the apps open now: their caches and data are left alone.
    var runningApps: Set<String>
    /// Dynamic Peninsula's own bundle ID: its caches are its own business (see `ModelCacheCleanup`).
    var ownBundleID: String
    var now = Date()

    private var home: URL { StorageFiles.home }
    private var library: URL { StorageFiles.library }

    /// Settings > Mac Stats > "Developer cleanup" (on by default): the Developer rows, when their tools are here.
    static let developerCleanupKey = "storageDeveloperCleanup"
    static var developerCleanupOn: Bool { UserDefaults.standard.object(forKey: developerCleanupKey) as? Bool ?? true }

    // MARK: Locations

    /// The caches the Developer rows own, so App caches doesn't count them twice.
    static let developerCacheNames: Set<String> = [
        "com.apple.dt.Xcode", "org.swift.swiftpm", "CocoaPods", "Homebrew", "pip", "Yarn", "pnpm", "node-gyp",
        "JetBrains", "Google/AndroidStudio", "com.apple.dt.instruments",
    ]

    var xcodeFolder: URL { library.appendingPathComponent("Developer/Xcode") }
    var derivedData: URL { xcodeFolder.appendingPathComponent("DerivedData") }
    var archivesFolder: URL { xcodeFolder.appendingPathComponent("Archives") }

    /// Xcode's caches beyond DerivedData: SwiftUI previews and Xcode's own cache. All rebuild themselves.
    var xcodeCaches: [URL] {
        [xcodeFolder.appendingPathComponent("UserData/Previews"), library.appendingPathComponent("Caches/com.apple.dt.Xcode")]
    }

    /// Package managers' download caches: everything here is fetched again when a build needs it.
    var packageCaches: [(name: String, url: URL)] {
        [("Swift packages", library.appendingPathComponent("Caches/org.swift.swiftpm")),
         ("CocoaPods", library.appendingPathComponent("Caches/CocoaPods")),
         ("Homebrew", library.appendingPathComponent("Caches/Homebrew")),
         ("npm", home.appendingPathComponent(".npm/_cacache")),
         ("Yarn", library.appendingPathComponent("Caches/Yarn")),
         ("pnpm", library.appendingPathComponent("pnpm/store")),
         ("pip", library.appendingPathComponent("Caches/pip")),
         ("Gradle", home.appendingPathComponent(".gradle/caches")),
         ("Gradle", home.appendingPathComponent(".gradle/wrapper/dists")),
         ("Maven", home.appendingPathComponent(".m2/repository")),
         ("Kotlin/Native", home.appendingPathComponent(".konan/cache")),
         ("Kotlin/Native", home.appendingPathComponent(".konan/dependencies"))]
    }

    var deviceSupportFolders: [URL] {
        ["iOS", "watchOS", "tvOS", "visionOS", "xrOS"].map { xcodeFolder.appendingPathComponent("\($0) DeviceSupport") }
    }

    // MARK: Scanning

    /// Measures every row (Developer rows only where their tool has left something). `cancelled` is checked often.
    func scan(cancelled: @escaping @Sendable () -> Bool = { false }) -> CleanupReport {
        var report = CleanupReport()
        let builders: [(CleanupKind, () -> CleanupRow?)] = [
            (.appCaches, appCaches), (.logs, logs), (.oldDownloads, oldDownloads),
            (.unusedApps, unusedApps), (.largeFiles, { largeFiles(cancelled: cancelled) }),
            (.xcodeBuildData, xcodeBuildData), (.deviceSupport, deviceSupport), (.packageCaches, packageCachesRow),
            (.simulators, simulators), (.androidEmulators, androidEmulators), (.archives, archives),
        ]
        let developer = Self.developerCleanupOn
        for (kind, build) in builders {
            if cancelled() { break }
            if kind.group == .developer, !developer { continue }
            if let row = build() { report.rows.append(row) }
        }
        let trash = home.appendingPathComponent(".Trash")
        if FileManager.default.isReadableFile(atPath: trash.path), (try? FileManager.default.contentsOfDirectory(atPath: trash.path)) != nil {
            report.trashBytes = StorageFiles.allocatedSize(of: trash, cancelled: cancelled)
        } else {
            report.needsFullDiskAccess = true
        }
        report.measured = now
        return report
    }

    /// Re-measures one row (after a Clear or a Review), the rest left as they were.
    func row(_ kind: CleanupKind) -> CleanupRow? {
        switch kind {
        case .appCaches: appCaches()
        case .logs: logs()
        case .oldDownloads: oldDownloads()
        case .unusedApps: unusedApps()
        case .largeFiles: largeFiles(cancelled: { false })
        case .xcodeBuildData: xcodeBuildData()
        case .deviceSupport: deviceSupport()
        case .packageCaches: packageCachesRow()
        case .simulators: simulators()
        case .androidEmulators: androidEmulators()
        case .archives: archives()
        }
    }

    // MARK: Everyone

    /// ~/Library/Caches per app, biggest first. Not macOS's own (com.apple.*), not an open app's, not ours, and not
    /// the ones a Developer row owns.
    func appCacheItems() -> [CleanupItem] {
        let caches = library.appendingPathComponent("Caches")
        return StorageFiles.children(caches).compactMap { url -> CleanupItem? in
            let name = url.lastPathComponent
            guard !name.hasPrefix("com.apple."), name != ownBundleID, !Self.developerCacheNames.contains(name),
                  !belongsToRunningApp(name) else { return nil }
            let bytes = StorageFiles.allocatedSize(of: url)
            guard bytes > 0 else { return nil }
            return CleanupItem(id: url.path, name: Self.displayName(forCache: name), bytes: bytes, detail: "", url: url)
        }.sorted { $0.bytes > $1.bytes }
    }

    func appCaches() -> CleanupRow? {
        let items = appCacheItems()
        let total = items.reduce(0) { $0 + $1.bytes }
        let top = items.prefix(2).map { "\($0.name) \(StorageFormat.bytes($0.bytes))" }.joined(separator: ", ")
        return CleanupRow(kind: .appCaches, bytes: total,
                          detail: top.isEmpty ? "Apps rebuild these as needed" : "Apps rebuild these as needed · \(top)", items: items)
    }

    /// Logs and crash reports older than 30 days, in ~/Library/Logs.
    func logItems() -> [CleanupItem] {
        let logs = library.appendingPathComponent("Logs")
        let cutoff = now.addingTimeInterval(-30 * 86400)
        var out: [CleanupItem] = []
        guard let walker = FileManager.default.enumerator(at: logs, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .totalFileAllocatedSizeKey],
                                                          options: [.skipsHiddenFiles], errorHandler: { _, _ in true }) else { return [] }
        for case let url as URL in walker {
            guard let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .totalFileAllocatedSizeKey]),
                  v.isRegularFile == true, let changed = v.contentModificationDate, changed < cutoff else { continue }
            out.append(CleanupItem(id: url.path, name: url.lastPathComponent, bytes: Int64(v.totalFileAllocatedSize ?? 0), detail: "", url: url, lastUsed: changed))
        }
        return out
    }

    func logs() -> CleanupRow? {
        let items = logItems()
        return CleanupRow(kind: .logs, bytes: items.reduce(0) { $0 + $1.bytes }, detail: "Older than 30 days", items: items)
    }

    /// Downloads not opened in 30 days, installers and half-finished downloads first.
    func oldDownloads() -> CleanupRow? {
        let downloads = home.appendingPathComponent("Downloads")
        let cutoff = now.addingTimeInterval(-30 * 86400)
        let partial: Set<String> = ["crdownload", "download", "part", "opdownload", "partial"]
        let installers: Set<String> = ["dmg", "pkg", "mpkg", "xip", "iso"]
        let installed = installedAppNames()
        var items: [CleanupItem] = []
        for url in StorageFiles.children(downloads) {
            guard !StorageFiles.isDataless(url) else { continue }
            let used = Self.lastUsed(url)
            guard (used ?? .distantPast) < cutoff else { continue }
            let ext = url.pathExtension.lowercased()
            var detail = used.map { "Last opened \(StorageFormat.when($0, now: now))" } ?? "Never opened"
            var suggested = false
            if partial.contains(ext) {
                detail = "Half-finished · \(StorageFormat.when(Self.created(url) ?? now, now: now))"
                suggested = true
            } else if installers.contains(ext) || ext == "zip" {
                let stem = url.deletingPathExtension().lastPathComponent.lowercased()
                if let app = installed.first(where: { stem.hasPrefix($0) && $0.count >= 3 }) {
                    detail = "\(app.capitalized) is installed"
                    suggested = true
                } else if installers.contains(ext) {
                    detail = "Installer · \(detail)"
                    suggested = true
                }
            }
            let bytes = StorageFiles.allocatedSize(of: url)
            items.append(CleanupItem(id: url.path, name: url.lastPathComponent, bytes: bytes, detail: detail, url: url, lastUsed: used, suggested: suggested))
        }
        items.sort { ($0.suggested ? 1 : 0, $0.bytes) > ($1.suggested ? 1 : 0, $1.bytes) }
        return CleanupRow(kind: .oldDownloads, bytes: items.reduce(0) { $0 + $1.bytes },
                          detail: "Installers and half-finished downloads first", items: items)
    }

    /// Apps in /Applications and ~/Applications not opened in 6 months. Not Apple's, not open ones, not this app.
    func unusedApps() -> CleanupRow? {
        let cutoff = now.addingTimeInterval(-182 * 86400)
        var items: [CleanupItem] = []
        for app in applications() {
            guard let bundle = Bundle(url: app), let id = bundle.bundleIdentifier,
                  !id.hasPrefix("com.apple."), id != ownBundleID, !runningApps.contains(id) else { continue }
            // Never opened through Launch Services: go by when it arrived instead.
            let used = Self.lastUsed(app)
            let since = used ?? Self.added(app) ?? Self.created(app)
            guard let since, since < cutoff else { continue }
            let bytes = StorageFiles.allocatedSize(of: app)
            let name = app.deletingPathExtension().lastPathComponent
            items.append(CleanupItem(id: app.path, name: name, bytes: bytes,
                                     detail: used.map { "Last opened \(StorageFormat.when($0, now: now))" } ?? "Not opened since \(StorageFormat.when(since, now: now).replacingOccurrences(of: "in ", with: ""))",
                                     url: app, lastUsed: used))
        }
        items.sort { $0.bytes > $1.bytes }
        return CleanupRow(kind: .unusedApps, bytes: items.reduce(0) { $0 + $1.bytes }, detail: "Not opened in 6 months", items: items)
    }

    /// Files and packages over 1 GB not opened in 3 months, anywhere in the home folder outside Library, plus the
    /// usual virtual machine folders. Photos and Music libraries are macOS's to manage, and iCloud placeholders take
    /// no space, so neither is listed.
    func largeFiles(cancelled: () -> Bool) -> CleanupRow? {
        let minimum: Int64 = 1_000_000_000
        let cutoff = now.addingTimeInterval(-91 * 86400)
        let skipNames: Set<String> = ["Library", ".Trash", "node_modules", ".git", "Photos Library.photoslibrary", "Music", "Pictures/Photos Library.photoslibrary"]
        let skipExtensions: Set<String> = ["photoslibrary", "musiclibrary", "tvlibrary", "photolibrary"]
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .contentModificationDateKey]
        var roots: [URL] = [home]
        // Virtual machine apps that keep their machines inside Library.
        roots += [library.appendingPathComponent("Containers/com.utmapp.UTM/Data/Documents"),
                  library.appendingPathComponent("Parallels")].filter { StorageFiles.exists($0) }
        var items: [CleanupItem] = []
        var n = 0
        for root in roots {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles],
                                             errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in walker {
                n += 1
                if n % 2000 == 0, cancelled() { return nil }
                if root == home, walker.level == 1, skipNames.contains(url.lastPathComponent) { walker.skipDescendants(); continue }
                if skipNames.contains(url.lastPathComponent) || skipExtensions.contains(url.pathExtension.lowercased()) {
                    walker.skipDescendants(); continue
                }
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isSymbolicLink != true else { continue }
                let bytes: Int64
                if v.isDirectory == true {
                    // A package (a .vmwarevm, a .utm, an app) counts as one thing.
                    guard v.isPackage == true else { continue }
                    walker.skipDescendants()
                    bytes = StorageFiles.allocatedSize(of: url, cancelled: cancelled)
                } else {
                    bytes = Int64(v.totalFileAllocatedSize ?? 0)
                }
                guard bytes >= minimum, url.pathExtension != "app" else { continue }
                let used = Self.lastUsed(url) ?? v.contentModificationDate
                guard (used ?? .distantPast) < cutoff else { continue }
                let place = url.deletingLastPathComponent().path.replacingOccurrences(of: home.path, with: "~")
                items.append(CleanupItem(id: url.path, name: url.lastPathComponent, bytes: bytes,
                                         detail: "\(used.map { "Last opened \(StorageFormat.when($0, now: now))" } ?? "Never opened") · \(place)",
                                         url: url, lastUsed: used))
            }
        }
        items.sort { $0.bytes > $1.bytes }
        return CleanupRow(kind: .largeFiles, bytes: items.reduce(0) { $0 + $1.bytes }, detail: "Over 1 GB, not opened in 3 months", items: items)
    }

    // MARK: Developer

    /// DerivedData per project (each folder's info.plist names its workspace; a gone one says so), plus Xcode's
    /// previews and cache. Hidden when there's no DerivedData at all.
    func xcodeBuildItems() -> [CleanupItem] {
        var items: [CleanupItem] = StorageFiles.children(derivedData).compactMap { url in
            let bytes = StorageFiles.allocatedSize(of: url)
            guard bytes > 0 else { return nil }
            let info = NSDictionary(contentsOf: url.appendingPathComponent("info.plist"))
            let workspace = info?["WorkspacePath"] as? String
            let name = workspace.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
                ?? url.lastPathComponent.components(separatedBy: "-").dropLast().joined(separator: "-")
            let gone = workspace.map { !FileManager.default.fileExists(atPath: $0) } ?? false
            return CleanupItem(id: url.path, name: name.isEmpty ? url.lastPathComponent : name, bytes: bytes,
                               detail: gone ? "Project gone" : "", url: url)
        }
        for url in xcodeCaches where StorageFiles.exists(url) {
            let bytes = StorageFiles.allocatedSize(of: url)
            if bytes > 0 { items.append(CleanupItem(id: url.path, name: url.lastPathComponent == "Previews" ? "SwiftUI previews" : "Xcode cache", bytes: bytes, detail: "", url: url)) }
        }
        return items.sorted { $0.bytes > $1.bytes }
    }

    func xcodeBuildData() -> CleanupRow? {
        guard StorageFiles.exists(derivedData) || xcodeCaches.contains(where: StorageFiles.exists) else { return nil }
        let items = xcodeBuildItems()
        let top = items.first.map { " · \($0.name) \(StorageFormat.bytes($0.bytes))" } ?? ""
        return CleanupRow(kind: .xcodeBuildData, bytes: items.reduce(0) { $0 + $1.bytes },
                          detail: "Rebuilt the next time you build\(top)", items: items)
    }

    /// Device support for every OS version but the newest of each platform.
    func deviceSupportItems() -> [CleanupItem] {
        var items: [CleanupItem] = []
        for folder in deviceSupportFolders {
            let versions = StorageFiles.children(folder)
            // "26.1 (23B85)", or "iPhone17,1 26.1 (23B85)" in newer Xcodes: sort by the version number in it.
            let sorted = versions.sorted { Self.versionKey($0.lastPathComponent).lexicographicallyPrecedes(Self.versionKey($1.lastPathComponent)) }
            for old in sorted.dropLast() {
                let bytes = StorageFiles.allocatedSize(of: old)
                let platform = folder.lastPathComponent.replacingOccurrences(of: " DeviceSupport", with: "")
                items.append(CleanupItem(id: old.path, name: "\(platform) \(old.lastPathComponent)", bytes: bytes, detail: "", url: old))
            }
        }
        return items
    }

    func deviceSupport() -> CleanupRow? {
        guard deviceSupportFolders.contains(where: StorageFiles.exists) else { return nil }
        let items = deviceSupportItems()
        guard !items.isEmpty else { return nil }
        return CleanupRow(kind: .deviceSupport, bytes: items.reduce(0) { $0 + $1.bytes },
                          detail: "Older versions · Xcode copies them again when a device on that version connects", items: items)
    }

    func packageCacheItems() -> [CleanupItem] {
        var byName: [String: CleanupItem] = [:]
        for (name, url) in packageCaches where StorageFiles.exists(url) {
            let bytes = StorageFiles.allocatedSize(of: url)
            var item = byName[name] ?? CleanupItem(id: name, name: name, bytes: 0, detail: "", url: url)
            item.bytes += bytes
            byName[name] = item
        }
        return byName.values.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
    }

    func packageCachesRow() -> CleanupRow? {
        guard packageCaches.contains(where: { StorageFiles.exists($0.url) }) else { return nil }
        let items = packageCacheItems()
        let names = items.prefix(2).map(\.name)
        let who = names.isEmpty ? "Package managers" : ListFormatter.localizedString(byJoining: names)
        return CleanupRow(kind: .packageCaches, bytes: items.reduce(0) { $0 + $1.bytes },
                          detail: "\(who) download these again", items: items)
    }

    /// Every simulator, biggest first; unavailable ones (their runtime is gone) are picked already.
    func simulators() -> CleanupRow? {
        let devices = library.appendingPathComponent("Developer/CoreSimulator/Devices")
        guard StorageFiles.exists(devices), let sims = StorageTools.simulators() else { return nil }
        var nearEmpty = 0
        var items: [CleanupItem] = sims.compactMap { sim in
            guard !sim.booted else { return nil }
            let path = sim.dataPath.map { URL(fileURLWithPath: $0).deletingLastPathComponent() } ?? devices.appendingPathComponent(sim.udid)
            let bytes = StorageFiles.allocatedSize(of: path)
            if bytes < 50_000_000 { nearEmpty += 1 }
            let when = sim.lastBooted.map { "Booted \(StorageFormat.when($0, now: now))" } ?? "Never booted"
            return CleanupItem(id: sim.udid, name: sim.name, bytes: bytes,
                               detail: sim.isAvailable ? "\(sim.runtime) · \(when)" : "\(sim.runtime) is no longer installed",
                               url: path, lastUsed: sim.lastBooted, suggested: !sim.isAvailable)
        }
        items.sort { $0.bytes > $1.bytes }
        guard !items.isEmpty else { return nil }
        var detail = "\(items.count) devices"
        if nearEmpty > 0 { detail += ", \(nearEmpty) near-empty" }
        detail += " · Xcode can make them again"
        return CleanupRow(kind: .simulators, bytes: items.reduce(0) { $0 + $1.bytes }, detail: detail, items: items)
    }

    /// Android emulators by last use.
    func androidEmulators() -> CleanupRow? {
        let folder = StorageTools.avdFolder
        let avds = StorageFiles.children(folder).filter { $0.pathExtension == "avd" }
        guard !avds.isEmpty else { return nil }
        let items: [CleanupItem] = avds.map { avd in
            let name = avd.deletingPathExtension().lastPathComponent
            let used = (try? avd.appendingPathComponent("userdata-qemu.img").resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? (try? avd.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return CleanupItem(id: name, name: name.replacingOccurrences(of: "_", with: " "), bytes: StorageFiles.allocatedSize(of: avd),
                               detail: used.map { "Used \(StorageFormat.when($0, now: now))" } ?? "", url: avd, lastUsed: used)
        }.sorted { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
        return CleanupRow(kind: .androidEmulators, bytes: items.reduce(0) { $0 + $1.bytes },
                          detail: "\(items.count) emulator\(items.count == 1 ? "" : "s") · by last use", items: items)
    }

    /// Xcode archives per app and version; all but the newest of each app are suggested.
    func archives() -> CleanupRow? {
        guard StorageFiles.exists(archivesFolder) else { return nil }
        var items: [CleanupItem] = []
        for day in StorageFiles.children(archivesFolder) {
            for archive in StorageFiles.children(day) where archive.pathExtension == "xcarchive" {
                let info = NSDictionary(contentsOf: archive.appendingPathComponent("Info.plist"))
                let props = info?["ApplicationProperties"] as? [String: Any]
                let app = info?["Name"] as? String ?? archive.deletingPathExtension().lastPathComponent
                let version = props?["CFBundleShortVersionString"] as? String
                let build = props?["CFBundleVersion"] as? String
                let created = info?["CreationDate"] as? Date
                let label = [app, version, build.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
                items.append(CleanupItem(id: archive.path, name: label, bytes: StorageFiles.allocatedSize(of: archive),
                                         detail: created.map { "Archived \(StorageFormat.when($0, now: now))" } ?? "",
                                         url: archive, lastUsed: created))
            }
        }
        guard !items.isEmpty else { return nil }
        // The newest archive of each app stays unpicked: it reads that version's crash reports.
        let newest = Dictionary(grouping: items, by: { $0.name.components(separatedBy: " ").first ?? $0.name })
            .compactMapValues { $0.max { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }?.id }
        let keep = Set(newest.values)
        items = items.map { var i = $0; i.suggested = !keep.contains(i.id); if keep.contains(i.id) { i.detail += i.detail.isEmpty ? "Newest" : " · Newest" }; return i }
        items.sort { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        return CleanupRow(kind: .archives, bytes: items.reduce(0) { $0 + $1.bytes },
                          detail: "Keep the newest of each release to read crash reports", items: items)
    }

    // MARK: Helpers

    private func belongsToRunningApp(_ cacheName: String) -> Bool {
        runningApps.contains(cacheName) || runningApps.contains { $0.lowercased() == cacheName.lowercased() }
    }

    private func applications() -> [URL] {
        let roots = [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
        var out: [URL] = []
        for root in roots {
            for url in StorageFiles.children(root) {
                if url.pathExtension == "app" { out.append(url) }
                // One folder deep (Utilities, "Adobe Photoshop 2026" and the like).
                else if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    out += StorageFiles.children(url).filter { $0.pathExtension == "app" }
                }
            }
        }
        return out
    }

    private func installedAppNames() -> [String] {
        applications().map { $0.deletingPathExtension().lastPathComponent.lowercased().replacingOccurrences(of: " ", with: "") }
    }

    /// Spotlight's last-used date (what Finder's "Last opened" shows), if it has one.
    static func lastUsed(_ url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    static func added(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
    }

    static func created(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }

    /// "com.google.Chrome" -> "Chrome", "Google" -> "Google", "com.spotify.client" -> "Spotify".
    static func displayName(forCache name: String) -> String {
        let parts = name.split(separator: ".")
        guard parts.count >= 3 else { return name }
        let generic: Set<String> = ["client", "app", "mac", "macos", "desktop", "helper", "osx"]
        let pick = parts.reversed().first { !generic.contains($0.lowercased()) } ?? parts.last!
        let word = String(pick)
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    /// The numbers in a device support folder's name, to sort "9.3" before "10.0".
    static func versionKey(_ name: String) -> [Int] {
        let version = name.split(separator: " ").first { $0.first?.isNumber == true && $0.contains(".") } ?? Substring(name)
        return version.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
    }
}
