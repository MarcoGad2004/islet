import Foundation

/// The developer tools the cleanup goes through, so their own records stay right: `simctl` for simulators,
/// `avdmanager` for Android emulators (when it's there). Each is only run when its tool is installed: `xcrun` on a Mac
/// without the developer tools would offer to install them instead.
enum StorageTools {
    struct Run: Sendable {
        var status: Int32
        var output: Data
    }

    /// Runs a tool and waits for it, giving up after `timeout`. Its output only; errors are thrown away.
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 60) -> Run? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        p.qualityOfService = .utility
        guard (try? p.run()) != nil else { return nil }
        let deadline = DispatchTime.now() + timeout
        let reader = DispatchQueue(label: "storage.tool.read")
        let done = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        reader.async {
            box.data = out.fileHandleForReading.readDataToEndOfFile()
            done.signal()
        }
        if done.wait(timeout: deadline) == .timedOut {
            p.terminate()
            return nil
        }
        p.waitUntilExit()
        return Run(status: p.terminationStatus, output: box.data)
    }

    // MARK: Xcode

    /// Whether Xcode (not just the command line tools) is selected, so `xcrun simctl` works without a prompt.
    static var hasXcode: Bool {
        guard let r = run("/usr/bin/xcode-select", ["-p"], timeout: 5), r.status == 0 else { return false }
        let path = String(decoding: r.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasSuffix(".app/Contents/Developer") && FileManager.default.fileExists(atPath: path)
    }

    struct Simulator: Sendable {
        var udid: String
        var name: String
        var runtime: String
        var dataPath: String?
        var isAvailable: Bool
        var lastBooted: Date?
        var booted: Bool
    }

    /// Every simulator `simctl` knows, with its runtime ("iOS 26.1") and when it was last booted.
    static func simulators() -> [Simulator]? {
        guard hasXcode, let r = run("/usr/bin/xcrun", ["simctl", "list", "devices", "--json"], timeout: 30), r.status == 0,
              let json = try? JSONSerialization.jsonObject(with: r.output) as? [String: Any],
              let devices = json["devices"] as? [String: [[String: Any]]] else { return nil }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        var out: [Simulator] = []
        for (runtimeID, list) in devices {
            let runtime = runtimeName(runtimeID)
            for d in list {
                guard let udid = d["udid"] as? String, let name = d["name"] as? String else { continue }
                out.append(Simulator(udid: udid, name: name, runtime: runtime, dataPath: d["dataPath"] as? String,
                                     isAvailable: d["isAvailable"] as? Bool ?? true,
                                     lastBooted: (d["lastBootedAt"] as? String).flatMap { iso.date(from: $0) },
                                     booted: (d["state"] as? String) == "Booted"))
            }
        }
        return out
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-26-1" -> "iOS 26.1".
    static func runtimeName(_ id: String) -> String {
        guard let last = id.split(separator: ".").last else { return id }
        let parts = last.split(separator: "-")
        guard let os = parts.first else { return String(last) }
        let version = parts.dropFirst().joined(separator: ".")
        return version.isEmpty ? String(os) : "\(os) \(version)"
    }

    /// Deletes one simulator through `simctl`; a booted one is left alone.
    static func deleteSimulator(_ udid: String) -> Bool {
        guard UUID(uuidString: udid) != nil else { return false }
        return run("/usr/bin/xcrun", ["simctl", "delete", udid], timeout: 120)?.status == 0
    }

    // MARK: Android

    static var androidHome: URL {
        if let env = ProcessInfo.processInfo.environment["ANDROID_HOME"] { return URL(fileURLWithPath: env) }
        return StorageFiles.library.appendingPathComponent("Android/sdk")
    }

    static var avdFolder: URL {
        if let env = ProcessInfo.processInfo.environment["ANDROID_AVD_HOME"] { return URL(fileURLWithPath: env) }
        return StorageFiles.home.appendingPathComponent(".android/avd")
    }

    /// `avdmanager`, from the SDK's command line tools, if they're installed.
    static var avdmanager: String? {
        let candidates = [androidHome.appendingPathComponent("cmdline-tools/latest/bin/avdmanager").path,
                          androidHome.appendingPathComponent("tools/bin/avdmanager").path]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Deletes an emulator: through `avdmanager` when it's installed (it needs Java, so a failure falls back), else its
    /// `.avd` folder and `.ini`, which is all `avdmanager delete avd` removes.
    static func deleteEmulator(_ name: String, skipped: inout [String]) -> Int64 {
        guard !name.contains("/"), !name.hasPrefix(".") else { return 0 }
        let folder = avdFolder.appendingPathComponent("\(name).avd")
        let ini = avdFolder.appendingPathComponent("\(name).ini")
        let size = StorageFiles.allocatedSize(of: folder)
        if let tool = avdmanager, run(tool, ["delete", "avd", "-n", name], timeout: 60)?.status == 0,
           !StorageFiles.exists(folder) {
            return size
        }
        var freed = StorageFiles.delete(folder, skipped: &skipped)
        if !StorageFiles.exists(folder) { freed += StorageFiles.delete(ini, now: .distantFuture, skipped: &skipped) }
        return freed
    }
}
