import Foundation
import os

/// Tells a Touch ID unlock from a typed password, and sees a finger land on the sensor, by following the system log
/// while the Mac is locked (`/usr/bin/log stream`, which needs no admin rights). Verified on the owner's Mac
/// 2026-12-06 (RESEARCH.md Q-TouchID): macOS has no public notice for this, but loginwindow logs which way the screen
/// opened 20-100 ms before `com.apple.screenIsUnlocked`, and coreauthd logs finger-on 0.4-0.9 s before it.
/// Only the lines below are read; nothing is stored. It runs only while the screen is locked and awake.
final class TouchIDWatcher: @unchecked Sendable {
    enum Event: Sendable {
        case fingerOn, fingerOff
        /// biometrickitd's verdict on a finger.
        case match, noMatch
        /// loginwindow: the screen opened through LocalAuthentication (Touch ID) or with the password.
        case unlockedWithTouchID, unlockedWithPassword
        /// loginwindow wants the password first (after a restart or a long sleep): Touch ID can't open it now.
        case passwordRequired
    }

    private static let log = Logger(subsystem: "com.marcogad.islet", category: "touchid")
    static let predicate = """
        (process == "loginwindow" AND (eventMessage CONTAINS "succeeded via auth service" \
        OR eventMessage CONTAINS "succeeded using password" OR eventMessage CONTAINS "promptForPassword = YES")) \
        OR (process == "coreauthd" AND eventMessage CONTAINS "has received finger-") \
        OR (process == "biometrickitd" AND eventMessage CONTAINS "matchResult")
        """

    private let lock = NSLock()
    private var process: Process?
    private var buffer = Data()
    private let onEvent: @Sendable (Event) -> Void

    init(onEvent: @escaping @Sendable (Event) -> Void) { self.onEvent = onEvent }

    var isRunning: Bool { lock.lock(); defer { lock.unlock() }; return process?.isRunning == true }

    func start() {
        lock.lock(); defer { lock.unlock() }
        guard process?.isRunning != true else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["stream", "--style", "ndjson", "--level", "default", "--predicate", Self.predicate]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        buffer = Data()
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            if chunk.isEmpty { h.readabilityHandler = nil; return }
            self?.consume(chunk)
        }
        do { try p.run(); process = p; Self.log.info("watching") } catch { Self.log.error("log stream failed: \(error.localizedDescription, privacy: .public)") }
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        if let p = process, p.isRunning { p.terminate() }
        (process?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        process = nil
    }

    private func consume(_ chunk: Data) {
        lock.lock()
        buffer.append(chunk)
        var lines: [Data] = []
        while let nl = buffer.firstIndex(of: 0x0A) {
            lines.append(buffer[buffer.startIndex..<nl])
            buffer.removeSubrange(buffer.startIndex...nl)
        }
        lock.unlock()
        for line in lines {
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let message = obj["eventMessage"] as? String else { continue }
            if let event = Self.event(for: message) { onEvent(event) }
        }
    }

    /// Exposed for tests.
    static func event(for message: String) -> Event? {
        if message.contains("succeeded via auth service: la") { return .unlockedWithTouchID }
        if message.contains("succeeded using password") { return .unlockedWithPassword }
        if message.contains("promptForPassword = YES") { return .passwordRequired }
        if message.contains("has received finger-on") { return .fingerOn }
        if message.contains("has received finger-off") { return .fingerOff }
        if message.contains("matchResult") {
            // Seen: "matchResult:timestamp: MATCH 501: <uuid>". A rejected finger wasn't seen yet; anything that
            // isn't a plain MATCH counts as a miss.
            let upper = message.uppercased()
            if upper.contains("NO MATCH") || upper.contains("NOMATCH") || upper.contains("NO_MATCH") { return .noMatch }
            return upper.contains(" MATCH ") ? .match : .noMatch
        }
        return nil
    }
}
