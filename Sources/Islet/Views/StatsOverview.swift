import AppKit
import SwiftUI

// The 2.0 Stats panel (prototype https://claude.ai/artifact/F8a75bALs1y5mZNpFuJSy1, "Stats" in the menu bar): CPU,
// GPU and Memory rings; Power and Network live tiles; the Storage card; Temperature and Fans. Every ring, tile and
// card opens its own page. Readings ease every 2 s and simply step once the pointer has been still for 3 s
// (`MacStatsMotion.calm`). Numbers count through their values as plain text, never rolling digits.

enum StatsInk {
    static var network: Color { Color(hex: 0x66D4CF) }
    static var power: Color { IsletColor.label }
    /// The Storage split, in macOS's Storage settings colours.
    static let apps = Color(hex: 0x5E5CE6)
    static let macOS = Color(hex: 0x8E8CF0)
    static let purgeable = Color.white.opacity(0.35)
    static let track = Color.white.opacity(0.10)
}

struct StatsOverview: View {
    let stats: MacStats
    let open: (MacStatsPage) -> Void
    @State private var storage = StorageCenter.shared
    /// 0 as the panel appears, then 1: rings sweep round, bars grow, sparklines rise. Not with Reduce Motion.
    @State private var intro = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let s = stats.snapshot
        VStack(alignment: .leading, spacing: IsletSpace.tileGap + 2) {
            HStack(alignment: .firstTextBaseline) {
                Text("Stats").font(IsletFont.title).foregroundStyle(IsletColor.label)
                Spacer()
                if let up = MacStatsFormat.uptime() { Text(up).font(IsletFont.caption).foregroundStyle(IsletColor.secondary) }
            }
            .padding(.horizontal, 2)

            HStack(spacing: IsletSpace.tileGap) {
                RingTile(label: "CPU", value: s.cpu?.total,
                         segments: [(s.cpu?.efficiencyShare ?? 0, MacStatsColour.efficiency), (s.cpu?.performanceShare ?? 0, MacStatsColour.performance)],
                         reveal: intro) { open(.cpu) }
                RingTile(label: "GPU", value: s.gpu?.utilization, segments: [(s.gpu?.utilization ?? 0, MacStatsColour.gpu)], reveal: intro) { open(.gpu) }
                RingTile(label: "Memory", value: s.memory?.fraction,
                         segments: [(s.memory?.fraction ?? 0, MacStatsColour.memory)], reveal: intro) { open(.memory) }
            }

            HStack(spacing: IsletSpace.tileGap) {
                let power = stats.buckets.filter { $0.watts != nil }
                let watts = power.compactMap(\.watts)
                LiveTile(title: "Power", dot: StatsInk.power,
                         value: s.systemWatts, format: { String(format: "%.1f W", $0) },
                         sub: s.energy.map { "CPU \(MacStatsFormat.number($0.cpu)) W" } ?? (s.systemWatts == nil ? "Not available" : " "),
                         values: watts, newest: power.last?.date, top: max(watts.max() ?? 1, 1) * 1.15, colour: StatsInk.power,
                         reveal: intro) { open(.power) }
                let net = stats.buckets
                let downs = net.map(\.down)
                let online = s.network?.online ?? true
                LiveTile(title: "Network", dot: StatsInk.network,
                         value: online ? s.network?.down : nil, format: { "↓ " + StatsFormat.rate($0) },
                         placeholder: online ? "–" : "Offline",
                         sub: online ? (s.network.map { "↑ " + StatsFormat.rate($0.up) } ?? " ") : "Not connected",
                         values: downs, newest: net.last?.date, top: max(downs.max() ?? 1, 64_000) * 1.15, colour: StatsInk.network,
                         reveal: intro) { open(.network) }
            }

            StorageCard(disk: storage.disk, reveal: intro) { open(.storage) }

            TemperatureCard(snapshot: s, openTemperature: { open(.temperature) }, openFans: { open(.fans) })

            HStack {
                ControlsChip()
                Spacer()
                LinkButton(title: "Activity Monitor…") {
                    NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
                                                       configuration: NSWorkspace.OpenConfiguration())
                }
            }
            .padding(.horizontal, 2)
        }
        .onAppear {
            storage.readDisk()
            if reduceMotion { intro = 1 } else { withAnimation(.spring(response: 0.7, dampingFraction: 0.86).delay(0.16)) { intro = 1 } }
        }
    }
}

// MARK: - Rings

/// One ring: a card with the ring (52 pt, a 6 pt stroke on a faint track), its percent counting in the middle, and its
/// name underneath. Segments stack round the ring (CPU: efficiency then performance cores).
struct RingTile: View {
    let label: String
    let value: Double?
    let segments: [(Double, Color)]
    var reveal: Double = 1
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IsletRadius.platter, style: .continuous)
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    StatRing(segments: segments.map { ($0.0 * reveal, $0.1) })
                    StatsNumber(value: (value ?? 0) * 100, format: { "\(Int($0.rounded()))%" })
                        .font(IsletFont.numbers(IsletFont.headline))
                        .foregroundStyle(IsletColor.label)
                        .opacity(value == nil ? 0 : 1)
                        .readingMotion(value)
                }
                .frame(width: 52, height: 52)
                Text(label).font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
            }
            .padding(EdgeInsets(top: 10, leading: 4, bottom: 8, trailing: 4))
            .frame(maxWidth: .infinity)
            .background(IsletCard(shape: shape))
            .contentShape(shape)
        }
        .buttonStyle(StatsPressStyle(shape: shape))
        .accessibilityLabel(label)
        .accessibilityValue(MacStatsFormat.percent(value))
    }
}

/// A ring of stacked arcs with round ends. Each arc eases to its reading on the panel's spring.
struct StatRing: View {
    let segments: [(Double, Color)]
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            Circle().stroke(StatsInk.track, lineWidth: lineWidth)
            ForEach(Array(arcs.enumerated()), id: \.offset) { _, arc in
                Circle()
                    .trim(from: arc.from, to: arc.to)
                    .stroke(arc.colour, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .opacity(arc.to - arc.from < 0.002 ? 0 : 1)
            }
        }
        .padding(lineWidth / 2)
        .readingMotion(segments.map { $0.0 })
    }

    private var arcs: [(from: Double, to: Double, colour: Color)] {
        var at = 0.0
        return segments.map { value, colour in
            let from = at
            at = min(1, at + max(0, value))
            return (from, at, colour)
        }
    }
}

// MARK: - Live tiles

/// Power and Network: a title with its colour dot and a chevron, the reading (15 semibold), a caption, and a
/// sparkline of the last 10 minutes.
struct LiveTile: View {
    let title: String
    let dot: Color
    let value: Double?
    let format: (Double) -> String
    var placeholder = "–"
    let sub: String
    let values: [Double]
    let newest: Date?
    let top: Double
    let colour: Color
    var reveal: Double = 1
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IsletRadius.platter, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(dot).frame(width: 7, height: 7)
                    Text(title).font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(IsletColor.tertiary)
                }
                Group {
                    if let value {
                        StatsNumber(value: value, format: format).readingMotion(value)
                    } else {
                        Text(placeholder)
                    }
                }
                .font(IsletFont.numbers(.system(size: 15, weight: .semibold)))
                .foregroundStyle(IsletColor.label)
                .lineLimit(1)
                .padding(.top, 3)
                Text(sub).font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.secondary).lineLimit(1)
                Sparkline(values: values, newest: newest, top: top, colour: colour)
                    .frame(height: 22)
                    .scaleEffect(y: reveal, anchor: .bottom)
            }
            .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(IsletCard(shape: shape))
            .contentShape(shape)
        }
        .buttonStyle(StatsPressStyle(shape: shape))
    }
}

// MARK: - Storage card

/// "Storage · 212 GB free of 494 GB ›", the split bar and its legend. Opens the Storage page.
struct StorageCard: View {
    let disk: StartupDisk
    var reveal: Double = 1
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IsletRadius.platter, style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Storage").font(IsletFont.headline).foregroundStyle(IsletColor.label)
                    Spacer()
                    Text("\(StorageFormat.bytes(disk.available)) available of \(StorageFormat.bytes(disk.total))")
                        .font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(IsletColor.tertiary)
                }
                StorageBar(disk: disk, height: 8, reveal: reveal).padding(.top, 8)
                HStack(spacing: 12) {
                    LegendDot(colour: StatsInk.apps, text: "Apps & files")
                    LegendDot(colour: StatsInk.macOS, text: "macOS")
                    LegendDot(colour: StatsInk.purgeable, text: "Purgeable")
                }
                .padding(.top, 7)
            }
            .padding(IsletSpace.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(IsletCard(shape: shape))
            .contentShape(shape)
        }
        .buttonStyle(StatsPressStyle(shape: shape))
    }
}

/// The startup disk's split: apps and files, macOS, purgeable, then the free part as the track.
struct StorageBar: View {
    let disk: StartupDisk
    var height: CGFloat = 8
    var reveal: Double = 1

    var body: some View {
        let f = disk.fractions
        GeometryReader { geo in
            let w = geo.size.width
            HStack(spacing: 1.5) {
                Rectangle().fill(StatsInk.apps).frame(width: max(0, w * f.apps * reveal))
                Rectangle().fill(StatsInk.macOS).frame(width: max(0, w * f.macOS * reveal))
                Rectangle().fill(StatsInk.purgeable).frame(width: max(0, w * f.purgeable * reveal))
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(StatsInk.track)
        .clipShape(Capsule())
        .animation(.spring(response: 0.6, dampingFraction: 0.9), value: disk)
    }
}

struct LegendDot: View {
    let colour: Color
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(colour).frame(width: 7, height: 7)
            Text(text).font(.system(size: 10.5, weight: .medium)).foregroundStyle(IsletColor.secondary).fixedSize()
        }
    }
}

// MARK: - Temperature and fans

/// CPU, GPU and SSD in three chips, then the fans' speeds with their profile chip. Both open the Temperature & Fans page.
struct TemperatureCard: View {
    let snapshot: MacStatsSnapshot
    let openTemperature: () -> Void
    let openFans: () -> Void

    var body: some View {
        let s = snapshot
        let shape = RoundedRectangle(cornerRadius: IsletRadius.platter, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Button(action: openTemperature) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Temperature").font(IsletFont.headline).foregroundStyle(IsletColor.label)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(IsletColor.tertiary)
                    }
                    HStack(spacing: 6) {
                        TempChip(name: "CPU", celsius: s.thermal.cpuAverage)
                        TempChip(name: "GPU", celsius: s.thermal.gpuAverage)
                        if s.thermal.ssd != nil { TempChip(name: "SSD", celsius: s.thermal.ssd) }
                    }
                }
                // The hover reaches the card's edges (2.0, owner 2026-12-02): the whole top of the card lights up, its
                // top corners the card's own and square where the Fans row starts, not a smaller box round the text.
                .padding(EdgeInsets(top: IsletSpace.m, leading: IsletSpace.m, bottom: s.fans.isEmpty ? IsletSpace.m : 10, trailing: IsletSpace.m))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(StatsPressStyle(shape: s.fans.isEmpty ? AnyShape(shape) : AnyShape(UnevenRoundedRectangle(
                topLeadingRadius: IsletRadius.platter, topTrailingRadius: IsletRadius.platter, style: .continuous)), scales: false))

            if !s.fans.isEmpty {
                Rectangle().fill(IsletColor.separator).frame(height: 1).padding(.horizontal, IsletSpace.m)
                HStack(spacing: 6) {
                    Text(s.fans.count == 1 ? "Fan" : "Fans").font(IsletFont.headline).foregroundStyle(IsletColor.label)
                    Spacer()
                    // "Off" once when they're all stopped, not "Off · Off rpm".
                    Text(s.fans.allSatisfy { $0.rpm < 1 } ? "Off"
                         : s.fans.map { MacStatsFormat.rpm($0.rpm).replacingOccurrences(of: " rpm", with: "") }.joined(separator: " · ") + " rpm")
                        .font(IsletFont.numbers(IsletFont.body)).foregroundStyle(IsletColor.label)
                    Chip(title: FanProfiles.shared.chipTitle,
                         chevron: true, action: openFans)
                }
                .padding(EdgeInsets(top: 10, leading: IsletSpace.m, bottom: IsletSpace.m, trailing: IsletSpace.m))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(IsletCard(shape: shape))
        .clipShape(shape)
    }
}

struct TempChip: View {
    let name: String
    let celsius: Double?
    var body: some View {
        HStack(spacing: 0) {
            Text(name).foregroundStyle(IsletColor.secondary)
            Text("\u{00A0}")
            if let celsius {
                StatsNumber(value: celsius, format: { MacStatsFormat.temperature($0) })
                    .foregroundStyle(celsius.isNaN ? IsletColor.label : (MacStatsColour.level(StatLevel(celsius: celsius), for: .temperature) ?? IsletColor.label))
                    .readingMotion(celsius)
            } else {
                Text("–").foregroundStyle(IsletColor.label)
            }
        }
        .font(IsletFont.numbers(.system(size: 11, weight: .medium)))
        .frame(maxWidth: .infinity)
        .frame(height: 22)
        .background(Capsule().fill(IsletColor.fill))
    }
}

// MARK: - Small parts

/// A chip button (22 pt capsule, 11 semibold), optionally with a chevron.
struct Chip: View {
    let title: String
    var chevron = false
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 11, weight: .semibold))
                if chevron { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)) }
            }
            .foregroundStyle(tint == nil ? IsletColor.label : tint == IsletColor.red ? IsletColor.redText : Color(hex: 0x9ECBFF))
            .padding(.horizontal, 9).frame(height: 22)
            .background(Capsule().fill(tint?.opacity(0.22) ?? IsletColor.fill))
            .contentShape(Capsule())
        }
        .buttonStyle(StatsPressStyle(shape: Capsule()))
    }
}

/// The panel's footer chip into the island's Controls.
struct ControlsChip: View {
    var body: some View {
        Chip(title: "Controls") { NotificationCenter.default.post(name: StatsPanelActions.openControls, object: nil) }
    }
}

/// Blue text that acts like a link ("Activity Monitor…").
struct LinkButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(IsletFont.caption).foregroundStyle(IsletColor.blue)
        }
        .buttonStyle(.plain)
        .onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
    }
}

enum StatsPanelActions {
    /// The Controls chip: the app delegate closes the panel and opens the island's Controls.
    static let openControls = Notification.Name("IsletStatsOpenControls")
}

/// A number that counts through its values as plain text when it changes (no rolling digits).
struct StatsNumber: View, Animatable {
    var value: Double
    let format: (Double) -> String

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View { Text(format(value)) }
}

enum StatsFormat {
    /// "2.4 MB/s", "120 KB/s", "0 KB/s": bytes per second, decimal like Activity Monitor.
    static func rate(_ bytesPerSecond: Double) -> String {
        let b = max(0, bytesPerSecond)
        if b >= 1e9 { return String(format: "%.1f GB/s", b / 1e9) }
        if b >= 1e6 { return String(format: b >= 1e8 ? "%.0f MB/s" : "%.1f MB/s", b / 1e6) }
        return "\(Int((b / 1e3).rounded())) KB/s"
    }

    /// "1.2 GB", "340 MB": a total.
    static func total(_ bytes: UInt64) -> String { StorageFormat.bytes(Int64(clamping: bytes)) }
}
