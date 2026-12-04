import SwiftUI

// The 2.0 pages behind the Power and Network tiles and the Temperature card (temperatures and fans on one page). CPU,
// GPU and Memory keep their 1.7 pages (MacStatsView.swift), where the fans' section lives too (`FansSection`).

struct StatsPowerPage: View {
    let stats: MacStats
    let back: () -> Void

    var body: some View {
        let s = stats.snapshot
        let points = stats.buckets.filter { $0.watts != nil }
        let watts = points.compactMap(\.watts)
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Power", trailing: MacStatsFormat.watts(s.systemWatts), number: s.systemWatts, back: back)
            Text("Last 10 minutes").font(.system(size: 13)).foregroundStyle(IsletInk.secondary)
            Sparkline(values: watts, newest: points.last?.date, top: max(watts.max() ?? 1, 1) * 1.15, colour: StatsInk.power,
                      height: 64, gap: 8)
                .chartHover(ChartReadout(dates: points.map(\.date)) { MacStatsFormat.watts(watts[$0]) })
            if s.systemWatts == nil {
                Caption("This Mac doesn't report its power draw.").padding(.top, 4)
            }
            Rule()
            VStack(spacing: 7) {
                StatRow("Whole Mac", MacStatsFormat.watts(s.systemWatts), number: s.systemWatts)
                StatRow("CPU", MacStatsFormat.watts(s.energy?.cpu), number: s.energy?.cpu)
                StatRow("GPU", MacStatsFormat.watts(s.energy?.gpu), number: s.energy?.gpu)
                StatRow("Neural Engine", s.energy.map { $0.neuralEngine < 0.05 ? "Idle" : MacStatsFormat.watts($0.neuralEngine) } ?? "–")
                if let peak = watts.max() { StatRow("Highest, 10 min", MacStatsFormat.watts(peak)) }
            }
            Rule()
            Footer()
        }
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
