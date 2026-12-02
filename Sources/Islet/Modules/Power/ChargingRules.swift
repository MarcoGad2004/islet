import AppKit
import CoreLocation
import CoreWLAN
import Observation

/// Charging rules (2.0, owner 2026-12-02; DESIGN.md "Charging rules (2.0)"): macOS's own charge limit
/// (`MacChargeLimit`) changed to suit where the Mac is and when. Three rules, and the first that fits wins:
///
/// - Overnight: from a start time to a "full by" time it holds at a lower limit, then lifts the limit to 100% in time
///   to be full by then.
/// - Home: on one of the home Wi-Fi networks, or near the home spot. One limit, or one for Monday to Friday and
///   another for the weekend.
/// - Away: anywhere else.
///
/// With no rule fitting, or rules off, the person's usual limit (the one they set in Battery settings) stands; it is
/// put back when rules are turned off and when the app quits. Changing the limit in Battery settings while a rule
/// holds makes that the new usual limit.
struct ChargingRulesConfig: Codable, Equatable, Sendable {
    var enabled = false
    var notify = true

    var overnightOn = true
    /// Minutes after midnight.
    var overnightStart = 23 * 60
    var overnightFullBy = 7 * 60
    var overnightHold = 80

    var homeOn = true
    var homeNetworks: [String] = []
    var homePlace: Place?
    var homeLimit = 90
    var weekendDifferent = false
    var weekendLimit = 80

    var awayOn = false
    var awayLimit = 100

    struct Place: Codable, Equatable, Sendable {
        var latitude: Double
        var longitude: Double
    }

    /// Within this many metres of the home spot counts as home. A Mac places itself from nearby Wi-Fi, to about a block.
    static let homeRadius: Double = 200
}

enum ChargingRule: String, Sendable {
    case overnight, home, away

    var title: String {
        switch self {
        case .overnight: "Overnight"
        case .home: "Home"
        case .away: "Away"
        }
    }

    var symbol: String {
        switch self {
        case .overnight: "moon.fill"
        case .home: "house.fill"
        case .away: "figure.walk"
        }
    }
}

/// What the rules want now.
struct ChargingDecision: Equatable, Sendable {
    var rule: ChargingRule
    var limit: Int
    /// Overnight: when it will be full.
    var fullBy: Date?
    /// Overnight: the limit is lifted now, so it's full by `fullBy`.
    var finishing = false
}

extension ChargingRulesConfig {
    /// Minutes from the overnight hold to full: about 2 minutes a percent (the last stretch charges slowly) and a
    /// quarter of an hour to spare.
    static func minutesToFinish(from hold: Int) -> Int { max(0, 100 - hold) * 2 + 15 }

    /// The rule for this moment. `home` is whether the Mac is on a home network or near the home spot.
    func decide(at date: Date, home: Bool, calendar: Calendar = .current) -> ChargingDecision? {
        guard enabled else { return nil }
        if overnightOn, let d = overnight(at: date, calendar: calendar) { return d }
        if homeOn, home {
            let weekend = weekendDifferent && calendar.isDateInWeekend(date)
            return ChargingDecision(rule: .home, limit: weekend ? weekendLimit : homeLimit)
        }
        if awayOn, !home { return ChargingDecision(rule: .away, limit: awayLimit) }
        return nil
    }

    /// Whether the Mac is home: on one of the networks, or within `homeRadius` of the spot.
    func isHome(ssid: String?, location: CLLocation?) -> Bool {
        if let ssid, homeNetworks.contains(ssid) { return true }
        if let homePlace, let location {
            let spot = CLLocation(latitude: homePlace.latitude, longitude: homePlace.longitude)
            return location.distance(from: spot) <= Self.homeRadius + max(0, location.horizontalAccuracy)
        }
        return false
    }

    /// Overnight's decision, or nil outside its hours.
    func overnight(at date: Date, calendar: Calendar) -> ChargingDecision? {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let now = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        let start = overnightStart % 1440, end = overnightFullBy % 1440
        guard start != end else { return nil }
        func within(_ m: Int, _ from: Int, _ to: Int) -> Bool { from < to ? (m >= from && m < to) : (m >= from || m < to) }
        guard within(now, start, end) else { return nil }
        // The full-by time this window ends with: today, or tomorrow when it's still before midnight.
        let day = calendar.startOfDay(for: date)
        var fullBy = calendar.date(byAdding: .minute, value: end, to: day) ?? date
        if fullBy <= date { fullBy = calendar.date(byAdding: .day, value: 1, to: fullBy) ?? fullBy }
        let lift = fullBy.addingTimeInterval(-Double(Self.minutesToFinish(from: overnightHold)) * 60)
        let finishing = date >= lift
        return ChargingDecision(rule: .overnight, limit: finishing ? 100 : overnightHold, fullBy: fullBy, finishing: finishing)
    }
}

@MainActor @Observable
final class ChargingRules: NSObject, CLLocationManagerDelegate {
    static let shared = ChargingRules()

    private(set) var config: ChargingRulesConfig
    /// The rule in force now, if any.
    private(set) var decision: ChargingDecision?
    /// "Charge to Full Now": the rules stand aside until the charger comes out.
    private(set) var fullNow = false
    /// The limit Battery settings had before the rules changed it, put back when they stop.
    private(set) var usualLimit: Int?
    /// macOS can keep to a charge limit on this Mac.
    private(set) var supported = false
    private(set) var offered = MacChargeLimit.fallback
    /// The last place macOS gave, for the home spot.
    private(set) var location: CLLocation?
    private(set) var locationStatus = CLAuthorizationStatus.notDetermined

    /// A rule started holding while plugged in: the notch says so.
    @ObservationIgnored var onHold: (@MainActor (ChargingDecision, Int) -> Void)?
    /// The Wi-Fi network joined now.
    @ObservationIgnored var currentSSID: @MainActor () -> String? = { CWWiFiClient.shared().interface()?.ssid() }
    /// On the charger, and the charge.
    @ObservationIgnored var powerState: @MainActor () -> (onAC: Bool, percent: Int) = { (false, 0) }

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private let locator = CLLocationManager()
    @ObservationIgnored private var lastLocate = Date.distantPast
    /// What Charging rules set last, to tell its own change from one made in Battery settings.
    @ObservationIgnored private var applied: Int? {
        get { UserDefaults.standard.object(forKey: Self.appliedKey) as? Int }
        set { UserDefaults.standard.set(newValue, forKey: Self.appliedKey) }
    }
    /// The rule and limit the notch last announced, until the charger comes out.
    @ObservationIgnored private var announced: ChargingDecision?
    @ObservationIgnored private var wasOnAC = false

    private static let configKey = "chargingRules"
    private static let usualKey = "chargingRulesUsualLimit"
    private static let appliedKey = "chargingRulesApplied"

    override init() {
        if let data = UserDefaults.standard.data(forKey: Self.configKey),
           let saved = try? JSONDecoder().decode(ChargingRulesConfig.self, from: data) {
            config = saved
        } else {
            config = ChargingRulesConfig()
        }
        usualLimit = UserDefaults.standard.object(forKey: Self.usualKey) as? Int
        super.init()
    }

    func start() {
        supported = MacChargeLimit.isSupported
        guard supported else { return }
        offered = MacChargeLimit.available()
        locator.delegate = self
        locationStatus = locator.authorizationStatus
        let t = Timer(timeInterval: 30, repeats: true) { _ in Task { @MainActor in ChargingRules.shared.apply() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                ChargingRules.shared.lastLocate = .distantPast
                ChargingRules.shared.apply()
            }
        }
        apply()
    }

    // MARK: - Settings

    func update(_ change: (inout ChargingRulesConfig) -> Void) {
        var c = config
        change(&c)
        guard c != config else { return }
        let wasOn = config.enabled
        config = c
        if let data = try? JSONEncoder().encode(c) { UserDefaults.standard.set(data, forKey: Self.configKey) }
        if wasOn && !c.enabled { restoreUsual() }
        apply()
    }

    /// The home spot becomes where the Mac is now (asks for Location the first time).
    func setHomeHere() {
        if locationStatus == .notDetermined { locator.requestWhenInUseAuthorization(); pendingHere = true; return }
        pendingHere = true
        locator.requestLocation()
    }
    @ObservationIgnored private var pendingHere = false

    /// Wi-Fi networks this Mac has joined before, for the home list.
    var knownNetworks: [String] {
        let profiles = CWWiFiClient.shared().interface()?.configuration()?.networkProfiles.array as? [CWNetworkProfile] ?? []
        var names = profiles.compactMap(\.ssid)
        if let s = currentSSID(), !names.contains(s) { names.insert(s, at: 0) }
        return names
    }

    /// "Charge to Full Now" from the Battery panel: to 100% this once, the rules again from the next plug-in.
    func chargeToFullNow() {
        fullNow = true
        apply()
    }

    // MARK: - Keeping the limit

    /// Works out the rule for now and sets macOS's limit to match.
    func apply() {
        guard supported else { return }
        let power = powerState()
        if wasOnAC && !power.onAC { fullNow = false; announced = nil }
        wasOnAC = power.onAC

        guard config.enabled else { decision = nil; return }
        guard let current = MacChargeLimit.current() else { return }
        // Not what the rules set: it was changed in Battery settings (or this is the first time), so it's the usual one.
        if applied == nil || applied != current {
            usualLimit = current
            UserDefaults.standard.set(current, forKey: Self.usualKey)
        }
        locateIfNeeded()
        let home = config.isHome(ssid: currentSSID(), location: location)
        let now = config.decide(at: Date(), home: home)
        decision = now
        let usual = usualLimit ?? current
        let target = MacChargeLimit.nearest(fullNow ? 100 : (now?.limit ?? usual), in: offered)
        if target != current {
            if MacChargeLimit.set(target) { applied = target }
        } else if now != nil || applied != nil {
            applied = target
        }
        if now == nil && target == usual { applied = nil }

        // Plugged in and holding under a rule: the notch says so once per plug-in (and again if the rule changes).
        if config.notify, power.onAC, !fullNow, let d = now, d.limit < 100, power.percent >= d.limit - 1,
           announced?.rule != d.rule || announced?.limit != d.limit {
            announced = d
            onHold?(d, power.percent)
        }
    }

    /// The usual limit back in Battery settings (rules turned off, or quitting).
    func restoreUsual() {
        guard supported, applied != nil else { return }
        if let usual = usualLimit, MacChargeLimit.current() != usual { MacChargeLimit.set(usual) }
        applied = nil
        decision = nil
    }

    func prepareForQuit() { restoreUsual() }

    // MARK: - Location (the home spot)

    private func locateIfNeeded() {
        guard config.homePlace != nil, locationStatus == .authorized || locationStatus == .authorizedAlways,
              Date().timeIntervalSince(lastLocate) > 15 * 60 else { return }
        lastLocate = Date()
        locator.requestLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in
            self.location = last
            if self.pendingHere {
                self.pendingHere = false
                self.update { $0.homePlace = .init(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude) }
            } else {
                self.apply()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.pendingHere = false }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.locationStatus = status
            if self.pendingHere, status == .authorized || status == .authorizedAlways { self.locator.requestLocation() }
        }
    }

    var locationAllowed: Bool { locationStatus == .authorized || locationStatus == .authorizedAlways }
}
