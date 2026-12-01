import SwiftUI

// The 2.0 pages behind the Power and Network tiles and the Temperature card. CPU, GPU, Memory and Fans keep their
// 1.7 pages (MacStatsView.swift).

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

    var body: some View {
        let t = stats.snapshot.thermal
        let fans = stats.snapshot.fans
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Temperature", trailing: MacStatsFormat.temperature(t.cpuAverage), number: t.cpuAverage, back: back)
            VStack(spacing: 7) {
                StatRow("CPU", MacStatsFormat.temperatures(t.cpuAverage, hottest: t.cpuHottest),
                        colour: t.cpuAverage.flatMap { MacStatsColour.level(StatLevel(celsius: $0), for: .temperature) })
                StatRow("GPU", MacStatsFormat.temperatures(t.gpuAverage, hottest: t.gpuHottest),
                        colour: t.gpuAverage.flatMap { MacStatsColour.level(StatLevel(celsius: $0), for: .temperature) })
                if t.ssd != nil { StatRow("SSD", MacStatsFormat.temperature(t.ssd), number: t.ssd) }
            }
            Caption("Average, then the hottest sensor. Yellow from \(MacStatsFormat.temperature(80).replacingOccurrences(of: " ", with: "\u{00A0}")), red from \(MacStatsFormat.temperature(95).replacingOccurrences(of: " ", with: "\u{00A0}")) when warnings are on.").padding(.top, 8)
            if !fans.isEmpty {
                Rule()
                StatsSectionLabel("Fans")
                VStack(spacing: 7) {
                    ForEach(Array(fans.enumerated()), id: \.offset) { i, fan in
                        StatRow(MacStatsFormat.fanName(i, of: fans.count), MacStatsFormat.rpm(fan.rpm), number: fan.rpm)
                    }
                }
            }
            Rule()
            Footer()
        }
    }
}
