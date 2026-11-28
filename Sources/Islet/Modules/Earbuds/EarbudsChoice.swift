import CoreBluetooth
import Foundation
import Observation

/// AirPods paired with this Mac.
struct PairedEarbuds: Identifiable, Equatable, Sendable {
    /// The Bluetooth address, "38:c4:3a:16:ff:cd".
    var id: String
    var name: String

    /// Whose case sent this broadcast, or nil for a stranger's (RESEARCH.md "AirPods case"). macOS recognises paired
    /// AirPods: it decodes their message, which then has the end of their address (bytes 20 to 22; for anyone else's
    /// those are scrambled), and gives them their name, where a stranger's has none. The address decides, as two pairs can
    /// share a name; the name is for a message without it, and only if it's just one pair's.
    static func sender(of d: Data, named name: String?, among paired: [PairedEarbuds]) -> PairedEarbuds? {
        if d.count >= 23 {
            let end = d[20...22].map { String(format: "%02x", $0) }.joined(separator: ":")
            let matches = paired.filter { $0.id.hasSuffix(":" + end) }
            if matches.count == 1 { return matches[0] }
        }
        guard let name, !name.isEmpty else { return nil }
        let matches = paired.filter { $0.name == name }
        return matches.count == 1 ? matches[0] : nil
    }
}

/// The AirPods that show the case card: those added in Settings by opening and closing their case. Kept by address.
enum EarbudsChoice {
    static let key = "earbudsLearned"

    private static let resetKey = "earbudsReset1.7.6"

    /// 1.7.6 starts everyone afresh (owner, 2026-11-28): the first time it runs it clears every AirPods setting, so the
    /// feature is on with no AirPods added, and each pair is added by opening and closing its case. That's the on/off
    /// switch (all that 1.7.5 kept) and any list from a test build. Only once, or it would forget the pairs added since.
    static func resetOnce(_ d: UserDefaults = .standard) {
        guard !d.bool(forKey: resetKey) else { return }
        for old in [Feature.earbudsKey, key, "earbudsAllowed"] { d.removeObject(forKey: old) }
        d.set(true, forKey: resetKey)
    }

    /// Address to name (the name when it was added, for a pair that isn't paired any more).
    static func stored(_ d: UserDefaults = .standard) -> [String: String] {
        d.dictionary(forKey: key) as? [String: String] ?? [:]
    }

    static func add(_ pair: PairedEarbuds, to d: UserDefaults = .standard) {
        var all = stored(d)
        all[pair.id] = pair.name
        d.set(all, forKey: key)
    }

    static func remove(_ id: String, from d: UserDefaults = .standard) {
        var all = stored(d)
        all[id] = nil
        d.set(all, forKey: key)
    }
}

/// Follows cases nearby while one is being added: the case has to be opened next to the Mac and then closed. That
/// shows which one is meant, and that macOS recognises it, without which its card could never show.
struct EarbudsLearner {
    enum Event: Equatable, Sendable {
        /// A case is open next to the Mac (its name, if macOS recognises it).
        case opened(String?)
        case learned(PairedEarbuds)
        /// Opened and closed, but macOS doesn't recognise it. Still listening.
        case unrecognised
    }

    private struct Case { var pair: PairedEarbuds? }
    /// The cases seen open so far, by the Bluetooth source.
    private var open: [UUID: Case] = [:]

    mutating func hear(_ source: UUID, pair: PairedEarbuds?, open isOpen: Bool, near: Bool) -> Event? {
        let before = open[source]
        let pair = pair ?? before?.pair
        // Someone else's case nearby says nothing while one that macOS recognises is open.
        let quiet = pair == nil && open.values.contains { $0.pair != nil }
        if isOpen {
            // Only a case brought up to the Mac counts. Once it has, it's followed wherever the hand moves.
            guard before != nil || near else { return nil }
            open[source] = Case(pair: pair)
            return (before == nil || before?.pair != pair) && !quiet ? .opened(pair?.name) : nil
        }
        // Closing without having been seen open: a case put away just before.
        guard before != nil else { return nil }
        open[source] = nil
        if let pair { return .learned(pair) }
        return quiet ? nil : .unrecognised
    }
}

/// The list of AirPods in Settings, and adding one to it.
@MainActor @Observable
final class EarbudsList {
    enum State: Equatable {
        case idle
        case waitingToOpen
        case waitingToClose(String?)
        /// Opened and closed, but not one macOS recognises. Still listening for another.
        case unrecognised
        case added(String)
        case alreadyAdded(String)
        case timedOut
        case bluetoothOff

        var listening: Bool {
            switch self {
            case .waitingToOpen, .waitingToClose, .unrecognised: true
            default: false
            }
        }
    }

    private(set) var state = State.idle
    private var stored = EarbudsChoice.stored()

    @ObservationIgnored private let watcher: EarbudsWatcher
    @ObservationIgnored private let bluetooth: BluetoothController
    @ObservationIgnored private var timeout: Task<Void, Never>?
    /// Which try is going, so news of an earlier one is dropped.
    @ObservationIgnored private var session = 0
    private static let seconds: Double = 60

    init(watcher: EarbudsWatcher, bluetooth: BluetoothController) {
        self.watcher = watcher
        self.bluetooth = bluetooth
    }

    /// The AirPods added, by the name they have now.
    var pairs: [PairedEarbuds] {
        let names = Dictionary(bluetooth.earbuds.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return stored.map { PairedEarbuds(id: $0.key, name: names[$0.key] ?? $0.value) }
            .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }

    func startAdding() {
        session += 1
        bluetooth.refresh()
        guard CBManager.authorization == .allowedAlways, bluetooth.powerOn else { state = .bluetoothOff; return }
        state = .waitingToOpen
        let current = session
        watcher.startLearning { [weak self] event in
            guard let self, self.session == current, self.state.listening else { return }
            self.heard(event)
        }
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.seconds))
            guard !Task.isCancelled else { return }
            self?.finish(.timedOut)
        }
    }

    /// Stops adding, if it's going on.
    func cancelAdding() {
        if state.listening { finish(.idle) }
    }

    func remove(_ pair: PairedEarbuds) {
        EarbudsChoice.remove(pair.id)
        stored = EarbudsChoice.stored()
        if !state.listening { state = .idle }
    }

    private func heard(_ event: EarbudsLearner.Event) {
        switch event {
        case .opened(let name): state = .waitingToClose(name)
        case .unrecognised: state = .unrecognised
        case .learned(let pair):
            let known = stored[pair.id] != nil
            EarbudsChoice.add(pair)
            stored = EarbudsChoice.stored()
            finish(known ? .alreadyAdded(pair.name) : .added(pair.name))
        }
    }

    private func finish(_ result: State) {
        timeout?.cancel(); timeout = nil
        watcher.stopLearning()
        state = result
    }
}
