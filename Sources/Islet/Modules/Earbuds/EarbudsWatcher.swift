import AppKit
import CoreBluetooth
import os

/// What AirPods in an open case say about themselves: the model, each part's charge and whether it is charging.
struct EarbudsReading: Equatable, Sendable {
    /// Apple's two-byte model code from the broadcast.
    var model: UInt16
    var name: String
    /// Pro-style earbuds (silicone tips) or the stemmed AirPods: which shape the animation draws.
    var pro: Bool
    /// The lower of the two earbuds' charge, in percent; nil when neither is in the case to report it.
    var earbuds: Int?
    var caseLevel: Int?
    var earbudsCharging: Bool
    var caseCharging: Bool
    /// Each earbud sitting in the case; an earbud taken out leaves its place empty.
    var leftIn = true
    var rightIn = true
    /// Each earbud charging (only in the case, and not once it's full).
    var leftCharging = false
    var rightCharging = false
    /// Each earbud's own charge in percent (the same flip as the charging bits), for when one is out.
    var leftLevel: Int?
    var rightLevel: Int?
    /// The paired AirPods it came from, by address.
    var address: String?

    /// The model codes seen in the broadcast (RESEARCH.md Q28). An unknown code still shows, as plain "AirPods".
    static let models: [UInt16: (name: String, pro: Bool)] = [
        0x2002: ("AirPods", false), 0x200F: ("AirPods 2", false), 0x2013: ("AirPods 3", false),
        0x2019: ("AirPods 4", false), 0x201B: ("AirPods 4", false),
        0x200E: ("AirPods Pro", true), 0x2014: ("AirPods Pro 2", true), 0x2024: ("AirPods Pro 2", true),
        0x2027: ("AirPods Pro 3", true),
    ]

    /// The SF Symbols for this model's earbuds and case (Apple's own drawings of each generation).
    var symbols: (earbuds: String, pod: String) {
        switch model {
        case 0x2013: ("airpods.gen3", "airpods.gen3.chargingcase.wireless.fill")
        case 0x2019, 0x201B: ("airpods.gen4", "airpods.gen4.chargingcase.wireless.fill")
        case 0x2027: ("airpods.pro.gen3", "airpodspro.chargingcase.wireless.fill")
        case 0x2002, 0x200F: ("airpods", "airpods.chargingcase.wireless.fill")
        default: pro ? ("airpodspro", "airpodspro.chargingcase.wireless.fill") : ("airpods", "airpods.chargingcase.wireless.fill")
        }
    }

    /// The symbols for a single left or right earbud of this model, as Apple draws them.
    var budSymbols: (left: String, right: String) {
        let base: String = switch model {
        case 0x2002, 0x200F: "airpod"
        case 0x2013, 0x2019, 0x201B: "airpod.gen3"
        case 0x2027: "airpods.pro.gen3"
        default: pro ? "airpodpro" : "airpod"
        }
        return ("\(base).left", "\(base).right")
    }

    /// This reading with the paired device's name and, when macOS has them, its exact charges in place of the broadcast's
    /// tens. macOS knows which earbud is which, so its left and right figures are used as they are. macOS keeps a part's
    /// last figure long after it stops hearing it (the case's, for hours while the earbuds are worn), so an exact figure is
    /// only taken when it agrees with the broadcast, which is live: the same tens (95 for 90). With no broadcast figure,
    /// macOS's stands.
    func merged(with device: (name: String, battery: BTBattery?)?) -> EarbudsReading {
        guard let device else { return self }
        var r = self
        r.name = device.name
        if let b = device.battery {
            r.caseLevel = Self.agreeing(b.caseLevel, caseLevel)
            r.leftLevel = Self.agreeing(b.left, leftLevel)
            r.rightLevel = Self.agreeing(b.right, rightLevel)
            if b.left != nil || b.right != nil {
                r.earbuds = [r.leftLevel, r.rightLevel].compactMap { $0 }.min() ?? r.earbuds
            }
        }
        return r
    }

    /// macOS's exact figure if it agrees with the broadcast's (which rounds down to tens), else the broadcast's.
    static func agreeing(_ exact: Int?, _ tens: Int?) -> Int? {
        guard let exact else { return tens }
        guard let tens else { return exact }
        return exact / 10 * 10 == tens || (exact == 100 && tens == 100) ? exact : tens
    }

    /// Reads one Apple "proximity pairing" broadcast (company 0x004C, type 0x07, 29 bytes). `open` is the case's lid
    /// (bit 3 of byte 10: clear while open, set in the burst as it closes). Earbuds on their own, in the ears, send
    /// the same message with the case's charge unknown (nibble 0xF), or with neither earbud in the case and one in an
    /// ear: not a case, so nil.
    static func decode(_ d: Data) -> (reading: EarbudsReading, open: Bool)? {
        guard d.count >= 12, d[0] == 0x4C, d[1] == 0x00, d[2] == 0x07, d[3] >= 0x19 else { return nil }
        let model = UInt16(d[6]) << 8 | UInt16(d[5])
        let caseNibble = Int(d[9] & 0x0F)
        guard caseNibble <= 10 else { return nil }
        // The status byte says where each earbud is (RESEARCH.md "AirPods case"): bit 2 the left one in the case, bit 4
        // the right one, the same way round in both copies of the message; bits 1 and 3 an earbud in an ear.
        let status = d[7]
        let leftIn = status & 0x04 != 0, rightIn = status & 0x10 != 0
        guard leftIn || rightIn || status & 0x0A == 0 else { return nil }
        let flags = d[9] >> 4
        let left = Int(d[8] >> 4), right = Int(d[8] & 0x0F)
        let levels = [left, right].filter { $0 <= 10 }.map { $0 * 10 }
        let info = models[model] ?? ("AirPods", false)
        // The case sends each message twice, mirrored: bit 5 of the status says which way round the two charging bits
        // are (RESEARCH.md "AirPods case").
        let flipped = status & 0x20 != 0
        let leftBit: UInt8 = flipped ? 0x1 : 0x2, rightBit: UInt8 = flipped ? 0x2 : 0x1
        // The charge nibbles flip with it (as other readers of this message do, unchecked here with two different
        // charges): bit 5 clear, the left earbud is the high nibble.
        let leftN = flipped ? right : left, rightN = flipped ? left : right
        let reading = EarbudsReading(model: model, name: info.name, pro: info.pro, earbuds: levels.min(), caseLevel: caseNibble * 10,
                                     earbudsCharging: flags & 0x3 != 0, caseCharging: flags & 0x4 != 0,
                                     leftIn: leftIn, rightIn: rightIn,
                                     leftCharging: flags & leftBit != 0, rightCharging: flags & rightBit != 0,
                                     leftLevel: leftN <= 10 ? leftN * 10 : nil, rightLevel: rightN <= 10 ? rightN * 10 : nil)
        return (reading, d[10] & 0x08 == 0)
    }
}

/// What the watcher tells the island: a case open beside the Mac, or no card. `lidClosed` says whether the lid closed
/// (or the case went quiet, as a closed case does), which ends this opening; otherwise the case is still open but has
/// moved off, so a card sent away stays away if it comes back.
enum EarbudsEvent: Equatable, Sendable {
    case open(EarbudsReading)
    case hidden(lidClosed: Bool)
}

/// Decides, from the messages of the added AirPods, which case is open next to the Mac. Kept by pair (a pair's
/// Bluetooth source can change), with each pair's signal smoothed. A case shows once it's within about two feet; once
/// shown it keeps the card a little further out, so a hand moving or the case turning doesn't make the card blink.
struct EarbudsTracker {
    /// Closer than about two feet. A case in someone else's hands a desk away reads weaker than this.
    static let showAt = -58.0
    /// Once shown, it keeps the card until weaker than this (guess: the case a step further out).
    static let keepAbove = -68.0
    /// Heard within this, or the case is gone (a closed case is silent).
    static let silence: TimeInterval = 3

    private struct Heard { var reading: EarbudsReading; var open: Bool; var rssi: Double; var at: Date }
    private var heard: [String: Heard] = [:]
    /// The pair whose card is out, or held back while it's open but has moved off.
    private(set) var current: String?

    mutating func hear(_ reading: EarbudsReading, pair: String, open: Bool, rssi: Double, at now: Date) {
        let smoothed = heard[pair].map { 0.6 * $0.rssi + 0.4 * rssi } ?? rssi
        heard[pair] = Heard(reading: reading, open: open, rssi: smoothed, at: now)
    }

    /// Drops pairs not on the list, and anything not heard for a while.
    mutating func prune(keeping pairs: Set<String>? = nil, at now: Date) {
        heard = heard.filter { key, h in now.timeIntervalSince(h.at) < 10 && (pairs?.contains(key) ?? true) }
    }

    mutating func reset() { heard = [:]; current = nil }

    mutating func decide(at now: Date) -> EarbudsEvent {
        func live(_ h: Heard) -> Bool { h.open && now.timeIntervalSince(h.at) < Self.silence }
        let near = heard.filter { live($0.value) && $0.value.rssi >= ($0.key == current ? Self.keepAbove : Self.showAt) }
        if let best = near.max(by: { $0.value.rssi < $1.value.rssi }) {
            current = best.key
            return .open(best.value.reading)
        }
        // Still open, just further off: no card, but this opening isn't over.
        if let current, let h = heard[current], live(h) { return .hidden(lidClosed: false) }
        current = nil
        return .hidden(lidClosed: true)
    }
}

/// Listens for the broadcast an AirPods case sends while its lid is open (RESEARCH.md Q28), to show the island's
/// case card. Only Bluetooth advertisements are read, nothing is connected to, and nothing leaves the Mac. Other
/// people's cases are heard too, so only the AirPods added in Settings count (`EarbudsChoice`), and of those the
/// strongest, a few inches away (`EarbudsTracker`).
final class EarbudsWatcher: NSObject, CBCentralManagerDelegate, @unchecked Sendable {
    /// The case that's open next to the Mac, or none. Called on the main thread, in order.
    var onChange: (@MainActor (EarbudsEvent) -> Void)?

    private let queue = DispatchQueue(label: "islet.earbuds", qos: .utility)
    private var central: CBCentralManager?
    private var wanted = false
    private var scanning = false
    private var screenOn = true
    /// This user's session is the one on screen (not switched out to another account).
    private var sessionActive = true
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []
    private var observingDefaults = false

    private var tracker = EarbudsTracker()
    /// Each added pair's last status, charge and lid bytes (7 to 10), logged when they change (`log stream --level debug
    /// --predicate 'subsystem == "com.marcogad.islet" && category == "earbuds"'`), to check the decoding with a real case.
    private var logged: [String: Data] = [:]
    private static let log = Logger(subsystem: "com.marcogad.islet", category: "earbuds")
    private var shown: EarbudsEvent = .hidden(lidClosed: true)
    /// This Mac's AirPods (all of them, to tell them apart), and those that were added and may show the card.
    private var paired: [PairedEarbuds] = []
    private var chosen: Set<String> = []
    /// Adding a pair in Settings: every case counts, and no card shows.
    private var learner: EarbudsLearner?
    private var onLearn: (@MainActor (EarbudsLearner.Event) -> Void)?

    /// The settings this follows: the "AirPods case" switch and the AirPods added.
    private static let keys = [Feature.earbudsKey, EarbudsChoice.key]

    /// The "AirPods case" switch in Settings. Read straight from the defaults (any queue), so turning it off stops the
    /// scan at once instead of only hiding the card.
    private var enabled: Bool { UserDefaults.standard.object(forKey: Feature.earbudsKey) as? Bool ?? true }

    func start() {
        queue.async { [self] in
            guard !wanted else { return }
            wanted = true
            let nc = NSWorkspace.shared.notificationCenter
            func on(_ name: Notification.Name, _ change: @escaping @Sendable (EarbudsWatcher) -> Void) -> NSObjectProtocol {
                nc.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                    guard let self else { return }
                    self.queue.async { change(self); self.update() }
                }
            }
            observers = [
                on(NSWorkspace.screensDidSleepNotification) { $0.screenOn = false },
                on(NSWorkspace.screensDidWakeNotification) { $0.screenOn = true },
                on(NSWorkspace.sessionDidResignActiveNotification) { $0.sessionActive = false },
                on(NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionActive = true },
            ]
            // Only the two settings that matter, not every write to the app's defaults.
            for key in Self.keys { UserDefaults.standard.addObserver(self, forKeyPath: key, options: [], context: nil) }
            observingDefaults = true
            update()
        }
    }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                               context: UnsafeMutableRawPointer?) {
        queue.async { [weak self] in self?.update() }
    }

    /// The paired AirPods, whenever they change. Which of them were added is read with them, and again when the
    /// settings change.
    func setPaired(_ list: [PairedEarbuds]) {
        queue.async { [self] in
            guard list != paired else { return }
            paired = list
            update()
        }
    }

    /// Listens for a case being opened and closed, to add it, until `stopLearning`.
    func startLearning(_ handler: @escaping @MainActor (EarbudsLearner.Event) -> Void) {
        queue.async { [self] in
            learner = EarbudsLearner()
            onLearn = handler
            update()
            evaluate()
        }
    }

    func stopLearning() {
        queue.async { [self] in
            learner = nil
            onLearn = nil
            update()
            evaluate()
        }
    }

    /// Takes up the list in Settings. A case that's no longer on it loses its card at once.
    private func refreshChoice() {
        let now = Set(EarbudsChoice.stored().keys)
        guard now != chosen else { return }
        chosen = now
        tracker.prune(keeping: now, at: Date())
        evaluate()
    }

    func stop() {
        queue.async { [self] in
            wanted = false
            observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
            observers = []
            if observingDefaults {
                for key in Self.keys { UserDefaults.standard.removeObserver(self, forKeyPath: key) }
                observingDefaults = false
            }
            update()
        }
    }

    /// The 1 s clock exists only while scanning (it ages out silent cases); idle, nothing wakes this queue.
    private func setClock(_ on: Bool) {
        if on, timer == nil {
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        } else if !on {
            timer?.cancel(); timer = nil
        }
    }

    /// Bluetooth is only touched once its access is already allowed (the Bluetooth list asks for it), so this never
    /// raises a prompt of its own. Nothing is scanned unless the feature is on and some AirPods were added
    /// (or are being added), and only while the screen is on and this user's session is the one showing.
    private func update() {
        refreshChoice()
        let allowed = CBManager.authorization == .allowedAlways
        let want = wanted && enabled && (!chosen.isEmpty || learner != nil)
        if want, allowed, central == nil { central = CBCentralManager(delegate: self, queue: queue) }
        guard let central else { return }
        let should = want && allowed && screenOn && sessionActive && central.state == .poweredOn
        if should, !scanning {
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            scanning = true
            setClock(true)
        } else if !should, scanning {
            central.stopScan()
            scanning = false
            setClock(false)
            tracker.reset()
            publish(.hidden(lidClosed: true))
        }
        if !want { self.central = nil }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) { update() }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard rssi.intValue != 127,
              let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data,
              case (var reading, let open)? = EarbudsReading.decode(data) else { return }
        let sender = PairedEarbuds.sender(of: data, named: peripheral.name, among: paired)
        if let event = learner?.hear(peripheral.identifier, pair: sender, open: open, near: rssi.doubleValue >= EarbudsTracker.showAt) {
            let handler = onLearn
            DispatchQueue.main.async { MainActor.assumeIsolated { handler?(event) } }
        }
        guard let sender, chosen.contains(sender.id) else { return }
        reading.address = sender.id
        reading.name = sender.name
        let bytes = data[7...10]
        if logged[sender.id] != bytes {
            logged[sender.id] = bytes
            let hex = bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
            Self.log.debug("case \(hex, privacy: .public) rssi \(rssi.intValue) left \(reading.leftIn ? "in" : "out", privacy: .public) \(reading.leftLevel ?? -1) right \(reading.rightIn ? "in" : "out", privacy: .public) \(reading.rightLevel ?? -1) case \(reading.caseLevel ?? -1) open \(open)")
        }
        tracker.hear(reading, pair: sender.id, open: open, rssi: rssi.doubleValue, at: Date())
        evaluate()
    }

    private func tick() {
        if !wanted || !scanning || !enabled { update(); return }
        tracker.prune(at: Date())
        evaluate()
    }

    /// No card while a pair is being added: Settings says what's happening.
    private func evaluate() {
        guard learner == nil else { publish(.hidden(lidClosed: true)); return }
        publish(tracker.decide(at: Date()))
    }

    /// On the main queue, so the island gets the events in the order they happened.
    private func publish(_ event: EarbudsEvent) {
        guard event != shown else { return }
        shown = event
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onChange?(event) } }
    }
}
