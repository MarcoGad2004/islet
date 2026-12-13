import AppKit
import Foundation
import Observation

/// One reading of everything Mac Stats shows (DESIGN.md "Mac Stats (1.7)"). Anything a reader couldn't get is nil.
struct MacStatsSnapshot: Sendable, Equatable {
    var date = Date.distantPast
    var cpu: CPUSample?
    var gpu: GPUSample?
    var memory: MemorySample?
    /// The whole Mac's draw (SMC `PSTR`, as the battery stats show).
    var systemWatts: Double?
    /// What the charger is delivering (SMC `PDTR`): about 0 on battery, nil where the Mac doesn't say.
    var chargerWatts: Double?
    var energy: EnergySample?
    var thermal = ThermalSample()
    var fans: [FanSample] = []
    /// Download and upload rates (2.0's Network tile).
    var network: NetworkSample?
    /// The fans are being held by fan control (`Ftst` = 1).
    var fansHeld = false
    /// Only while a page that lists them is open: every process with some use, before `ProcessNames` groups them.
    var topCPU: [ProcessUse] = []
    var topMemory: [ProcessUse] = []
    var topGPU: [ProcessUse] = []

    /// The faster fan, for the menu bar.
    var fastestFan: FanSample? { fans.max { $0.rpm < $1.rpm } }
}

/// What the graphs need from each reading, kept for 10 minutes.
struct MacStatsPoint: Sendable, Equatable {
    var date: Date
    var efficiency: Double
    var performance: Double
    var user: Double
    var system: Double
    var gpu: Double
    var memoryFraction: Double
    var memoryPressure: MemoryPressure
    var watts: Double?
    /// Bytes per second.
    var down: Double = 0
    var up: Double = 0

    init?(_ s: MacStatsSnapshot) {
        guard let cpu = s.cpu else { return nil }
        date = s.date
        efficiency = cpu.efficiency
        performance = cpu.performance
        user = cpu.user
        system = cpu.system
        gpu = s.gpu?.utilization ?? 0
        memoryFraction = s.memory?.fraction ?? 0
        memoryPressure = s.memory?.pressure ?? .normal
        watts = s.systemWatts
        down = s.network?.down ?? 0
        up = s.network?.up ?? 0
    }
}

/// What a reading has to include beyond the basics: the menu bar needs only some of it, and the rest is read while the
/// panel is open (every extra reading is wake-ups and system calls every few seconds, all day).
struct MacStatsNeeds: Sendable, Equatable {
    /// Temperatures and fan speeds (the SMC's other ~50 keys).
    var thermal = false
    /// CPU, GPU and Neural Engine watts (IOReport).
    var energy = false
    /// The board card's extra temperatures (power, Wi-Fi, battery, palm rests): only while the panel is open.
    var board = false
}

/// Owns the readers (they keep their last reading to work out rates) and reads them off the main thread.
actor MacStatsSampler {
    private let cpu = CPUReader()
    private let gpu = GPUReader()
    private let energy = EnergyReader()
    private let thermal = ThermalReader()
    private let network = NetworkReader()

    func sample(processes: Bool, needs: MacStatsNeeds = MacStatsNeeds(thermal: true, energy: true)) -> MacStatsSnapshot {
        var s = MacStatsSnapshot()
        s.date = Date()
        s.cpu = cpu.sample()
        s.gpu = GPUReader.read()
        s.memory = MemorySample.read()
        s.network = network.sample(now: s.date)
        // The power draw comes in the same SMC session as the temperatures and fans.
        let smc = thermal.sample(full: needs.thermal, board: needs.board)
        s.systemWatts = smc.systemWatts
        s.chargerWatts = smc.chargerWatts
        (s.thermal, s.fans, s.fansHeld) = (smc.thermal, smc.fans, smc.fansHeld)
        if needs.energy {
            s.energy = energy.sample()
        } else {
            // Not measured meanwhile, so the next window starts fresh instead of spanning the time it was off.
            energy.reset()
        }
        if processes {
            (s.topCPU, s.topMemory) = ProcessReader.read()
            s.topGPU = gpu.processes()
        }
        return s
    }
}

/// Mac Stats' live figures and their last 10 minutes. Reads every `interval` while started, and nothing otherwise.
@MainActor @Observable
final class MacStats {
    static let shared = MacStats()

    private(set) var snapshot = MacStatsSnapshot()
    private(set) var history: [MacStatsPoint] = []
    /// `history` in the charts' 5-second slots, worked out once a reading instead of by every chart on every redraw.
    private(set) var buckets: [MacStatsPoint] = []
    /// This Mac's chip, GPU and memory; nil until they've been read (once, at the first start).
    private(set) var specs: HardwareSpecs?
    @ObservationIgnored private var readingSpecs = false
    /// Settings > Mac Stats > "Update every".
    var interval: Duration = .seconds(2)
    /// Set while a page that lists the busiest apps is open: running `ps` every time otherwise would be waste.
    var wantsProcesses = false {
        didSet { if wantsProcesses && !oldValue { refreshSoon() } }
    }
    /// The stats panel is open: the readings only it shows (energy, and the temperatures and fans when the menu bar
    /// doesn't show them) are taken, and the charts' slots are worked out.
    var panelOpen = false {
        didSet {
            guard panelOpen != oldValue else { return }
            buckets = panelOpen ? ChartHistory.buckets(history) : []
        }
    }
    /// The menu bar item shows a temperature or the fan speed.
    var menuNeedsThermal = false

    /// The energy the whole Mac has used since Dynamic Peninsula opened (the Power page), counted at every reading.
    private(set) var energyUsed = EnergyTally()
    /// The same, an hour at a time over the last 10 days, kept on disk (the Power page's Last 24 Hours / Last 10 Days).
    private(set) var energyHistory = EnergyHistory.load()
    @ObservationIgnored private var historySaved = Date()

    static let historySpan: TimeInterval = 10 * 60
    /// The app lists are read no more often than this (seconds).
    static let processEvery: TimeInterval = 2
    @ObservationIgnored private var lastProcessRead = Date.distantPast

    @ObservationIgnored private let sampler = MacStatsSampler()
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The display is asleep or the screen locked: nobody can see the readings, so none are taken.
    @ObservationIgnored private var displayAsleep = false
    @ObservationIgnored private var screenLocked = false
    private var paused: Bool { displayAsleep || screenLocked }

    var running: Bool { task != nil }

    init() {
        // The singleton lives as long as the app: nothing to remove.
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.displayAsleep = true; $0.energyHistory.save() }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.displayAsleep = false }
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.screenLocked = true }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.screenLocked = false }
        // Keep the last minute's energy on quitting (and as the display sleeps, above).
        observe(NotificationCenter.default, NSApplication.willTerminateNotification) { $0.energyHistory.save() }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ change: @escaping @MainActor (MacStats) -> Void) {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let was = self.paused
                change(self)
                // Waking: a reading at once, not at the end of the long wait.
                if was && !self.paused { self.refreshSoon() }
            }
        }
    }

    func start() {
        guard task == nil else { return }
        readSpecs()
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if !self.paused { await self.read() }
                // Asleep: look again rarely (waking up reads at once). Otherwise a little give lets the system run
                // this together with other wake-ups.
                let wait: Duration = self.paused ? .seconds(30) : self.interval
                try? await Task.sleep(for: wait, tolerance: .milliseconds(250))
            }
        }
    }

    private func readSpecs() {
        guard specs == nil, !readingSpecs else { return }
        readingSpecs = true
        Task {
            specs = await Task.detached(priority: .utility) { HardwareSpecs.read() }.value
            readingSpecs = false
        }
    }

    /// Stops reading and forgets the history, as when Mac Stats is turned off.
    func stop() {
        task?.cancel()
        task = nil
        history = []
        buckets = []
    }

    private func read(processes: Bool? = nil) async {
        var processes = processes ?? wantsProcesses
        // `ps` and the lookups behind it cost more than the rest of a reading together: at the 1 s setting the app
        // lists update every other reading.
        if processes, !snapshot.topCPU.isEmpty, Date().timeIntervalSince(lastProcessRead) < Self.processEvery - 0.2 { processes = false }
        if processes { lastProcessRead = Date() }
        let needs = MacStatsNeeds(thermal: menuNeedsThermal || panelOpen, energy: panelOpen, board: panelOpen)
        var s = await sampler.sample(processes: processes, needs: needs)
        guard task != nil else { return }
        if processes {
            // Names and icons are looked up once and kept: done here, a page's first showing doesn't stall on them.
            _ = ProcessNames.group(s.topCPU)
            _ = ProcessNames.group(s.topMemory)
            _ = ProcessNames.group(s.topGPU)
        } else {
            // The lists from the last reading that had them, so a page shows them at once and updates them after.
            s.topCPU = snapshot.topCPU
            s.topMemory = snapshot.topMemory
            s.topGPU = snapshot.topGPU
        }
        if let stretch = energyUsed.add(s) {
            energyHistory.add(stretch)
            // Written once a minute, and on quitting (`init`), not every second.
            if s.date.timeIntervalSince(historySaved) >= 60 {
                historySaved = s.date
                energyHistory.save()
            }
        }
        snapshot = s
        if let point = MacStatsPoint(s) {
            history.append(point)
            let cutoff = s.date.addingTimeInterval(-Self.historySpan)
            if let first = history.firstIndex(where: { $0.date >= cutoff }), first > 0 { history.removeFirst(first) }
            // Only the open panel's charts use the slots.
            if panelOpen { buckets = ChartHistory.buckets(history) }
        }
    }

    /// One reading with the app lists as the panel opens, so they're there before a page is opened.
    func prefetchProcesses() {
        guard task != nil else { return }
        Task { [weak self] in await self?.read(processes: true) }
    }

    /// Fills the app lists straight away when a page opens, instead of waiting for the next reading.
    private func refreshSoon() {
        guard task != nil else { return }
        Task { [weak self] in await self?.read() }
    }

    /// When the Mac started, for "Up 6 days, 10 hr".
    nonisolated static let bootDate: Date? = {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0, tv.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec))
    }()
}

// MARK: - Energy since opening

/// The whole Mac's energy use since Dynamic Peninsula opened, added up from each reading's draw (SMC `PSTR`) and split
/// by where it came from: the charger's input (`PDTR`) first, the battery for the rest (RESEARCH.md "Battery stats").
/// Readings stop while the display sleeps or the screen is locked, so that time isn't counted; neither is a gap longer
/// than `longestGap` (a sleep), rather than guessing what the Mac drew meanwhile.
struct EnergyTally: Sendable {
    /// Watt-hours.
    private(set) var total: Double = 0
    private(set) var fromBattery: Double = 0
    private(set) var fromCharger: Double = 0
    /// The first reading counted.
    private(set) var since: Date?
    /// The Mac reports the charger's input (`PDTR`), so the battery/charger split can be shown.
    private(set) var split = false
    private var last: (date: Date, watts: Double, charger: Double?)?

    static let longestGap: TimeInterval = 15

    /// Counts a reading, and gives what the stretch since the last one added (for `EnergyHistory`), if anything.
    @discardableResult
    mutating func add(_ s: MacStatsSnapshot) -> EnergyHistory.Stretch? {
        guard let watts = s.systemWatts else { return nil }
        // A reading that missed the charger's figure keeps the last one (the charger rarely changes in a second).
        let chargerNow = s.chargerWatts ?? last?.charger
        if chargerNow != nil { split = true }
        defer { last = (s.date, watts, chargerNow) }
        guard let last else {
            since = since ?? s.date
            return nil
        }
        let seconds = s.date.timeIntervalSince(last.date)
        guard seconds > 0, seconds <= Self.longestGap else { return nil }
        // Each stretch at the mean of its two ends.
        let mean = (last.watts + watts) / 2
        let wh = mean * seconds / 3600
        total += wh
        var stretch = EnergyHistory.Stretch(date: s.date, seconds: seconds, battery: wh, charger: 0)
        if let a = last.charger, let b = chargerNow {
            let charger = min(mean, (a + b) / 2)
            stretch.charger = charger * seconds / 3600
            stretch.battery = (mean - charger) * seconds / 3600
        }
        fromCharger += stretch.charger
        fromBattery += stretch.battery
        return stretch
    }

    /// When this copy of the app started (the kernel's record of the process), for "Since Dynamic Peninsula opened".
    static let launched: Date? = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return nil }
        let t = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1e6)
    }()
}

/// The energy used each hour over the last 10 days, split into battery and charger, kept in Application Support so it
/// lasts through quitting, updates and restarts. About 240 small entries; nothing leaves the Mac.
struct EnergyHistory: Sendable, Codable, Equatable {
    struct Hour: Sendable, Codable, Equatable, Identifiable {
        /// The hour's start.
        var start: Date
        /// Watt-hours.
        var battery: Double = 0
        var charger: Double = 0
        /// How long was counted in it.
        var seconds: Double = 0
        var total: Double { battery + charger }
        var id: Date { start }
    }

    /// What one reading added.
    struct Stretch: Sendable {
        var date: Date
        var seconds: Double
        var battery: Double
        var charger: Double
    }

    private(set) var hours: [Hour] = []

    static let keep: TimeInterval = 10 * 86400

    mutating func add(_ s: Stretch, calendar: Calendar = .current) {
        guard let start = calendar.dateInterval(of: .hour, for: s.date)?.start else { return }
        if hours.last?.start != start { hours.append(Hour(start: start)) }
        hours[hours.count - 1].battery += s.battery
        hours[hours.count - 1].charger += s.charger
        hours[hours.count - 1].seconds += s.seconds
        let cutoff = s.date.addingTimeInterval(-Self.keep)
        if let first = hours.firstIndex(where: { $0.start >= cutoff }), first > 0 { hours.removeFirst(first) }
    }

    /// The last 24 hours, oldest first, one entry per hour (empty hours included).
    func lastDay(now: Date = Date(), calendar: Calendar = .current) -> [Hour] {
        guard let thisHour = calendar.dateInterval(of: .hour, for: now)?.start else { return [] }
        let byStart = Dictionary(hours.map { ($0.start, $0) }, uniquingKeysWith: { a, _ in a })
        return (0..<24).reversed().compactMap { back in
            calendar.date(byAdding: .hour, value: -back, to: thisHour).map { byStart[$0] ?? Hour(start: $0) }
        }
    }

    /// The last 10 days, oldest first, one entry per day (empty days included).
    func lastTenDays(now: Date = Date(), calendar: Calendar = .current) -> [Hour] {
        let today = calendar.startOfDay(for: now)
        var days: [Date: Hour] = [:]
        for h in hours {
            let d = calendar.startOfDay(for: h.start)
            var day = days[d] ?? Hour(start: d)
            day.battery += h.battery
            day.charger += h.charger
            day.seconds += h.seconds
            days[d] = day
        }
        return (0..<10).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: today).map { days[$0] ?? Hour(start: $0) }
        }
    }

    static var file: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.marcogad.islet", isDirectory: true)
            .appendingPathComponent("Energy History.json")
    }

    static func load() -> EnergyHistory {
        guard let file, let data = try? Data(contentsOf: file),
              var h = try? JSONDecoder().decode(EnergyHistory.self, from: data) else { return EnergyHistory() }
        let cutoff = Date().addingTimeInterval(-keep)
        h.hours.removeAll { $0.start < cutoff }
        return h
    }

    func save() {
        guard let file = Self.file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) { try? data.write(to: file, options: .atomic) }
    }
}

// MARK: - Warnings

/// How worried a figure should look: the menu bar's own colour, yellow or red (DESIGN.md "Mac Stats (1.7)", Colours).
enum StatLevel: Int, Sendable, Comparable {
    case normal, warning, critical

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// CPU core groups and the GPU: above 70% and above 90%.
    init(load: Double) { self = load > 0.9 ? .critical : load > 0.7 ? .warning : .normal }

    /// From 80 °C and from 95 °C.
    init(celsius: Double) { self = celsius >= 95 ? .critical : celsius >= 80 ? .warning : .normal }

    init(_ pressure: MemoryPressure) {
        switch pressure {
        case .normal: self = .normal
        case .warning: self = .warning
        case .critical: self = .critical
        }
    }
}

/// Holds a level until a new one has lasted `hold` seconds, so a short spike (or dip) doesn't flash.
struct LevelHold: Sendable, Equatable {
    var hold: TimeInterval = 5
    private(set) var level: StatLevel = .normal
    private var pending: StatLevel?
    private var since: Date?

    init(hold: TimeInterval = 5) { self.hold = hold }

    @discardableResult
    mutating func update(_ raw: StatLevel, at now: Date) -> StatLevel {
        if raw == level {
            pending = nil
            since = nil
        } else if raw == pending, let since {
            if now.timeIntervalSince(since) >= hold {
                level = raw
                pending = nil
                self.since = nil
            }
        } else {
            pending = raw
            since = now
        }
        return level
    }
}

/// One fan (the 14″ MacBook Pro with a base chip, or the 13″ with M1 or M2): the words say "the fan" (owner, 2026-12-03).
extension MacStats {
    var oneFan: Bool { snapshot.fans.count == 1 }
}
