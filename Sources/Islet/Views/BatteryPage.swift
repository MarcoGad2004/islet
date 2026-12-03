import SwiftUI

/// The battery page, opened from the battery chip in the panel's header: the charge and what it's doing, then four
/// glass tiles (maximum capacity, cycles, the charger or the power draw, time to full or left), and the capacity in
/// mAh with a link to Battery settings. The numbers refresh every second while it's open (`PowerMonitor.watchDetails`).
struct BatteryPage: View {
    let power: PowerMonitor

    var body: some View {
        let s = power.state, d = power.details
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                BatteryGlyph(percent: s.percent, tint: Self.tint(s), bolt: s.charging || s.onAC, limit: d.chargeLimit)
                    .frame(width: BatteryMetrics.width(height: 22), height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    RollingNumber(value: Double(s.percent) / 100, suffix: "%", size: 28)
                        .foregroundStyle(Color.isletText)
                    Text(Self.status(s, limit: d.chargeLimit)).font(.system(size: 11)).foregroundStyle(Color.isletSecondary).lineLimit(1)
                }
                Spacer()
                if let limit = d.chargeLimit {
                    // macOS lets only System Settings change the limit, so this opens it there.
                    Button { SystemSettings.open(SystemSettings.battery) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "battery.75percent").font(.system(size: 10, weight: .semibold))
                            Text("Limit \(limit)%").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.isletTertiary)
                        }
                        .foregroundStyle(Color.isletText)
                        .padding(.horizontal, 9).frame(height: 22).background(IsletCard(shape: Capsule()))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.isletPress)
                    .help("Charging stops at \(limit)%. Change it in Battery settings.")
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 60)
            .padding(.top, 4)

            HStack(spacing: 10) {
                // What System Settings says when we have it; our own full-charge vs design ratio until then.
                if let h = power.reportedHealth {
                    StatTile(label: "CAPACITY", value: "\(h.percent)%", detail: h.condition)
                } else {
                    StatTile(label: "CAPACITY", value: d.health.map { "\($0)%" } ?? "–",
                             detail: d.health.map { $0 >= 80 ? "Normal" : "Worn" } ?? "Maximum")
                }
                StatTile(label: "CYCLES", value: d.cycles.map { "\($0)" } ?? "–",
                         detail: d.designCycles.map { "of \($0)" } ?? "Charge cycles")
                if s.onAC {
                    StatTile(label: "CHARGER", value: d.adapterWatts.map { "\($0) W" } ?? "On",
                             detail: Self.chargeDetail(s, d))
                } else {
                    StatTile(label: "USING", value: Self.watts(d.systemWatts), detail: "Whole Mac")
                }
                lastTile(s, d)
            }
            .padding(.top, 10)

            EnergyModeRow(controller: .shared, onAC: s.onAC)
                .padding(.top, 12)
                .onChange(of: s.onAC) { PowerModeController.shared.refresh() }

            ChargingRuleRow(rules: .shared, onAC: s.onAC)
                .padding(.top, 10)

            Spacer(minLength: 0)
            HStack {
                if let now = d.currentMAh, let full = d.fullMAh {
                    Text("\(now.formatted()) of \(full.formatted()) mAh").font(.system(size: 10)).foregroundStyle(Color.isletTertiary)
                        .monospacedDigit()
                }
                Spacer()
                SettingsLink(title: "Battery Settings…", pane: SystemSettings.battery)
            }
            .padding(.leading, 8).padding(.bottom, 4)
        }
    }

    /// Never the same as the tile beside it: the time to full or left (macOS's estimate, or worked out from the energy
    /// left and the power flowing), else what the charger is powering, else the energy stored.
    @ViewBuilder private func lastTile(_ s: PowerMonitor.State, _ d: PowerMonitor.Details) -> some View {
        let target = d.chargeLimit ?? 100
        if s.charging, let m = Self.minutesToFull(d, target: target) ?? s.minutesToFull {
            // To the charge limit when there is one (macOS's own estimate is to 100%).
            StatTile(label: target < 100 ? "UNTIL \(target)%" : "UNTIL FULL", value: Self.duration(m),
                     detail: target < 100 ? "Charge limit" : "At this rate")
        } else if s.onAC, let limit = d.chargeLimit, s.percent >= limit - 1 {
            StatTile(label: "CHARGED", value: "\(limit)%", detail: "Holding at limit")
        } else if !s.onAC, let m = s.minutesToEmpty ?? Self.minutesLeft(d) {
            StatTile(label: "TIME LEFT", value: Self.duration(m), detail: s.minutesToEmpty == nil ? "At this rate" : "Estimated")
        } else if s.onAC, d.systemWatts != nil {
            StatTile(label: "USING", value: Self.watts(d.systemWatts), detail: "From the charger")
        } else {
            StatTile(label: "ENERGY", value: d.storedWh.map { "\(Int($0.rounded())) Wh" } ?? "–",
                     detail: d.fullWh.map { "of \(Int($0.rounded())) Wh" } ?? "Stored")
        }
    }

    /// Energy left over what the Mac is drawing now.
    private static func minutesLeft(_ d: PowerMonitor.Details) -> Int? {
        guard let wh = d.storedWh, let w = d.systemWatts, w > 0.5 else { return nil }
        return Int((wh / w * 60).rounded())
    }

    /// Energy still to go in, up to `target` percent, over the power the battery charges at.
    ///
    /// Charging slows near the top (the charger holds the voltage and the current tapers): above `taperFrom` the
    /// energy is counted at half the power. The power below the taper is what flows into the battery now, but no less
    /// than what the charger can spare over the Mac's own draw (capped at a 0.7C charge): right after plug-in the
    /// current is still ramping up, and taken alone it once showed "3.5 hours" for 20 to 85% on a 60 W charger, where
    /// the steady readings a minute later gave about an hour (2026-11-30). macOS's own time isn't used to pace it: it
    /// comes about 90 s after plug-in, and whether it runs to 100% or to the limit isn't known.
    static func minutesToFull(_ d: PowerMonitor.Details, target: Int) -> Int? {
        guard let now = d.storedWh, let full = d.fullWh, full > 0 else { return nil }
        let knee = full * taperFrom
        // Energy to go, weighted: the part above the knee counts double (it goes in at half the power).
        func units(_ goal: Double) -> Double { max(0, min(goal, knee) - now) + 2 * max(0, goal - max(now, knee)) }
        let goal = full * Double(target) / 100
        let need = units(goal)
        guard need > 0 else { return nil }
        let measured = d.batteryWatts.map { now >= knee ? $0 * 2 : $0 } ?? 0
        let spare = d.adapterWatts.map { min(Double($0) * 0.9 - (d.systemWatts ?? 0), full * 0.7) } ?? 0
        let base = max(measured, spare)
        guard base > 0.5 else { return nil }
        return Int((need / base * 60).rounded())
    }

    /// Where charging starts to slow, as a share of full.
    static let taperFrom = 0.8

    private static func tint(_ s: PowerMonitor.State) -> Color {
        if s.charging || s.charged { return .isletGreen }
        if !s.onAC && s.percent <= 20 { return .isletRed }
        return .isletText
    }

    static func status(_ s: PowerMonitor.State, limit: Int? = nil) -> String {
        if s.charged { return "Fully charged" }
        if s.onHold {
            // The reason only when it's known (a charging rule, or the limit), else just on hold (owner, 2026-12-03).
            if let rule = ChargingRules.shared.decision, rule.limit < 100, s.percent >= rule.limit - 1 {
                return "Charging on hold · \(rule.rule.title) rule"
            }
            if let limit, s.percent >= limit - 1 { return "Charging on hold at your \(limit)% limit" }
            return "Charging on hold"
        }
        if let limit, s.onAC, s.percent >= limit - 1 { return "Charged to your \(limit)% limit" }
        if s.charging { return limit != nil ? "Charging to \(limit!)%" : s.minutesToFull.map { "Charging · \(duration($0)) until full" } ?? "Charging" }
        if s.onAC { return "Plugged in, not charging" }
        return s.minutesToEmpty.map { "On battery · \(duration($0)) left" } ?? "On battery"
    }

    private static func chargeDetail(_ s: PowerMonitor.State, _ d: PowerMonitor.Details) -> String {
        if s.charging, let w = d.batteryWatts, w > 0.5 { return "\(watts(w)) to battery" }
        return s.charging ? "Charging" : "Not charging"
    }

    static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }

    static func watts(_ w: Double?) -> String {
        guard let w else { return "–" }
        return w < 10 ? String(format: "%.1f W", w) : "\(Int(w.rounded())) W"
    }
}

/// The charging rule in force (Charging rules, 2.0): "Home rule · holding at 80%" and, on the charger, Charge to Full
/// Now, which lets it charge to 100% until it's unplugged. Nothing while no rule applies.
struct ChargingRuleRow: View {
    let rules: ChargingRules
    var onAC: Bool

    var body: some View {
        if let d = rules.decision {
            HStack(spacing: 10) {
                Image(systemName: d.rule.symbol).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(d.rule == .overnight ? Color(hex: 0x5E5CE6) : Color(hex: 0x0A84FF))
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title(d)).font(.system(size: 12, weight: .semibold)).foregroundStyle(IsletInk.primary).lineLimit(1)
                    Text(detail(d)).font(.system(size: 10)).foregroundStyle(IsletInk.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 8)
                if onAC, d.limit < 100, !rules.fullNow {
                    Button { rules.chargeToFullNow() } label: {
                        Text("Charge to Full Now").font(.system(size: 11, weight: .semibold)).foregroundStyle(IsletInk.primary)
                            .padding(.horizontal, 10).frame(height: 22).background(IsletCard(shape: Capsule()))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.isletPress)
                }
            }
            .padding(.horizontal, 8)
        }
    }

    private func title(_ d: ChargingDecision) -> String {
        if rules.fullNow { return "Charging to full this time" }
        if d.finishing, let by = d.fullBy { return "Overnight · full by \(by.formatted(date: .omitted, time: .shortened))" }
        return d.limit >= 100 ? "\(d.rule.title) rule · charging to full" : "\(d.rule.title) rule · holding at \(d.limit)%"
    }

    private func detail(_ d: ChargingDecision) -> String {
        if rules.fullNow { return "The rule is back when you unplug" }
        if d.rule == .overnight, let by = d.fullBy { return "Charges the rest in time for \(by.formatted(date: .omitted, time: .shortened))" }
        if let usual = rules.usualLimit { return usual >= 100 ? "Otherwise it charges to full" : "Otherwise it charges to \(usual)%" }
        return "Charging rules in Settings"
    }
}

/// Energy Mode for the source in use: Low Power, Automatic, High Power. The first change asks for the admin password
/// once (`PowerModeController`). On the battery page the title sits beside the switch; in the menu bar battery's stats
/// (`stacked`) it is a section title over a full-width switch. The ink follows the surface (`IsletInk`).
struct EnergyModeRow: View {
    let controller: PowerModeController
    var onAC: Bool
    var stacked = false
    @Environment(\.isletPlatters) private var platters

    private static let order: [(PowerModeController.Mode, String, String, Color)] = [
        (.low, "Low Power", "tortoise.fill", Color(hex: 0xFFD60A)),
        (.automatic, "Automatic", "gauge.with.dots.needle.50percent", Color.isletText),
        (.high, "High Power", "hare.fill", Color(hex: 0xFF9F0A)),
    ]

    var body: some View {
        if let mode = controller.mode {
            if stacked {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Energy Mode").font(.system(size: 13)).foregroundStyle(IsletInk.secondary)
                        Spacer()
                        Text(onAC ? "On power adapter" : "On battery").font(.system(size: 11)).foregroundStyle(IsletInk.tertiary)
                    }
                    picker(mode, fill: true)
                    if let e = controller.error {
                        Text(e).font(.system(size: 11)).foregroundStyle(Color.isletRedText).lineLimit(2)
                    } else if let p = profileNote {
                        Text(p).font(.system(size: 11)).foregroundStyle(IsletInk.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Energy Mode").font(.system(size: 12, weight: .semibold)).foregroundStyle(IsletInk.primary)
                        if let e = controller.error {
                            Text(e).font(.system(size: 10)).foregroundStyle(Color.isletRedText).lineLimit(1).minimumScaleFactor(0.8)
                        } else if let p = profileNote {
                            Text(p).font(.system(size: 10)).foregroundStyle(IsletInk.secondary).lineLimit(1).minimumScaleFactor(0.8)
                        } else {
                            Text(onAC ? "On power adapter" : "On battery").font(.system(size: 10)).foregroundStyle(IsletInk.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    picker(mode, fill: false)
                }
                .padding(.horizontal, 8)
            }
        }
    }

    /// While a fan profile set Energy Mode (Fan profiles, 2.0). Choosing a mode here ends it.
    private var profileNote: String? {
        let profiles = FanProfiles.shared
        if profiles.profile == .quiet { return "Set by the Quiet fan profile" }
        if profiles.profile == .cool && profiles.highPower { return "Set by the Cool fan profile" }
        return nil
    }

    private func picker(_ mode: PowerModeController.Mode, fill: Bool) -> some View {
        HStack(spacing: 2) {
            // High Power only where this Mac has it.
            ForEach(Self.order.filter { $0.0 != .high || controller.hasHighPower || mode == .high }, id: \.0) { item in
                let selected = item.0 == mode
                Button { controller.set(item.0, onAC: onAC) } label: {
                    HStack(spacing: fill ? 4 : 5) {
                        Image(systemName: item.2).font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(selected ? AnyShapeStyle(item.0 == .automatic || platters ? AnyShapeStyle(IsletInk.onKnob) : AnyShapeStyle(item.3))
                                             : AnyShapeStyle(IsletInk.tertiary))
                        Text(item.1).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(selected ? IsletInk.onKnob : IsletInk.secondary)
                            .lineLimit(1)
                            // Full width (the battery panel's Energy Mode platter): the three share what's there and
                            // tighten a little rather than push past it. A fixed size here made the switch wider than
                            // the platter, which pushed every section of the panel off centre (owner, 2026-12-02).
                            .fixedSize(horizontal: !fill, vertical: false)
                            .allowsTightening(true).minimumScaleFactor(fill ? 0.8 : 1)
                    }
                    .padding(.horizontal, fill ? 4 : 10).frame(maxWidth: fill ? .infinity : nil).frame(height: 26)
                    .background { if selected { IsletKnob(shape: Capsule()) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.isletPress)
            }
        }
        .padding(3)
        .background(Capsule().fill(IsletInk.faint))
        .opacity(controller.busy ? 0.6 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: mode)
    }
}

/// One stat on the battery page: a small caps label, the number, a line under it. Glass, like the control tiles.
private struct StatTile: View {
    var label: String
    var value: String
    var detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 9, weight: .semibold)).tracking(0.7).foregroundStyle(Color.isletTertiary)
            Text(value).font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(Color.isletText).lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.identity)
            Text(detail).font(.system(size: 10)).foregroundStyle(Color.isletSecondary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 72)
        .background(IsletCard(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)))
        .animation(.easeOut(duration: 0.3), value: value)
    }
}

/// A battery in the shared shape (`BatteryBody`), with a bolt while plugged in and a tick at the charge limit. Frame
/// it `BatteryMetrics.width(height:)` by the height.
struct BatteryGlyph: View {
    var percent: Int
    var tint: Color
    var bolt: Bool
    /// A tick across the body at the charge limit.
    var limit: Int?

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let w = h * BatteryMetrics.bodyLength
            BatteryBody(level: Double(percent) / 100, tint: tint) {
                ZStack(alignment: .leading) {
                    if let limit {
                        Rectangle().fill(Color.isletText.opacity(0.6)).frame(width: 1.2, height: h + 4)
                            .offset(x: w * CGFloat(limit) / 100 - 0.6)
                    }
                    if bolt {
                        Image(systemName: "bolt.fill").font(.system(size: h * 0.62, weight: .bold))
                            .foregroundStyle(Color.white)
                            .shadow(color: .black.opacity(0.5), radius: 1)
                            .frame(width: w, height: h)
                    }
                }
                .frame(width: w, height: h, alignment: .leading)
            }
            .animation(.levelGlide, value: percent)
        }
    }
}
