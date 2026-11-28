import AppKit
import CoreBluetooth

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
    /// Each earbud sitting in the case (it charges there); an earbud taken out leaves its place empty.
    var leftIn = true
    var rightIn = true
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
    /// tens. macOS knows which earbud is which, so its left and right figures are used as they are.
    func merged(with device: (name: String, battery: BTBattery?)?) -> EarbudsReading {
        guard let device else { return self }
        var r = self
        r.name = device.name
        if let b = device.battery {
            if let c = b.caseLevel { r.caseLevel = c }
            if b.left != nil || b.right != nil {
                r.leftLevel = b.left ?? r.leftLevel
                r.rightLevel = b.right ?? r.rightLevel
                r.earbuds = [r.leftLevel, r.rightLevel].compactMap { $0 }.min() ?? r.earbuds
            }
        }
        return r
    }

    /// Reads one Apple "proximity pairing" broadcast (company 0x004C, type 0x07, 29 bytes). `open` is the case's lid
    /// (bit 3 of byte 10: clear while open, set in the burst as it closes). Earbuds on their own, in the ears, send
    /// the same message with the case's charge unknown (nibble 0xF): not a case, so nil.
    static func decode(_ d: Data) -> (reading: EarbudsReading, open: Bool)? {
        guard d.count >= 12, d[0] == 0x4C, d[1] == 0x00, d[2] == 0x07, d[3] >= 0x19 else { return nil }
        let model = UInt16(d[6]) << 8 | UInt16(d[5])
        let caseNibble = Int(d[9] & 0x0F)
        guard caseNibble <= 10 else { return nil }
        let flags = d[9] >> 4
        let left = Int(d[8] >> 4), right = Int(d[8] & 0x0F)
        let levels = [left, right].filter { $0 <= 10 }.map { $0 * 10 }
        let info = models[model] ?? ("AirPods", false)
        // The case sends each message twice, mirrored: bit 5 of the status says which way round the two charging bits
        // are (RESEARCH.md "AirPods case"). An earbud that is out stops charging.
        let flipped = d[7] & 0x20 != 0
        let leftBit: UInt8 = flipped ? 0x1 : 0x2, rightBit: UInt8 = flipped ? 0x2 : 0x1
        // The charge nibbles flip with it (as other readers of this message do, unchecked here with two different
        // charges): bit 5 clear, the left earbud is the high nibble.
        let leftN = flipped ? right : left, rightN = flipped ? left : right
        let reading = EarbudsReading(model: model, name: info.name, pro: info.pro, earbuds: levels.min(), caseLevel: caseNibble * 10,
                                     earbudsCharging: flags & 0x3 != 0, caseCharging: flags & 0x4 != 0,
                                     leftIn: flags & leftBit != 0, rightIn: flags & rightBit != 0,
                                     leftLevel: leftN <= 10 ? leftN * 10 : nil, rightLevel: rightN <= 10 ? rightN * 10 : nil)
        return (reading, d[10] & 0x08 == 0)
    }
}

/// Listens for the broadcast an AirPods case sends while its lid is open (RESEARCH.md Q28), to show the island's
/// case card. Only Bluetooth advertisements are read, nothing is connected to, and nothing leaves the Mac. Other
/// people's cases are heard too, so only the AirPods added in Settings count (`EarbudsChoice`), and of those the
/// strongest source, a few inches away.
final class EarbudsWatcher: NSObject, CBCentralManagerDelegate, @unchecked Sendable {
    /// The case that's open next to the Mac (nil once it closes). Called on the main actor.
    var onChange: (@MainActor (EarbudsReading?) -> Void)?

    private let queue = DispatchQueue(label: "islet.earbuds", qos: .utility)
    private var central: CBCentralManager?
    private var wanted = false
    private var scanning = false
    private var screenOn = true
    private var timer: DispatchSourceTimer?
    private var observers: [NSObjectProtocol] = []

    private struct Seen { var reading: EarbudsReading; var open: Bool; var rssi: Double; var at: Date }
    private var seen: [UUID: Seen] = [:]
    private var shown: EarbudsReading?
    /// This Mac's AirPods (all of them, to tell them apart), and those that were added and may show the card.
    private var paired: [PairedEarbuds] = []
    private var chosen: Set<String> = []
    /// Adding a pair in Settings: every case counts, and no card shows.
    private var learner: EarbudsLearner?
    private var onLearn: (@MainActor (EarbudsLearner.Event) -> Void)?

    /// Closer than about two feet. A case in someone else's hands a desk away reads weaker than this.
    private static let nearest = -58.0
    private static let silence: TimeInterval = 3

    /// The "AirPods case" switch in Settings. Read straight from the defaults (any queue), so turning it off stops the
    /// scan at once instead of only hiding the card.
    private var enabled: Bool { UserDefaults.standard.object(forKey: Feature.earbudsKey) as? Bool ?? true }

    func start() {
        queue.async { [self] in
            guard !wanted else { return }
            wanted = true
            let nc = NSWorkspace.shared.notificationCenter
            observers = [
                nc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: nil) { [weak self] _ in
                    self?.queue.async { self?.screenOn = false; self?.update() }
                },
                nc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: nil) { [weak self] _ in
                    self?.queue.async { self?.screenOn = true; self?.update() }
                },
                // The Settings switch (and Bluetooth access being granted) change the defaults; update() is cheap.
                NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
                    self?.queue.async { self?.update() }
                },
            ]
            update()
        }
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
        seen = seen.filter { $0.value.reading.address.map(now.contains) == true }
        evaluate()
    }

    func stop() {
        queue.async { [self] in
            wanted = false
            observers.forEach {
                NSWorkspace.shared.notificationCenter.removeObserver($0)
                NotificationCenter.default.removeObserver($0)
            }
            observers = []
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
    /// (or are being added).
    private func update() {
        refreshChoice()
        let allowed = CBManager.authorization == .allowedAlways
        let want = wanted && enabled && (!chosen.isEmpty || learner != nil)
        if want, allowed, central == nil { central = CBCentralManager(delegate: self, queue: queue) }
        guard let central else { return }
        let should = want && allowed && screenOn && central.state == .poweredOn
        if should, !scanning {
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            scanning = true
            setClock(true)
        } else if !should, scanning {
            central.stopScan()
            scanning = false
            setClock(false)
            seen = [:]
            publish(nil)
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
        if let event = learner?.hear(peripheral.identifier, pair: sender, open: open, near: rssi.doubleValue >= Self.nearest) {
            let handler = onLearn
            Task { @MainActor in handler?(event) }
        }
        guard let sender, chosen.contains(sender.id) else { return }
        reading.address = sender.id
        reading.name = sender.name
        let id = peripheral.identifier
        let strength = rssi.doubleValue
        let smoothed = seen[id].map { 0.6 * $0.rssi + 0.4 * strength } ?? strength
        seen[id] = Seen(reading: reading, open: open, rssi: smoothed, at: Date())
        evaluate()
    }

    private func tick() {
        if !wanted || !scanning || !enabled { update(); return }
        let now = Date()
        seen = seen.filter { now.timeIntervalSince($0.value.at) < 10 }
        evaluate()
    }

    /// The nearest recent source among the added AirPods decides: open shows its reading, closed (or silent)
    /// takes the card away. No card while a pair is being added: Settings says what's happening.
    private func evaluate() {
        guard learner == nil else { publish(nil); return }
        let now = Date()
        let near = seen.values.filter { now.timeIntervalSince($0.at) < Self.silence && $0.rssi >= Self.nearest }
        if let best = near.max(by: { $0.rssi < $1.rssi }), best.open { publish(best.reading) } else { publish(nil) }
    }

    private func publish(_ reading: EarbudsReading?) {
        guard reading != shown else { return }
        shown = reading
        Task { @MainActor [weak self] in self?.onChange?(reading) }
    }
}
