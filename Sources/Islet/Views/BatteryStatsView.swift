import AppKit
import Charts
import SwiftUI

/// The battery icon's stats (DESIGN.md "Menu bar battery"): the charge and what it's doing, the battery's condition,
/// the usage over the last 24 hours or 10 days (2.0) and where the power is going. The numbers refresh every second while it's open
/// (`PowerMonitor.watchDetails`).
struct BatteryStatsView: View {
    let power: PowerMonitor
    /// Opens the island's control center, for when the icon's click shows these stats instead.
    var openControls: () -> Void
    @Environment(\.isletAdaptiveInk) private var adaptiveInk
    @Environment(\.colorScheme) private var colorScheme

    /// The battery's ink: the panel's text colour, opaque, as the menu bar battery is in the menu bar. On the adaptive
    /// glass it follows the appearance (black on light glass, white on dark).
    private var glyphInk: NSColor {
        adaptiveInk ? (colorScheme == .dark ? .white : .black) : NSColor(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255, alpha: 1)
    }

    var body: some View {
        let s = power.state, d = power.details
        let rows = Self.chargeRows(s, d, unplugged: power.history.unpluggedAt)
        VStack(alignment: .leading, spacing: 0) {
            // 2.0: a hero card (the battery, the big percentage and one status line), then the battery's condition as
            // three tiles, then Energy Mode.
            HStack(spacing: 14) {
                // The menu bar battery, drawn bigger (owner, 2026-12-02): the same colours (green only while it charges,
                // red at 20% on battery, yellow in Low Power Mode), the bolt or plug, in the panel's solid text colour.
                // It used to be its own glyph whose `Color.primary` fill came out a dim grey on the glass.
                Image(nsImage: MenuBarBattery.image(percent: s.percent, charging: s.charging, onAC: s.onAC, lowPower: d.lowPower,
                                                    height: 24, pad: 0, ink: glyphInk))
                    .accessibilityLabel("Battery \(s.percent)%")
                VStack(alignment: .leading, spacing: 1) {
                    CountingText(value: Double(s.percent), style: .integer(suffix: "%"))
                        .font(IsletFont.numbers(.system(size: 24, weight: .semibold)))
                        .foregroundStyle(IsletInk.primary)
                        .animation(IsletSpring.smooth.animation, value: s.percent)
                    Text(rows.first.map { $0.0 == "Status" ? $0.1 : "\($0.0): \($0.1)" } ?? "")
                        .font(IsletFont.caption).foregroundStyle(IsletInk.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(IsletCard(shape: Self.platter))

            HStack(spacing: IsletSpace.tileGap) {
                tile(health(d), "Health")
                tile(d.cycles.map { "\($0)" } ?? "–", "Cycles")
                tile(d.temperature.map(Self.temperature) ?? "–", "Temperature")
            }
            .padding(.top, IsletSpace.tileGap)

            // 2.0 (owner, 2026-12-02, "one sheet of glass"): each section on its own flat platter, like Control Center's
            // modules, instead of hairlines between them.
            VStack(spacing: IsletSpace.tileGap) {
                platter {
                    VStack(spacing: 7) {
                        ForEach(rows.dropFirst(), id: \.0) { row($0.0, $0.1) }
                        row("Power Source", s.onAC ? (d.adapterName.map { "Power Adapter · \($0)" } ?? "Power Adapter") : "Battery Power")
                        // The Energy Mode switch below shows it when this Mac has energy modes.
                        if d.lowPower && PowerModeController.shared.mode == nil { row("Low Power Mode", "On") }
                    }
                }
                if PowerModeController.shared.mode != nil {
                    platter { EnergyModeRow(controller: .shared, onAC: s.onAC, stacked: true) }
                }
                platter { EnergyAppsSection(apps: power.energyApps.significant) }
                platter { UsageSection(history: power.history, state: s) }
                platter {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Power distribution").font(.system(size: 13)).foregroundStyle(IsletInk.secondary)
                        PowerFlow(state: s, details: d).padding(.top, 8)
                    }
                }
            }
            .padding(.top, IsletSpace.tileGap)
            HStack {
                Button(action: openControls) {
                    HStack(spacing: 5) {
                        Image(systemName: "switch.2").font(.system(size: 10, weight: .semibold))
                        Text("Controls").font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(IsletInk.primary)
                    .padding(.horizontal, 10).frame(height: 22)
                    .background(IsletCard(shape: Capsule()))
                    .contentShape(Capsule())
                }
                .buttonStyle(.isletPress)
                .help("Open Dynamic Peninsula's control center")
                Spacer()
                SettingsLink(title: "Battery Settings…", pane: SystemSettings.battery)
            }
            .padding(.top, 10)
            .padding(.horizontal, 4)
        }
        // 12 pt inside the 24 pt panel, so the platters' 12 pt corners nest (2.0).
        .padding(12)
        .frame(width: 300)
        .animation(IsletSpring.smooth.animation, value: s.percent)
        .onChange(of: s.onAC) { PowerModeController.shared.refresh() }
    }

    private static let platter = RoundedRectangle(cornerRadius: IsletRadius.platter, style: .continuous)

    /// A section on its own flat platter, full width.
    private func platter(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(IsletCard(shape: Self.platter))
    }

    /// One of the condition tiles: the figure over its name.
    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(IsletFont.numbers(IsletFont.headline)).foregroundStyle(IsletInk.primary).lineLimit(1).minimumScaleFactor(0.8)
            // "Temperature" is the longest; it tightens and then shrinks a little rather than cutting off (owner, 2026-12-01).
            Text(label).font(IsletFont.caption).foregroundStyle(IsletInk.secondary).lineLimit(1)
                .allowsTightening(true).minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(IsletCard(shape: Self.platter))
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(IsletInk.secondary)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(IsletInk.primary).monospacedDigit().lineLimit(1)
        }
        .font(.system(size: 13))
    }

    private func health(_ d: PowerMonitor.Details) -> String {
        if let h = power.reportedHealth { return h.condition == "Normal" ? "\(h.percent)%" : "\(h.percent)% · \(h.condition)" }
        return d.health.map { "\($0)%" } ?? "–"
    }

    /// What the charge is doing: the time to full or left, and how long since the charger came out.
    static func chargeRows(_ s: PowerMonitor.State, _ d: PowerMonitor.Details, unplugged: Date?, now: Date = Date()) -> [(String, String)] {
        var rows: [(String, String)] = []
        if s.charged {
            rows.append(("Status", "Fully Charged"))
        } else if let limit = d.chargeLimit, s.onAC, s.percent >= limit - 1 {
            rows.append(("Status", "Holding at \(limit)%"))
        } else if s.charging, let limit = d.chargeLimit {
            // To the limit, not to 100% (macOS's own estimate is to full).
            rows.append(("Time to \(limit)%", BatteryPage.minutesToFull(d, target: limit).map(duration) ?? "Calculating…"))
        } else if s.charging {
            rows.append(("Time to Full", (s.minutesToFull ?? BatteryPage.minutesToFull(d, target: 100)).map(duration) ?? "Calculating…"))
        } else if s.onAC {
            rows.append(("Status", "Not Charging"))
        } else {
            rows.append(("Time Left", s.minutesToEmpty.map(duration) ?? "Calculating…"))
        }
        if let limit = d.chargeLimit { rows.append(("Charge Limit", "\(limit)%")) }
        if !s.onAC, let unplugged {
            rows.append(("Since Unplugged", duration(max(0, Int(now.timeIntervalSince(unplugged) / 60)))))
        }
        return rows
    }

    /// "3 hr, 7 min", as macOS writes it.
    static func duration(_ minutes: Int) -> String {
        let f = minutes >= 60 ? durationHours : durationMinutes
        return f.string(from: TimeInterval(minutes * 60)) ?? "\(minutes) min"
    }

    private static let durationHours = durationFormatter([.hour, .minute])
    private static let durationMinutes = durationFormatter([.minute])
    private static func durationFormatter(_ units: NSCalendar.Unit) -> DateComponentsFormatter {
        let f = DateComponentsFormatter()
        f.allowedUnits = units
        f.unitsStyle = .short
        return f
    }

    /// In the units the Mac's region uses (°F in the US).
    static func temperature(_ celsius: Double) -> String {
        temperatureFormatter.string(from: Measurement(value: celsius, unit: UnitTemperature.celsius))
    }

    private static let temperatureFormatter: MeasurementFormatter = {
        let f = MeasurementFormatter()
        f.unitOptions = .naturalScale
        f.numberFormatter.maximumFractionDigits = 1
        f.numberFormatter.minimumFractionDigits = 1
        return f
    }()
}

/// "Apps Using Significant Energy", as macOS's battery menu lists them (2.0): each app's icon and name, or "No Apps
/// Using Significant Energy". A click opens Activity Monitor, as macOS's does.
private struct EnergyAppsSection: View {
    let apps: [EnergyApps.App]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(apps.isEmpty ? "No Apps Using Significant Energy" : "Apps Using Significant Energy")
                .font(.system(size: 13)).foregroundStyle(IsletInk.secondary)
            ForEach(apps) { app in
                Button {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
                } label: {
                    HStack(spacing: 8) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.id)).resizable().frame(width: 18, height: 18)
                        Text(app.name).font(.system(size: 13)).foregroundStyle(IsletInk.primary).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open Activity Monitor")
            }
        }
        .animation(.easeOut(duration: 0.25), value: apps.map(\.id))
    }
}

/// 2.0's usage, as System Settings > Battery shows it: Last 24 Hours (the charge as a line, then the screen's time on
/// each hour) or Last 10 Days (the charge used each day, then the screen's hours each day).
private struct UsageSection: View {
    let history: BatteryHistory
    let state: PowerMonitor.State
    @AppStorage("batteryUsageRange") private var days = false
    @Namespace private var knob

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The same capsule switch as Energy Mode and the fan profiles (2.0), not the system's segmented control.
            HStack(spacing: 2) {
                ForEach([false, true], id: \.self) { tenDays in
                    let selected = days == tenDays
                    Button { days = tenDays } label: {
                        Text(tenDays ? "Last 10 Days" : "Last 24 Hours").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(selected ? IsletInk.onKnob : IsletInk.secondary)
                            .lineLimit(1).fixedSize()
                            .frame(maxWidth: .infinity).frame(height: 24)
                            .background { if selected { IsletKnob(shape: Capsule()).matchedGeometryEffect(id: "range", in: knob) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.isletPress)
                }
            }
            .padding(3)
            .background(Capsule().fill(IsletInk.faint))
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: days)
            if days {
                let usage = history.dailyUsage()
                caption("Battery Usage")
                UsageBars(usage: usage, value: { Double($0.batteryUsed) }, unit: .percent, days: true, tint: .isletGreen)
                    .frame(height: 80)
                caption("Screen On Usage")
                UsageBars(usage: usage, value: { $0.screenMinutes / 60 }, unit: .hours, days: true, tint: .speedDownload)
                    .frame(height: 80)
            } else {
                caption("Battery Level")
                ChargeChart(samples: history.recent(hours: 24, current: state), hours: 24)
                    .frame(height: 90)
                caption("Screen On Usage")
                UsageBars(usage: history.hourlyUsage(), value: { $0.screenMinutes }, unit: .minutes, days: false, tint: .speedDownload)
                    .frame(height: 70)
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(IsletInk.secondary).padding(.top, 10).padding(.bottom, 4)
    }
}

/// A bar for each hour or day, with a scale on the right like System Settings' (60 min, 100%, or hours).
/// The Stats pages' hover (`HoverMark`) on a Swift Charts chart: the pointer's date goes to `nearest`, which gives the
/// date to put the line at (the nearest sample, or the middle of the nearest bar) and what to read out there.
private struct BatteryChartHover: ViewModifier {
    let nearest: (Date) -> (Date, String)?
    @State private var pointer: CGFloat?

    func body(content: Content) -> some View {
        content.chartOverlay { proxy in
            GeometryReader { g in
                if let anchor = proxy.plotFrame {
                    let plot = g[anchor]
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(Color.clear).contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case .active(let p) = phase { pointer = p.x - plot.minX } else { pointer = nil }
                            }
                        if let pointer, let date: Date = proxy.value(atX: pointer, as: Date.self),
                           let hit = nearest(date), let x = proxy.position(forX: hit.0) {
                            HoverMark(x: x, size: plot.size, text: hit.1).allowsHitTesting(false)
                        }
                    }
                    .frame(width: plot.width, height: plot.height)
                    .offset(x: plot.minX, y: plot.minY)
                }
            }
        }
    }
}

private struct UsageBars: View {
    enum Unit { case minutes, hours, percent }
    let usage: [BatteryHistory.Usage]
    let value: (BatteryHistory.Usage) -> Double
    let unit: Unit
    let days: Bool
    let tint: Color

    var body: some View {
        let top: Double = switch unit {
        case .minutes: 60
        case .percent: max(100, usage.map(value).max() ?? 0)
        case .hours: max(4, ((usage.map(value).max() ?? 0) / 4).rounded(.up) * 4)
        }
        Chart(usage) { u in
            BarMark(x: .value("Time", u.start, unit: days ? .day : .hour), y: .value("Amount", min(value(u), top)))
                .foregroundStyle(tint)
                .cornerRadius(2)
        }
        .chartYScale(domain: 0...top)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, top / 2, top]) { v in
                AxisGridLine().foregroundStyle(IsletInk.rule)
                AxisValueLabel { Text(label(v.as(Double.self) ?? 0)).font(.system(size: 10)).foregroundStyle(IsletInk.secondary) }
            }
        }
        .chartXAxis {
            if days {
                AxisMarks(values: .stride(by: .day, count: 1)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true).font(.system(size: 10)).foregroundStyle(IsletInk.secondary)
                }
            } else {
                AxisMarks(values: .stride(by: .hour, count: 6)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(IsletInk.rule)
                    AxisValueLabel(format: .dateTime.hour()).font(.system(size: 10)).foregroundStyle(IsletInk.secondary)
                }
            }
        }
        // Point at a bar to read it, as on the Stats pages (owner, 2026-12-02).
        .modifier(BatteryChartHover { date in
            guard let u = usage.min(by: { abs($0.start.addingTimeInterval($0.end.timeIntervalSince($0.start) / 2).timeIntervalSince(date))
                                         < abs($1.start.addingTimeInterval($1.end.timeIntervalSince($1.start) / 2).timeIntervalSince(date)) })
            else { return nil }
            let when = days ? u.start.formatted(.dateTime.weekday(.abbreviated).day())
                            : "\(u.start.formatted(date: .omitted, time: .shortened))–\(u.end.formatted(date: .omitted, time: .shortened))"
            return (u.start.addingTimeInterval(u.end.timeIntervalSince(u.start) / 2), "\(when) · \(reading(value(u)))")
        })
    }

    /// The hover's reading: "24 min", "2.5 hr", "34% used".
    private func reading(_ v: Double) -> String {
        switch unit {
        case .minutes: "\(Int(v.rounded())) min"
        case .hours: v < 1 ? "\(Int((v * 60).rounded())) min" : String(format: "%.1f hr", v)
        case .percent: "\(Int(v.rounded()))% used"
        }
    }

    private func label(_ v: Double) -> String {
        switch unit {
        case .minutes: "\(Int(v))m"
        case .hours: "\(Int(v))h"
        case .percent: "\(Int(v))%"
        }
    }
}

/// The charge over the last hours: a green line over a faint fill, with the hours along the bottom.
private struct ChargeChart: View {
    let samples: [BatteryHistory.Sample]
    var hours: Double = 12

    var body: some View {
        let end = Date(), start = end.addingTimeInterval(-hours * 3600)
        Chart {
            ForEach(Array(samples.enumerated()), id: \.offset) { _, s in marks(s) }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, 50, 100]) { v in
                AxisGridLine().foregroundStyle(IsletInk.rule)
                AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").font(.system(size: 10)).foregroundStyle(IsletInk.secondary) }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .hour, count: hours > 12 ? 6 : 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(IsletInk.rule)
                AxisValueLabel(format: .dateTime.hour()).font(.system(size: 10)).foregroundStyle(IsletInk.secondary)
            }
        }
        // Point at the line to read the charge then, as on the Stats pages (owner, 2026-12-02).
        .modifier(BatteryChartHover { date in
            guard let s = samples.min(by: { abs($0.time.timeIntervalSince(date)) < abs($1.time.timeIntervalSince(date)) }) else { return nil }
            return (s.time, "\(s.time.formatted(date: .omitted, time: .shortened)) · \(s.percent)%")
        })
        .overlay {
            if samples.count < 2 {
                Text("Dynamic Peninsula is still recording").font(.system(size: 11)).foregroundStyle(IsletInk.tertiary)
            }
        }
    }
}

extension ChargeChart {
    private static let fade = LinearGradient(colors: [Color.isletGreen.opacity(0.25), Color.isletGreen.opacity(0)],
                                             startPoint: .top, endPoint: .bottom)

    @ChartContentBuilder private func marks(_ s: BatteryHistory.Sample) -> some ChartContent {
        AreaMark(x: .value("Time", s.time), yStart: .value("Start", 0), yEnd: .value("Charge", s.percent))
            .foregroundStyle(Self.fade)
        LineMark(x: .value("Time", s.time), y: .value("Charge", s.percent))
            .foregroundStyle(Color.isletGreen)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}

/// Where the power is flowing right now, worked out from the charger's input, the battery's current and the Mac's
/// draw. Each flow is a line that runs only while power moves along it, as thick as its share, with dashes drifting
/// the way the power goes.
struct PowerFlows: Equatable {
    var chargerConnected: Bool
    var chargerToMac: Double = 0
    var chargerToBattery: Double = 0
    var batteryToMac: Double = 0
    var mac: Double?
    var charger: Double?

    /// Under this many watts a flow counts as stopped.
    static let still = 0.3

    /// The flows come from the Mac's draw and the charger's input (read together from the SMC); the battery's share
    /// is what's left over, so the three always add up. They're rounded alike before the totals are made from them, so
    /// the labels add up too.
    init(state: PowerMonitor.State, details d: PowerMonitor.Details) {
        chargerConnected = state.onAC
        let system = max(0, d.systemWatts ?? -(d.batteryWatts ?? 0))
        if state.onAC {
            let input = d.adapterInWatts ?? (system + max(0, d.batteryWatts ?? 0))
            if input >= system {
                chargerToMac = system
                chargerToBattery = input - system
            } else {
                // A charger too weak for the load: the battery makes up the rest.
                chargerToMac = input
                batteryToMac = system - input
            }
        } else {
            batteryToMac = system
        }
        let step = chargerToMac + chargerToBattery + batteryToMac >= 10 ? 1.0 : 0.1
        func round(_ w: Double) -> Double { w < Self.still ? 0 : (w / step).rounded() * step }
        chargerToMac = round(chargerToMac)
        chargerToBattery = round(chargerToBattery)
        batteryToMac = round(batteryToMac)
        mac = d.systemWatts == nil && d.batteryWatts == nil ? nil : chargerToMac + batteryToMac
        charger = state.onAC ? chargerToMac + chargerToBattery : nil
    }

    var total: Double { max(chargerToMac + chargerToBattery + batteryToMac, 1) }

    /// Some flow is running, so its dashes drift.
    var flowing: Bool { chargerToMac > Self.still || chargerToBattery > Self.still || batteryToMac > Self.still }
}

struct PowerFlow: View {
    let state: PowerMonitor.State
    let details: PowerMonitor.Details
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var clock = FlowClock()

    private static let chargerTint = Color.isletGreen
    private static let batteryTint = Color(hex: 0xFFD60A)
    private static let node: CGFloat = 38
    /// Space above the nodes for the charger-to-battery arc over the Mac.
    private static let arcRoom: CGFloat = 16

    private func batteryTint(_ f: PowerFlows) -> AnyShapeStyle {
        f.batteryToMac > PowerFlows.still ? AnyShapeStyle(Self.batteryTint)
            : f.chargerToBattery > PowerFlows.still ? AnyShapeStyle(Self.chargerTint) : AnyShapeStyle(IsletInk.secondary)
    }

    var body: some View {
        let f = PowerFlows(state: state, details: details)
        // The dashes drift at 30 frames a second (they move 8 to 30 points a second), and not at all while nothing flows.
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !f.flowing)) { time in
            let phases = reduceMotion ? [0, 0, 0] : clock.tick(time.date, watts: [f.chargerToMac, f.chargerToBattery, f.batteryToMac])
            GeometryReader { geo in
                let w = geo.size.width
                let r = Self.node / 2
                let y = Self.arcRoom + r
                let chargerAt = CGPoint(x: r + 14, y: y)
                let macAt = CGPoint(x: w / 2, y: y)
                let batteryAt = CGPoint(x: w - r - 14, y: y)
                let toMacFromCharger = Self.line(from: CGPoint(x: chargerAt.x + r + 3, y: y), to: CGPoint(x: macAt.x - r - 3, y: y))
                let toMacFromBattery = Self.line(from: CGPoint(x: batteryAt.x - r - 3, y: y), to: CGPoint(x: macAt.x + r + 3, y: y))
                let toBattery = Self.arc(from: chargerAt, to: batteryAt, r: r)
                ZStack {
                    // Faint rails for every route, so the diagram keeps its shape when a flow stops.
                    rail(toMacFromCharger)
                    rail(toMacFromBattery)
                    rail(toBattery)
                    flow(toMacFromCharger, f.chargerToMac, f.total, Self.chargerTint, phases[0])
                    flow(toBattery, f.chargerToBattery, f.total, Self.chargerTint, phases[1])
                    flow(toMacFromBattery, f.batteryToMac, f.total, Self.batteryTint, phases[2])

                    nodeView("powerplug.portrait.fill", tint: AnyShapeStyle(Self.chargerTint), active: f.chargerConnected)
                        .position(chargerAt)
                    nodeView("laptopcomputer", tint: AnyShapeStyle(IsletInk.primary), active: true)
                        .position(macAt)
                    nodeView(batterySymbol, tint: batteryTint(f), active: true)
                        .position(batteryAt)
                    label("Charger", f.chargerConnected ? BatteryPage.watts(f.charger) : "Unplugged", lit: f.chargerConnected)
                        .position(x: chargerAt.x, y: y + r + 18)
                    label("Mac", BatteryPage.watts(f.mac), lit: true)
                        .position(x: macAt.x, y: y + r + 18)
                    label("Battery", batteryText(f), lit: true)
                        .position(x: batteryAt.x, y: y + r + 18)
                }
            }
        }
        .frame(height: Self.arcRoom + Self.node + 36)
        // Every change of state glides: lines run out or draw back, thicknesses and colours ease.
        .animation(.spring(response: 0.7, dampingFraction: 0.9), value: f)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.summary(f))
    }

    private var batterySymbol: String {
        let p = state.percent
        return p >= 88 ? "battery.100percent" : p >= 63 ? "battery.75percent" : p >= 38 ? "battery.50percent" : p >= 13 ? "battery.25percent" : "battery.0percent"
    }

    private func batteryText(_ f: PowerFlows) -> String {
        if f.batteryToMac > PowerFlows.still { return "\(BatteryPage.watts(f.batteryToMac)) out" }
        if f.chargerToBattery > PowerFlows.still { return "\(BatteryPage.watts(f.chargerToBattery)) in" }
        return "Resting"
    }

    static func summary(_ f: PowerFlows) -> String {
        var parts: [String] = []
        if f.chargerToMac > PowerFlows.still { parts.append("charger to Mac \(BatteryPage.watts(f.chargerToMac))") }
        if f.chargerToBattery > PowerFlows.still { parts.append("charger to battery \(BatteryPage.watts(f.chargerToBattery))") }
        if f.batteryToMac > PowerFlows.still { parts.append("battery to Mac \(BatteryPage.watts(f.batteryToMac))") }
        return parts.isEmpty ? "No power flowing" : parts.joined(separator: ", ")
    }

    private func nodeView(_ symbol: String, tint: AnyShapeStyle, active: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(active ? tint : AnyShapeStyle(IsletInk.tertiary))
            .frame(width: Self.node, height: Self.node)
            .background(IsletCard(shape: Circle()))
            .overlay(Circle().stroke(active ? AnyShapeStyle(tint.opacity(0.35)) : AnyShapeStyle(IsletInk.faint), lineWidth: 1))
            .opacity(active ? 1 : 0.55)
    }

    private func label(_ title: String, _ value: String, lit: Bool) -> some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(IsletInk.tertiary)
            Text(value).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(lit ? IsletInk.primary : IsletInk.tertiary)
                .contentTransition(.identity)
        }
        .frame(width: 84)
        .animation(.easeOut(duration: 0.3), value: value)
    }

    private func rail(_ path: Path) -> some View {
        path.stroke(IsletInk.faint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }

    /// A glowing line with dashes drifting along it; thicker for a bigger share of the power. Lighting up, it runs out
    /// from where the power comes from; going dark, it draws back and fades. Its thickness glides as the share changes.
    private func flow(_ path: Path, _ watts: Double, _ total: Double, _ tint: Color, _ phase: CGFloat) -> some View {
        let on = watts > PowerFlows.still
        let width = 2 + 3 * CGFloat(min(1, watts / total))
        return ZStack {
            FlowStroke(path: path, width: width, reach: on ? 1 : 0, phase: 0, dashed: false)
                .fill(tint.opacity(0.28))
            FlowStroke(path: path, width: width, reach: on ? 1 : 0, phase: -phase, dashed: true)
                .fill(tint)
                .shadow(color: tint.opacity(0.6), radius: 3)
        }
        .opacity(on ? 1 : 0)
    }

    /// From the charger up over the Mac and down into the battery.
    private static func arc(from a: CGPoint, to b: CGPoint, r: CGFloat) -> Path {
        Path { p in
            let start = CGPoint(x: a.x + r * 0.55, y: a.y - r * 0.85), end = CGPoint(x: b.x - r * 0.55, y: b.y - r * 0.85)
            p.move(to: start)
            p.addCurve(to: end, control1: CGPoint(x: start.x + 30, y: 0), control2: CGPoint(x: end.x - 30, y: 0))
        }
    }

    private static func line(from a: CGPoint, to b: CGPoint) -> Path {
        Path { p in
            p.move(to: a)
            p.addLine(to: b)
        }
    }
}

/// How far each line's dashes have drifted. The speed follows the line's watts (faster for more power, on a square
/// root so it never races) and eases toward a new reading; each line keeps its own running distance so a change of
/// speed never makes its dashes jump.
@MainActor
final class FlowClock {
    private var last: Date?
    private var speeds: [Double] = []
    private var phases: [Double] = []

    /// Points per second: 8 when barely moving, 30 at 100 W.
    nonisolated static func speed(_ watts: Double) -> Double { 8 + 22 * min(1, (max(0, watts) / 100).squareRoot()) }

    func tick(_ now: Date, watts: [Double]) -> [CGFloat] {
        let targets = watts.map(Self.speed)
        if speeds.count != targets.count { speeds = targets; phases = Array(repeating: 0, count: targets.count) }
        let dt = min(0.1, max(0, last.map { now.timeIntervalSince($0) } ?? 0))
        last = now
        for i in targets.indices {
            speeds[i] += (targets[i] - speeds[i]) * min(1, dt * 2.5) // about a second to settle
            phases[i] = (phases[i] + speeds[i] * dt).truncatingRemainder(dividingBy: 13 * 1000) // 13 = one dash and gap
        }
        return phases.map { CGFloat($0) }
    }
}

/// A flow line as a filled outline, so its thickness and how far along the line it reaches animate (a stroke's width
/// doesn't). The dashes' drift (`phase`) comes from `FlowClock`, not the animation.
private struct FlowStroke: Shape {
    var path: Path
    var width: CGFloat
    var reach: CGFloat
    var phase: CGFloat
    var dashed: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(width, reach) }
        set { width = newValue.first; reach = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        guard reach > 0.001 else { return Path() }
        let style = StrokeStyle(lineWidth: width, lineCap: .round, dash: dashed ? [4, 9] : [], dashPhase: phase)
        return path.trimmedPath(from: 0, to: min(1, reach)).strokedPath(style)
    }
}

