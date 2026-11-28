import Foundation

/// One try at joining a network or connecting a device, shared with the background thread doing it. macOS's calls can't
/// be interrupted, so a cancelled try lets go of the UI at once, and its thread stops at the next step or, if it
/// connected meanwhile, disconnects again.
final class ConnectAttempt: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    private var _replaced = false
    private var _network: String?

    /// The user pressed Cancel.
    var isCancelled: Bool { lock.withLock { _cancelled } }
    /// Cancelled, with no newer try at the same thing: what it connected is to be taken down.
    var shouldUndo: Bool { lock.withLock { _cancelled && !_replaced } }
    /// The Wi-Fi network this try got the Mac onto, if it got that far.
    var joinedNetwork: String? { lock.withLock { _network } }

    func cancel() { lock.withLock { _cancelled = true } }
    /// The user asked for the same thing again: a connection this try made is wanted after all.
    func replace() { lock.withLock { _replaced = true } }
    func markJoined(_ ssid: String) { lock.withLock { _network = ssid } }
}
