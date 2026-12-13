import IOKit
import SwiftUI

// The 2.0 pages behind the Power and Network tiles and the Temperature card (temperatures and fans on one page). CPU,
// GPU and Memory keep their 1.7 pages (MacStatsView.swift), where the fans' section lives too (`FansSection`).

struct StatsPowerPage: View {
    let stats: MacStats
    let back: () -> Void
    /// The reading the pointer is over: its row stays lit, the others and their share of the bar dim, and the line
    /// under the readings tells more about it.
    @State private var hovered: PowerPart?
    @State private var fullWh: Double?
    /// This session, Last 24 Hours or Last 10 Days.
    @AppStorage("powerEnergyRange") private var energyRange = 0
    /// The history bar under the pointer.
    @State private var energyBar: Int?

    var body: some View {
        let s = stats.snapshot
        let points = stats.buckets.filter { $0.watts != nil }
        let watts = points.compactMap(\.watts)
        let split = PowerSplit(s)
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Power", trailing: MacStatsFormat.watts(s.systemWatts), number: s.systemWatts, back: back)
            HStack {
                Text("Last 10 minutes")
                Spacer()
                if let peak = watts.max() { Text("Highest \(MacStatsFormat.watts(peak))").monospacedDigit() }
            }
            .font(.system(size: 13)).foregroundStyle(IsletInk.secondary)
            Sparkline(values: watts, newest: points.last?.date, top: max(watts.max() ?? 1, 1) * 1.15, colour: StatsInk.power,
                      height: 56, gap: 8)
                .chartHover(ChartReadout(dates: points.map(\.date)) { MacStatsFormat.watts(watts[$0]) })
            if s.systemWatts == nil {
                Caption("This Mac doesn't report its power draw.").padding(.top, 4)
            }
            Rule()
            // On Apple silicon the parts' figures come a second or two after the page opens (IOReport needs a window
            // of readings): until then the same layout shows, with a grey bar and "Loading…", so nothing jumps in.
            if split != nil || PowerPage.measuresParts {
                PowerShareBar(split: split, hovered: hovered)
                // No gaps between the rows, and the pointer counts as gone only once it leaves the whole list: moving
                // from row to row used to pass through "nothing hovered", and everything flashed back in between.
                VStack(spacing: 0) {
                    ForEach(PowerPage.rows(split)) { item in
                        PowerPartRow(part: item.part, watts: item.watts, hovered: $hovered)
                    }
                }
                .contentShape(Rectangle())
                .onHover { inside in if !inside { hovered = nil } }
                .padding(.top, 8)
                sourceLine(s, split: split).padding(.top, 6)
            } else {
                VStack(spacing: 7) {
                    StatRow("Whole Mac", MacStatsFormat.watts(s.systemWatts), number: s.systemWatts)
                }
                if s.chargerWatts != nil { sourceLine(s, split: nil).padding(.top, 6) }
            }
            Rule()
            sinceOpened(stats.energyUsed, now: s.date)
            Rule()
            Footer()
        }
        .animation(.easeOut(duration: 0.15), value: hovered)
        .onAppear { fullWh = PowerPage.fullChargeWh() }
    }

    /// Where the power is coming from, or more about the reading under the pointer.
    @ViewBuilder private func sourceLine(_ s: MacStatsSnapshot, split: PowerSplit?) -> some View {
        Group {
            if let hovered, let split {
                Text(PowerPage.detail(hovered, s, split))
            } else if fullWh != nil, let system = s.systemWatts, let charger = s.chargerWatts, charger >= 0.5 {
                HStack(spacing: 6) {
                    Circle().fill(IsletColor.green).frame(width: 7, height: 7)
                    let into = charger - system
                    if into >= 0.5 {
                        Text("Charger \(MacStatsFormat.watts(charger)) · \(MacStatsFormat.watts(into)) into the battery")
                    } else if into <= -0.5 {
                        Text("Charger \(MacStatsFormat.watts(charger)) · battery adding \(MacStatsFormat.watts(-into))")
                    } else {
                        Text("From the charger · \(MacStatsFormat.watts(charger))")
                    }
                }
            } else if fullWh != nil, s.chargerWatts != nil, let system = s.systemWatts {
                HStack(spacing: 6) {
                    Circle().fill(IsletInk.primary).frame(width: 7, height: 7)
                    Text("From the battery · \(MacStatsFormat.watts(system))")
                }
            }
        }
        .font(.system(size: 11.5)).monospacedDigit().foregroundStyle(IsletInk.secondary)
        .lineLimit(1).minimumScaleFactor(0.85)
        .frame(maxWidth: .infinity, minHeight: 16, maxHeight: 16, alignment: .leading)
        // The text changes as the pointer moves: no cross-fade or glide, which made it shimmer.
        .transaction { $0.animation = nil }
    }

    @ViewBuilder private func sinceOpened(_ tally: EnergyTally, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            EnergyRangeSwitch(range: $energyRange)
            switch energyRange {
            case 1, 2: savedEnergy(days: energyRange == 2, now: now)
            default: session(tally, now: now)
            }
            let asleep = energyRange == 0 ? tally.asleep
                : (energyRange == 2 ? stats.energyHistory.lastTenDays(now: now) : stats.energyHistory.lastDay(now: now))
                    .reduce(0) { $0 + $1.asleep }
            Caption((asleep >= 0.01 ? "Includes \(PowerPage.wattHours(asleep)) Wh while asleep. " : "")
                    + "Sleep is counted from the battery level, so not while on the charger.")
                .padding(.top, 6)
        }
        .onChange(of: energyRange) { energyBar = nil }
    }

    @ViewBuilder private func session(_ tally: EnergyTally, now: Date) -> some View {
        let start = tally.since ?? now
        // The app opened then (normal), or Mac Stats was turned on later: say which.
        let fromLaunch = EnergyTally.launched.map { start.timeIntervalSince($0) < 120 } ?? true
        Text(fromLaunch ? "Since Dynamic Peninsula opened" : "Since \(start.formatted(date: .omitted, time: .shortened))")
            .font(.system(size: 13)).foregroundStyle(IsletInk.secondary).lineLimit(1).padding(.top, 10)
        HStack(alignment: .firstTextBaseline) {
            total(tally.total)
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(PowerPage.duration(now.timeIntervalSince(start)))
                let hours = now.timeIntervalSince(start) / 3600
                if hours > 1 / 60 { Text("Average \(MacStatsFormat.watts(tally.total / hours))") }
            }
            .font(.system(size: 12)).monospacedDigit().foregroundStyle(IsletInk.secondary)
        }
        .padding(.top, 6)
        if tally.split, fullWh != nil, tally.total > 0 {
            splitBar(battery: tally.fromBattery, charger: tally.fromCharger)
        }
    }

    /// Last 24 Hours (a bar an hour) or Last 10 Days (a bar a day), from the saved history.
    @ViewBuilder private func savedEnergy(days: Bool, now: Date) -> some View {
        let bars = days ? stats.energyHistory.lastTenDays(now: now) : stats.energyHistory.lastDay(now: now)
        let battery = bars.reduce(0) { $0 + $1.battery }
        let charger = bars.reduce(0) { $0 + $1.charger }
        let counted = bars.reduce(0) { $0 + $1.seconds }
        let pointed = energyBar.flatMap { i in bars.indices.contains(i) ? bars[i] : nil }
        HStack {
            Text(days ? "Last 10 days" : "Last 24 hours")
            Spacer()
            if let pointed {
                Text("\(PowerPage.barLabel(pointed.start, days: days)) · \(PowerPage.wattHours(pointed.total)) Wh").monospacedDigit()
            }
        }
        .font(.system(size: 13)).foregroundStyle(IsletInk.secondary).lineLimit(1).padding(.top, 10)
        HStack(alignment: .firstTextBaseline) {
            total(battery + charger)
            Spacer()
            Group {
                if days {
                    let used = bars.filter { $0.seconds > 0 }.count
                    if used > 0 { Text("Average \(PowerPage.wattHours((battery + charger) / Double(used))) Wh a day") }
                } else if counted >= 60 {
                    Text("Counted over \(PowerPage.duration(counted).lowercased())")
                }
            }
            .font(.system(size: 12)).monospacedDigit().foregroundStyle(IsletInk.secondary)
        }
        .padding(.top, 6)
        EnergyBars(bars: bars, pointed: $energyBar).frame(height: 80).padding(.top, 8)
        HStack {
            Text(days ? (bars.first.map { $0.start.formatted(.dateTime.month(.abbreviated).day()) } ?? "") : "24 hr ago")
            Spacer()
            Text(days ? "Today" : "Now")
        }
        .font(.system(size: 10)).foregroundStyle(IsletInk.tertiary).padding(.top, 3)
        if fullWh != nil, battery + charger > 0 { splitBar(battery: battery, charger: charger) }
    }

    private func total(_ wh: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(PowerPage.wattHours(wh)).font(.system(size: 24, weight: .semibold)).monospacedDigit()
            Text("Wh").font(.system(size: 14, weight: .medium)).foregroundStyle(IsletInk.secondary)
        }
    }

    @ViewBuilder private func splitBar(battery: Double, charger: Double) -> some View {
        let all = max(battery + charger, 0.0001)
        GeometryReader { geo in
            let share = battery / all
            let gap: CGFloat = share > 0.005 && share < 0.995 ? 1.5 : 0
            HStack(spacing: gap) {
                // A share too small to see isn't drawn as a sliver.
                if share >= 0.005 {
                    Capsule().fill(IsletInk.primary).frame(width: (geo.size.width - gap) * min(share, 1))
                }
                if share <= 0.995 { Capsule().fill(IsletColor.green) }
            }
        }
        .frame(height: 4).padding(.top, 9)
        HStack {
            legend(IsletInk.primary, "From battery", battery)
            Spacer()
            legend(IsletColor.green, "Charger", charger)
        }
        .padding(.top, 7)
    }

    private func legend(_ colour: some ShapeStyle, _ label: String, _ wh: Double) -> some View {
        HStack(spacing: 5) {
            Circle().fill(colour).frame(width: 7, height: 7)
            Text(label).foregroundStyle(IsletInk.secondary)
            Text("\(PowerPage.wattHours(wh)) Wh").fontWeight(.semibold).monospacedDigit()
        }
        .font(.system(size: 11.5))
    }
}

/// The parts the Power page breaks the Mac's draw into: each one the Mac measures, and the rest of the Mac as what's
/// left over (RESEARCH.md "Power by part").
enum PowerPart: Hashable, CaseIterable {
    case cpu, gpu, memory, neuralEngine, rest

    var name: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .neuralEngine: "Neural Engine"
        case .rest: "Rest of Mac"
        }
    }

    var colour: Color {
        switch self {
        case .cpu: IsletColor.blue
        case .gpu: IsletColor.purple
        case .memory: IsletColor.cyan
        case .neuralEngine: IsletColor.orange
        case .rest: Color(hex: 0x98989D)
        }
    }
}

/// One reading split by part: only parts this Mac measures, and the rest of the Mac as the remainder.
struct PowerSplit {
    struct Share: Identifiable {
        let part: PowerPart
        let watts: Double
        var id: PowerPart { part }
    }

    let parts: [Share]
    let total: Double

    init?(_ s: MacStatsSnapshot) {
        guard let e = s.energy else { return nil }
        var parts = [Share(part: .cpu, watts: e.cpu), Share(part: .gpu, watts: e.gpu)]
        if let memory = e.memory { parts.append(Share(part: .memory, watts: memory)) }
        parts.append(Share(part: .neuralEngine, watts: e.neuralEngine))
        let measured = parts.reduce(0) { $0 + $1.watts }
        if let system = s.systemWatts { parts.append(Share(part: .rest, watts: max(0, system - measured))) }
        self.parts = parts
        total = max(s.systemWatts ?? measured, measured, 0.01)
    }
}

/// Each part's share of the whole Mac, side by side.
private struct PowerShareBar: View {
    let split: PowerSplit?
    let hovered: PowerPart?

    var body: some View {
        GeometryReader { geo in
            let shown = split.map { split in split.parts.filter { $0.watts / split.total >= 0.004 } } ?? []
            let gaps = CGFloat(max(shown.count - 1, 0)) * 1.5
            let sum = max(shown.reduce(0) { $0 + $1.watts }, 0.01)
            HStack(spacing: 1.5) {
                ForEach(shown) { item in
                    Rectangle().fill(item.part.colour)
                        .frame(width: max(1, (geo.size.width - gaps) * item.watts / sum))
                        .opacity(hovered == nil || hovered == item.part ? 1 : 0.3)
                }
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
        // Before the first figures: a plain grey bar where the shares will be.
        .background(Capsule().fill(Color.white.opacity(split == nil ? 0.14 : 0.06)))
    }
}

private struct PowerPartRow: View {
    let part: PowerPart
    /// nil until the first figures come in: "Loading…", and nothing to point at.
    let watts: Double?
    @Binding var hovered: PowerPart?

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(part.colour).frame(width: 8, height: 8)
            Text(part.name).foregroundStyle(IsletInk.secondary)
            Spacer(minLength: 12)
            if let watts {
                Text(part == .neuralEngine && watts < 0.05 ? "Idle" : MacStatsFormat.watts(watts))
                    .monospacedDigit().fontWeight(.semibold)
            } else {
                Text("Loading…").foregroundStyle(IsletInk.tertiary)
            }
        }
        .font(.system(size: 13))
        .frame(height: 25)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(hovered == part ? 0.10 : 0)))
        .opacity(hovered == nil || hovered == part ? 1 : 0.45)
        .padding(.horizontal, -6)
        .contentShape(Rectangle())
        .onHover { inside in if inside, watts != nil, hovered != part { hovered = part } }
    }
}

/// This session / Last 24 Hours / Last 10 Days: the capsule switch of the battery stats and fan profiles.
private struct EnergyRangeSwitch: View {
    @Binding var range: Int
    @Namespace private var knob

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                let selected = range == i
                Button { range = i } label: {
                    Text(["This Session", "Last 24 Hours", "Last 10 Days"][i]).font(.system(size: 11, weight: .semibold))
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
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: range)
    }
}

/// A bar an hour or a day, battery (white) under charger (green); the one under the pointer goes to `pointed`.
private struct EnergyBars: View {
    let bars: [EnergyHistory.Hour]
    @Binding var pointed: Int?

    var body: some View {
        GeometryReader { geo in
            let top = max(bars.map(\.total).max() ?? 0, 0.01) * 1.1
            let gap: CGFloat = 2
            let width = max(1, (geo.size.width - gap * CGFloat(max(bars.count - 1, 0))) / CGFloat(max(bars.count, 1)))
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(bars.enumerated()), id: \.offset) { i, bar in
                    let h = geo.size.height * bar.total / top
                    VStack(spacing: 0) {
                        Rectangle().fill(IsletColor.green).frame(height: h * bar.charger / max(bar.total, 0.0001))
                        Rectangle().fill(IsletInk.primary).frame(height: h * bar.battery / max(bar.total, 0.0001))
                    }
                    .frame(width: width, height: max(h, 0), alignment: .bottom)
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2))
                    .opacity(pointed == nil || pointed == i ? 1 : 0.5)
                    .frame(height: geo.size.height, alignment: .bottom)
                    .contentShape(Rectangle())
                    .onHover { inside in if inside { pointed = i } else if pointed == i { pointed = nil } }
                }
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(IsletInk.rule).frame(height: 1) }
    }
}

enum PowerPage {
    /// "3 PM" for an hour's bar, "Mon, Dec 8" for a day's.
    static func barLabel(_ start: Date, days: Bool) -> String {
        days ? start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
             : start.formatted(.dateTime.hour())
    }

    /// Apple silicon reports the chip's parts (IOReport "Energy Model"); an Intel Mac only the whole Mac.
    static var measuresParts: Bool {
        #if arch(arm64)
        true
        #else
        false
        #endif
    }

    /// The Mac has reported memory power: its row is kept while the next figures load. Assumed until seen otherwise.
    @MainActor static var reportsMemory = true

    struct Row: Identifiable {
        let part: PowerPart
        let watts: Double?
        var id: PowerPart { part }
    }

    /// The readings' rows: the figures once there are some, else the same rows, loading.
    @MainActor static func rows(_ split: PowerSplit?) -> [Row] {
        if let split {
            reportsMemory = split.parts.contains { $0.part == .memory }
            return split.parts.map { Row(part: $0.part, watts: $0.watts) }
        }
        return PowerPart.allCases.filter { $0 != .memory || reportsMemory }.map { Row(part: $0, watts: nil) }
    }

    /// What the line under the readings says about a part while the pointer is over it.
    static func detail(_ part: PowerPart, _ s: MacStatsSnapshot, _ split: PowerSplit) -> String {
        let w = split.parts.first { $0.part == part }?.watts ?? 0
        let share = " · \(Self.share(w / split.total))"
        switch part {
        case .cpu:
            if let p = s.energy?.performanceCores, let e = s.energy?.efficiencyCores {
                return "Performance cores \(MacStatsFormat.watts(p)) · efficiency \(MacStatsFormat.watts(e))"
            }
            return "CPU" + share
        case .gpu: return "Graphics" + share
        case .memory: return "Memory chips and controller" + share
        case .neuralEngine: return w < 0.05 ? "Neural Engine · idle" : "Neural Engine" + share
        case .rest: return "Screen, storage, Wi-Fi and more" + share
        }
    }

    static func share(_ f: Double) -> String {
        let pct = max(0, f) * 100
        return pct < 1 && pct > 0 ? "<1%" : "\(Int(pct.rounded()))%"
    }

    static func wattHours(_ wh: Double) -> String { wh < 10 ? String(format: "%.2f", wh) : String(format: "%.1f", wh) }

    /// "3 hr 12 min", "12 min", "under a minute".
    static func duration(_ t: TimeInterval) -> String {
        let minutes = Int(max(0, t) / 60)
        if minutes < 1 { return "Under a minute" }
        let days = minutes / 1440, hours = minutes / 60 % 24, mins = minutes % 60
        if days > 0 { return "\(days) d \(hours) hr" }
        return hours > 0 ? "\(hours) hr \(mins) min" : "\(mins) min"
    }

    /// The battery's energy when full (its full-charge capacity at its present voltage), or nil without a battery.
    static func fullChargeWh() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let p = props?.takeRetainedValue() as? [String: Any] else { return nil }
        // As the battery page reads them: some keys sit at the top, some only in BatteryData (macOS 27).
        let data = p["BatteryData"] as? [String: Any] ?? [:]
        func num(_ k: String) -> Double? { ((p[k] ?? data[k]) as? NSNumber).map { Double($0.int64Value) } }
        let mAh = [num("AppleRawMaxCapacity"), num("NominalChargeCapacity"), num("MaxCapacity")]
            .compactMap { $0 }.first { $0 > 100 }
        guard let mAh, let mV = num("Voltage") ?? num("AppleRawBatteryVoltage"), mV > 0 else { return nil }
        return mAh * mV / 1_000_000
    }
}

struct StatsNetworkPage: View {
    let stats: MacStats
    let back: () -> Void

    var body: some View {
        let s = stats.snapshot
        let points = stats.buckets
        let downs = points.map(\.down)
        let ups = points.map(\.up)
        let top = max(downs.max() ?? 0, ups.max() ?? 0, 64_000) * 1.15
        let online = s.network?.online ?? true
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Network", trailing: online ? s.network.map { "↓ " + StatsFormat.rate($0.down) } : "Offline", back: back)
            HStack {
                Text("Last 10 minutes").font(.system(size: 13)).foregroundStyle(IsletInk.secondary)
                Spacer()
                LegendDot(colour: StatsInk.network, text: "Download")
                LegendDot(colour: IsletColor.purple, text: "Upload")
            }
            ZStack {
                Sparkline(values: downs, newest: points.last?.date, top: top, colour: StatsInk.network, height: 64, gap: 8)
                Sparkline(values: ups, newest: points.last?.date, top: top, colour: IsletColor.purple, height: 64, gap: 8)
            }
            .chartHover(ChartReadout(dates: points.map(\.date)) { "↓ \(StatsFormat.rate(downs[$0]))  ↑ \(StatsFormat.rate(ups[$0]))" })
            Rule()
            VStack(spacing: 7) {
                StatRow("Download", s.network.map { StatsFormat.rate($0.down) } ?? "–", number: s.network?.down)
                StatRow("Upload", s.network.map { StatsFormat.rate($0.up) } ?? "–", number: s.network?.up)
                StatRow("Received since startup", s.network.map { StatsFormat.total($0.totalDown) } ?? "–")
                StatRow("Sent since startup", s.network.map { StatsFormat.total($0.totalUp) } ?? "–")
            }
            Caption("Wi-Fi, Ethernet and iPhone hotspots, measured on this Mac. Nothing is sent anywhere.").padding(.top, 8)
            Rule()
            Footer()
        }
    }
}

struct StatsTemperaturePage: View {
    let stats: MacStats
    let back: () -> Void
    @State private var tempInfo = false

    var body: some View {
        let t = stats.snapshot.thermal
        let fans = stats.snapshot.fans
        VStack(alignment: .leading, spacing: 0) {
            // With the board drawing, no reading beside the title: the card shows them all (owner, 2026-12-03).
            let board = BoardDetect.kind(chip: stats.specs?.chip, fanCount: fans.count)
            PageHeader(title: fans.isEmpty ? "Temperature" : (fans.count == 1 ? "Temperature & Fan" : "Temperature & Fans"),
                       trailing: board == nil ? MacStatsFormat.temperature(t.cpuAverage) : nil,
                       number: board == nil ? t.cpuAverage : nil, back: back)
            // On a MacBook with a drawing of its insides, the board card stands in for the tiles (owner, 2026-12-03:
            // board heat map, mock-up A): the CPU, GPU and SSD readings sit under it as its key.
            if let kind = BoardDetect.kind(chip: stats.specs?.chip, fanCount: fans.count) {
                BoardHeatCard(stats: stats, kind: kind, big: kind == .proOneFan ? false : BoardDetect.big) { withAnimation(.easeOut(duration: 0.2)) { tempInfo.toggle() } }
            } else {
                tiles(t)
            }
            if tempInfo {
                Caption(BoardDetect.kind(chip: stats.specs?.chip, fanCount: fans.count) != nil
                        ? "Each part with a sensor is coloured by its temperature: blue is cool, yellow warm, red hot. Grey parts have no sensor. Point at a part to see its reading, or at a reading to find its parts."
                        : "Average, then the hottest sensor. Yellow from \(MacStatsFormat.temperature(80)), red from \(MacStatsFormat.temperature(95)) when warnings are on.")
                    .padding(EdgeInsets(top: 6, leading: 4, bottom: 0, trailing: 4))
                    .transition(.opacity)
            }
            // The fans and their profile, here rather than on a page of their own (owner, 2026-12-02).
            if !fans.isEmpty {
                FansSection(stats: stats).padding(.top, 8)
            }
            Rule()
            Footer()
        }
    }

    // One tile per part: average, then the hottest sensor (owner, 2026-12-03: the compact page, mock-up A), on Macs
    // without a board drawing. A click on a tile explains them (tooltips don't show in the notch's panels).
    private func tiles(_ t: ThermalSample) -> some View {
        Button { tempInfo.toggle() } label: {
            HStack(spacing: 6) {
                tile("CPU", t.cpuAverage, hottest: t.cpuHottest)
                tile("GPU", t.gpuAverage, hottest: t.gpuHottest)
                if t.ssd != nil { tile("SSD", t.ssd, hottest: nil) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Explains the readings")
    }

    private func tile(_ name: String, _ celsius: Double?, hottest: Double?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.system(size: 11)).foregroundStyle(IsletInk.secondary)
            Text(MacStatsFormat.temperature(celsius)).font(.system(size: 17, weight: .semibold)).monospacedDigit()
                .foregroundStyle(celsius.flatMap { MacStatsColour.level(StatLevel(celsius: $0), for: .temperature) }
                    .map { AnyShapeStyle($0) } ?? AnyShapeStyle(IsletInk.primary))
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(hottest.map { "hottest \(MacStatsFormat.temperature($0))" } ?? " ").font(.system(size: 10.5))
                .foregroundStyle(IsletInk.tertiary).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(FanPlatter())
    }
}
