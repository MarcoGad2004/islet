import Foundation

/// Core ML compiles the face models for the Neural Engine the first time they load and keeps the result in
/// ~/Library/Caches/<bundle ID>/com.apple.e5rt.e5bundlecache. It keeps one per copy of the model it has seen, and
/// every new build of the app is a new copy, so the old ones piled up: 690 MB on the owner's Mac by 1.7.6, almost all
/// of it for builds long gone. When the app has changed since the last launch, the old cache goes, before anything
/// loads a model; Core ML compiles the current build's again on the first face scan (a second or two, once).
enum ModelCacheCleanup {
    private static let signatureKey = "modelCacheBuildSignature"

    static var cacheFolder: URL? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(id, isDirectory: true)
            .appendingPathComponent("com.apple.e5rt.e5bundlecache", isDirectory: true)
    }

    /// This build: its version, its test-build label and when its executable was written, so a rebuilt test copy
    /// with the same version counts as new too.
    static var buildSignature: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        let label = info["IsletBuildLabel"] as? String ?? ""
        let written = Bundle.main.executableURL
            .flatMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            .map { String(Int($0.timeIntervalSince1970)) } ?? ""
        return [version, build, label, written].joined(separator: "|")
    }

    /// Call first thing at launch. The folder is renamed out of Core ML's way at once (one rename, instant) and the
    /// renamed copy is deleted in the background, so launch doesn't wait on hundreds of megabytes.
    static func runAtLaunch(defaults: UserDefaults = .standard) {
        // Not when the tests run inside the app: they'd clear the installed copy's cache.
        guard NSClassFromString("XCTestCase") == nil else { return }
        let signature = buildSignature
        guard defaults.string(forKey: signatureKey) != signature else { return }
        defaults.set(signature, forKey: signatureKey)
        guard let folder = cacheFolder, FileManager.default.fileExists(atPath: folder.path) else { return }
        let doomed = folder.deletingLastPathComponent().appendingPathComponent("e5rt-old-\(UUID().uuidString)", isDirectory: true)
        guard (try? FileManager.default.moveItem(at: folder, to: doomed)) != nil else { return }
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.removeItem(at: doomed)
        }
        // Leftovers from a launch that quit before its delete finished.
        DispatchQueue.global(qos: .utility).async {
            let parent = folder.deletingLastPathComponent()
            for name in (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? [] where name.hasPrefix("e5rt-old-") {
                let url = parent.appendingPathComponent(name)
                if url != doomed { try? FileManager.default.removeItem(at: url) }
            }
        }
    }
}
