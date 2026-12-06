import AppKit
import SwiftUI

/// Which page the Mac Stats panel shows. Kept outside the view so each opening starts on the overview.
enum MacStatsPage: Hashable {
    case overview, cpu, memory, gpu, fans
    // 2.0
    case power, network, temperature, storage, review(CleanupKind), cleanupLog, appData

    /// How far in: the overview, a page, a page within a page (Review, the cleanup log). Going up drifts the other way.
    var depth: Int {
        switch self {
        case .overview: 0
        case .review, .cleanupLog, .appData: 2
        default: 1
        }
    }
}

@MainActor @Observable
final class MacStatsPanelState {
    var page: MacStatsPage = .overview
}

/// Mac Stats' panel (DESIGN.md "Mac Stats (1.7)", Panel): the overview, and a page for the CPU, memory, the GPU and the
/// fans that glides in over it.
struct MacStatsView: View {
    let stats: MacStats
    let state: MacStatsPanelState
    /// The page on screen. A new one waits until the old has faded out, so only one is ever laid out and the panel
    /// changes size once, while nothing shows.
    @State private var shown: MacStatsPage?
    @State private var opacity = 1.0
    /// The sideways drift of a page changing (`Self.drift` at most).
    @State private var offset: CGFloat = 0
    private static let drift: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch shown ?? state.page {
            case .overview: StatsOverview(stats: stats, open: { state.page = $0 })
            case .power: StatsPowerPage(stats: stats, back: back)
            case .network: StatsNetworkPage(stats: stats, back: back)
            case .temperature: StatsTemperaturePage(stats: stats, back: back)
            case .storage: StoragePage(open: { state.page = $0 }, back: back)
            // A Review opened from App data goes back there.
            case .review(let kind): StorageReviewPage(kind: kind, back: { state.page = StorageKind.appData.contains(kind) ? .appData : .storage })
            case .appData: AppDataPage(open: { state.page = $0 }, back: { state.page = .storage })
            case .cleanupLog: CleanupLogPage(back: { state.page = .storage })
            case .cpu: MacStatsCPUPage(stats: stats, back: back)
            case .memory: MacStatsMemoryPage(stats: stats, back: back)
            case .gpu: MacStatsGPUPage(stats: stats, back: back)
            // Temperature and fans are one page (owner, 2026-12-02): both rows of the overview open it.
            case .fans: StatsTemperaturePage(stats: stats, back: back)
            }
        }
        .opacity(opacity)
        .offset(x: offset)
        // 12 pt inside the 24 pt panel, so the platters' 12 pt corners nest (2.0).
        .padding(12)
        .frame(width: 300, alignment: .topLeading)
        // A page taller than the screen (Storage with every row, on a small display) scrolls instead of running off
        // the bottom. Shorter pages are exactly as tall as before, and nothing scrolls.
        .scrollable(PanelHeight.scrolls, upTo: PanelHeight.limit, page: shown ?? state.page)
        // Each reading glides in: bars and charts ease to it (the numbers just change: rolling digits cost too much CPU,
        // see `MacStatsMotion.reading`). Nothing glides with Reduce Motion: the new readings just show.
        .animation(reduceMotion ? nil : MacStatsMotion.reading, value: stats.snapshot.date)
        // Pointer moving over the panel: lively again. Still for `calmAfter`: calm (checked at each reading).
        .onContinuousHover { phase in
            if case .active = phase { MacStatsMotion.lastActive = Date(); MacStatsMotion.calm = false }
        }
        .onChange(of: stats.snapshot.date) { _, now in
            if now.timeIntervalSince(MacStatsMotion.lastActive) > MacStatsMotion.calmAfter { MacStatsMotion.calm = true }
        }
        .onAppear { MacStatsMotion.lastActive = Date(); MacStatsMotion.calm = false }
        .onChange(of: state.page, initial: true) { _, page in
            stats.wantsProcesses = [.cpu, .memory, .gpu].contains(page)
        }
        .onChange(of: state.page) { old, _ in
            // A fade (DESIGN.md "Mac Stats (1.7)", Motion): out, swap, in. The new page fades in on the same
            // curve and at the same time as the panel eases to its size, so the two read as one movement. It drifts
            // a few points as it goes: a page opened leaves to the left and the next comes in from the right, and
            // Back the other way. Not with Reduce Motion.
            let drift: CGFloat = reduceMotion ? 0 : (state.page.depth < old.depth ? 1 : -1) * Self.drift
            withAnimation(.easeIn(duration: 0.1)) { opacity = 0; offset = drift } completion: {
                shown = state.page
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { offset = -drift }
                withAnimation(MacStatsMotion.settle) { opacity = 1; offset = 0 }
            }
        }
    }

    private func back() { state.page = .overview }
}

/// The most a menu bar panel can be tall: from just under the menu bar to a little above the bottom of the screen the
/// pointer is on (the one whose menu bar was just clicked).
@MainActor enum PanelHeight {
    /// Off for the render test: an image renderer doesn't draw what's inside a scroll view.
    static var scrolls = true

    static var limit: CGFloat {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return 2000 }
        return max(visible.height - 5 - 12, 240)
    }
}

extension View {
    /// Scrolls when taller than `limit`; otherwise exactly its own height. `page`: a new one starts at the top.
    @ViewBuilder
    func scrollable(_ on: Bool, upTo limit: CGFloat, page: some Hashable) -> some View {
        if on {
            UpToHeight(limit: limit) {
                ScrollView(.vertical) { self }
                    .scrollIndicators(.automatic)
                    .scrollBounceBehavior(.basedOnSize)
                    .id(page)
            }
        } else {
            self
        }
    }
}

/// Its content's own height, but no more than `limit` (the content then gets `limit` and scrolls).
struct UpToHeight: Layout {
    let limit: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let own = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: own.width, height: min(own.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

extension MacStatsView {
    @MainActor private static var warmed = false

    /// Renders each page once off screen: the first showing of a page otherwise stalls a moment loading its fonts and
    /// symbols, which showed as a flicker on the first page opened.
    @MainActor static func warmUp() {
        guard !warmed else { return }
        warmed = true
        let stats = MacStats.shared
        let pages: [AnyView] = [
            AnyView(StatsOverview(stats: stats, open: { _ in })),
            AnyView(MacStatsCPUPage(stats: stats, back: {})),
            AnyView(MacStatsMemoryPage(stats: stats, back: {})),
            AnyView(MacStatsGPUPage(stats: stats, back: {})),
            AnyView(StatsTemperaturePage(stats: stats, back: {})),
        ]
        for page in pages {
            _ = ImageRenderer(content: page.padding(16).frame(width: 300)).nsImage
        }
    }
}

// MARK: - Overview

private struct MacStatsOverview: View {
    let stats: MacStats
    let open: (MacStatsPage) -> Void
    /// 0 as the page appears, then 1: the bars grow to their readings and the sparklines rise from their baselines,
    /// each time the overview is shown (1.7.1). Not with Reduce Motion.
    @State private var intro = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let s = stats.snapshot
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Stats").font(.system(size: 15, weight: .bold)).foregroundStyle(IsletInk.primary)
                Spacer()
                if let up = MacStatsFormat.uptime() {
                    Text(up).font(.system(size: 13)).foregroundStyle(IsletInk.secondary)
                }
            }
            .padding(.bottom, 12)

            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    Tile(title: "CPU", value: MacStatsFormat.percent(s.cpu?.total), number: s.cpu?.total,
                         level: StatLevel(load: max(MacStatsSettings.warns(.efficiency) ? s.cpu?.efficiency ?? 0 : 0,
                                                    MacStatsSettings.warns(.performance) ? s.cpu?.performance ?? 0 : 0)), action: { open(.cpu) }) {
                        VStack(spacing: 6) {
                            CoreTypeRow(letter: "E", value: s.cpu?.efficiency, colour: MacStatsColour.efficiency, reveal: intro)
                            CoreTypeRow(letter: "P", value: s.cpu?.performance, colour: MacStatsColour.performance, reveal: intro)
                        }
                        .padding(.top, 6)
                    }
                    Tile(title: "GPU", value: MacStatsFormat.percent(s.gpu?.utilization), number: s.gpu?.utilization,
                         level: MacStatsSettings.gated(StatLevel(load: s.gpu?.utilization ?? 0), .gpu), action: { open(.gpu) }) {
                        Caption(s.gpu.map { "\(MacStatsFormat.megabytes($0.memoryInUse)) in use" } ?? " ")
                        let gpu = stats.buckets
                        Sparkline(values: gpu.map(\.gpu), newest: gpu.last?.date, top: 1, colour: MacStatsColour.gpu)
                            .scaleEffect(y: intro, anchor: .bottom)
                    }
                }
                GridRow {
                    Tile(title: "Memory", value: MacStatsFormat.percent(s.memory?.fraction), number: s.memory?.fraction,
                         level: MacStatsSettings.gated(StatLevel(s.memory?.pressure ?? .normal), .memory), action: { open(.memory) }) {
                        Caption(s.memory.map { "\(MacStatsFormat.gigabytes($0.used)) of \(MacStatsFormat.gigabytes($0.total, decimals: 0))" } ?? " ")
                        if let m = s.memory { MemoryBar(memory: m, height: 6, reveal: intro).padding(.top, 8) }
                        Text("Pressure \(MacStatsFormat.pressure(s.memory?.pressure ?? .normal))")
                            .font(.system(size: 11))
                            .foregroundStyle(MacStatsColour.level(StatLevel(s.memory?.pressure ?? .normal), for: .memory) ?? Color(nsColor: .tertiaryLabelColor))
                            .padding(.top, 6)
                    }
                    Tile(title: "Power", value: MacStatsFormat.watts(s.systemWatts), number: s.systemWatts, level: .normal, action: nil) {
                        // Two lines always: on one, "CPU 26.3 · GPU 0.7 W" wrapped to a second line whenever the numbers were
                        // wide enough, and the tile (and the panel) bounced between two heights.
                        Caption(s.energy.map { "CPU \(MacStatsFormat.number($0.cpu)) W" } ?? " ")
                        Caption(s.energy.map { "GPU \(MacStatsFormat.number($0.gpu)) W" } ?? " ")
                        let power = stats.buckets.filter { $0.watts != nil }
                        let watts = power.compactMap(\.watts)
                        Sparkline(values: watts, newest: power.last?.date, top: max(watts.max() ?? 1, 1) * 1.15, colour: nil)
                            .scaleEffect(y: intro, anchor: .bottom)
                    }
                }
            }

            Rule()
            StatsSectionLabel("Temperature")
            VStack(spacing: 7) {
                StatRow("CPU", MacStatsFormat.temperature(s.thermal.cpuAverage),
                        colour: s.thermal.cpuAverage.flatMap { MacStatsColour.level(StatLevel(celsius: $0), for: .temperature) }, number: s.thermal.cpuAverage)
                StatRow("GPU", MacStatsFormat.temperature(s.thermal.gpuAverage),
                        colour: s.thermal.gpuAverage.flatMap { MacStatsColour.level(StatLevel(celsius: $0), for: .temperature) }, number: s.thermal.gpuAverage)
                if s.thermal.ssd != nil { StatRow("SSD", MacStatsFormat.temperature(s.thermal.ssd), number: s.thermal.ssd) }
            }

            if !s.fans.isEmpty {
                Rule()
                HStack {
                    Text(s.fans.count == 1 ? "Fan" : "Fans").font(.system(size: 13)).foregroundStyle(IsletInk.secondary)
                    Spacer()
                    Pill(title: FanProfiles.shared.profile.title, chevron: true) { open(.fans) }
                }
                .padding(.bottom, 8)
                VStack(spacing: 7) {
                    ForEach(Array(s.fans.enumerated()), id: \.offset) { i, fan in
                        StatRow(MacStatsFormat.fanName(i, of: s.fans.count), MacStatsFormat.rpm(fan.rpm), number: fan.rpm)
                    }
                }
            }

            Rule()
            Footer()
        }
        .onAppear {
            if reduceMotion { intro = 1 } else { withAnimation(.spring(response: 0.6, dampingFraction: 0.85).delay(0.12)) { intro = 1 } }
        }
    }
}

private struct Tile<Content: View>: View {
    let title: String
    let value: String
    /// What `value` shows, so its digits roll up as it rises and down as it falls.
    let number: Double?
    let level: StatLevel
    let action: (() -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IsletRadius.platter, style: .continuous)
        let body = VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(IsletInk.secondary)
                if action != nil {
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(IsletInk.tertiary)
                }
            }
            Text(value).font(.system(size: 22, weight: .semibold)).monospacedDigit()
                .foregroundStyle(MacStatsColour.level(level) ?? Color(nsColor: .labelColor))
            content
        }
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(IsletCard(shape: shape))
        .contentShape(shape)
        if let action {
            Button(action: action) { body }.buttonStyle(StatsPressStyle(shape: shape))
        } else {
            body
        }
    }
}

private struct CoreTypeRow: View {
    let letter: String
    let value: Double?
    let colour: Color
    /// The share of the bar shown, for the page's intro (1: all of it).
    var reveal = 1.0

    var body: some View {
        HStack(spacing: 6) {
            Text(letter).font(.system(size: 11, weight: .bold)).foregroundStyle(colour).frame(width: 9, alignment: .leading)
            MeterBar(fraction: value ?? 0, colour: colour, reveal: reveal)
            // One line always: "100%" is wider than the 30 pt that "99%" fits in, and wrapped its % onto a second line.
            Text(MacStatsFormat.percent(value)).font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(IsletInk.primary).lineLimit(1).fixedSize()
                .frame(width: 34, alignment: .trailing)
        }
    }
}

// MARK: - CPU

private struct MacStatsCPUPage: View {
    let stats: MacStats
    let back: () -> Void

    var body: some View {
        let s = stats.snapshot
        let cores = s.cpu?.cores.count ?? 1, eCount = s.cpu?.efficiencyCount ?? 0
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "CPU", trailing: MacStatsFormat.percent(s.cpu?.total), number: s.cpu?.total, back: back)
            SpecLine(title: stats.specs?.chip, detail: stats.specs?.cpuDetail)
            HStack(spacing: 0) {
                Text("Last 10 minutes").font(.system(size: 13)).foregroundStyle(IsletInk.secondary).fixedSize()
                Spacer(minLength: 4)
                if eCount > 0 { Legend(name: "Efficiency", colour: MacStatsColour.efficiency) }
                Legend(name: "Performance", colour: MacStatsColour.performance)
            }
            let points = stats.buckets
            let perf = (colour: MacStatsColour.performance,
                        values: points.map { $0.performance * Double(cores - eCount) / Double(cores) })
            let eff = (colour: MacStatsColour.efficiency,
                       values: points.map { $0.efficiency * Double(eCount) / Double(cores) })
            LoadChart(layers: (eCount > 0 ? [eff] : []) + [perf], newest: points.last?.date,
                      readout: ChartReadout(dates: points.map(\.date)) { i in
                          let total = perf.values[i] + eff.values[i]
                          return eCount > 0
                              ? "\(MacStatsFormat.percent(total)) · E \(MacStatsFormat.percent(points[i].efficiency)) P \(MacStatsFormat.percent(points[i].performance))"
                              : MacStatsFormat.percent(total)
                      })
                .padding(.top, 8)

            Rule()
            StatsSectionLabel("Cores")
            if let cpu = s.cpu {
                HStack(alignment: .bottom, spacing: 14) {
                    if cpu.efficiencyCount > 0 {
                        CoreGroup(name: "Efficiency", cores: Array(cpu.cores.prefix(cpu.efficiencyCount)), total: cpu.efficiency,
                                  colour: MacStatsColour.efficiency, part: .efficiency)
                    }
                    CoreGroup(name: "Performance", cores: Array(cpu.cores.dropFirst(cpu.efficiencyCount)), total: cpu.performance,
                              colour: MacStatsColour.performance, part: .performance)
                }
            }
            VStack(spacing: 7) {
                StatRow("User · System", "\(MacStatsFormat.percent(s.cpu?.user)) · \(MacStatsFormat.percent(s.cpu?.system))")
                StatRow("Temperature", MacStatsFormat.temperatures(s.thermal.cpuAverage, hottest: s.thermal.cpuHottest))
            }
            .padding(.top, 12)

            Rule()
            StatsSectionLabel("Using the most")
            // A few more than are shown, so one just under the fifth doesn't push in on a small difference.
            ProcessList(groups: ProcessNames.group(s.topCPU, limit: 8), empty: "Reading…", format: MacStatsFormat.share,
                        gap: 0.02, stoppable: true)
            Caption("100% is one core: a busy app can pass it.").padding(.top, 8)
            Rule()
            Footer()
        }
    }
}

private struct CoreGroup: View {
    let name: String
    let cores: [Double]
    let total: Double
    let colour: Color
    let part: MacStatsSettings.WarnPart

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(cores.enumerated()), id: \.offset) { _, load in
                    VBar(fraction: load, colour: MacStatsColour.level(StatLevel(load: load), for: part) ?? colour)
                        .frame(width: 12, height: 36)
                }
            }
            HStack(spacing: 3) {
                Text(name).foregroundStyle(colour)
                Text(MacStatsFormat.percent(total)).foregroundStyle(IsletInk.primary).monospacedDigit()
            }
            .font(.system(size: 11))
        }
    }
}

// MARK: - Memory

private struct MacStatsMemoryPage: View {
    let stats: MacStats
    let back: () -> Void

    var body: some View {
        let s = stats.snapshot
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "Memory",
                       trailing: s.memory.map { MacStatsFormat.gigabytes($0.used) } ?? "–",
                       number: s.memory.map { Double($0.used) }, back: back)
            SpecLine(title: stats.specs?.memoryTitle.map { "\($0) memory" }, detail: stats.specs?.memoryDetail)
            HStack {
                Text("Last 10 minutes").font(.system(size: 13)).foregroundStyle(IsletInk.secondary)
                Spacer()
                Text(MacStatsFormat.pressure(s.memory?.pressure ?? .normal).capitalized)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MacStatsColour.level(StatLevel(s.memory?.pressure ?? .normal), for: .memory) ?? Color(nsColor: .labelColor))
            }
            MemoryChart(points: stats.buckets)
                .padding(.top, 8)
            Caption("Full is fine: macOS keeps spare memory busy. The colour is pressure, how hard it's working to find room.")
                .padding(.top, 8)

            Rule()
            if let m = s.memory {
                MemoryBar(memory: m, height: 8)
                VStack(spacing: 7) {
                    KeyRow("Apps", MacStatsFormat.gigabytes(m.app), MacStatsColour.memory, number: Double(m.app))
                    KeyRow("Kept for macOS", MacStatsFormat.gigabytes(m.wired), MacStatsColour.memory.opacity(0.6), number: Double(m.wired))
                    KeyRow("Compressed", MacStatsFormat.gigabytes(m.compressed), MacStatsColour.memory.opacity(0.35),
                           number: Double(m.compressed))
                    KeyRow("Free", MacStatsFormat.gigabytes(m.free), Color(nsColor: .quaternaryLabelColor), number: Double(m.free))
                    KeyRow("Swap used", MacStatsFormat.megabytesOrGigabytes(Double(m.swapUsed)), nil, number: Double(m.swapUsed))
                }
                .padding(.top, 10)
            }

            Rule()
            StatsSectionLabel("Using the most")
            ProcessList(groups: ProcessNames.group(s.topMemory, limit: 8), empty: "Reading…",
                        format: MacStatsFormat.megabytesOrGigabytes, gap: 50 * 1_048_576, stoppable: true)
            Rule()
            Footer()
        }
    }
}

/// Apps, kept for macOS and compressed, in shades of the memory colour, out of the whole.
private struct MemoryBar: View {
    let memory: MemorySample
    let height: CGFloat
    /// The share of the bar shown, for the page's intro (1: all of it).
    var reveal = 1.0

    var body: some View {
        GeometryReader { geo in
            let total = max(Double(memory.total), 1), w = geo.size.width * reveal
            HStack(spacing: 1.5) {
                Rectangle().fill(MacStatsColour.memory).frame(width: w * Double(memory.app) / total)
                Rectangle().fill(MacStatsColour.memory.opacity(0.6)).frame(width: w * Double(memory.wired) / total)
                Rectangle().fill(MacStatsColour.memory.opacity(0.35)).frame(width: w * Double(memory.compressed) / total)
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(IsletInk.faint)
        .clipShape(Capsule())
    }
}

// MARK: - GPU

private struct MacStatsGPUPage: View {
    let stats: MacStats
    let back: () -> Void

    var body: some View {
        let s = stats.snapshot
        VStack(alignment: .leading, spacing: 0) {
            PageHeader(title: "GPU", trailing: MacStatsFormat.percent(s.gpu?.utilization), number: s.gpu?.utilization, back: back)
            SpecLine(title: stats.specs?.gpu.map { "\($0) GPU" }, detail: stats.specs?.gpuDetail)
            Text("Last 10 minutes").font(.system(size: 13)).foregroundStyle(IsletInk.secondary)
            let points = stats.buckets
            LoadChart(layers: [(colour: MacStatsColour.gpu, values: points.map(\.gpu))], newest: points.last?.date,
                      readout: ChartReadout(dates: points.map(\.date)) { MacStatsFormat.percent(points[$0].gpu) })
                .padding(.top, 8)

            Rule()
            VStack(spacing: 7) {
                StatRow("Neural Engine", s.energy.map { $0.neuralEngine < 0.05 ? "Idle" : MacStatsFormat.watts($0.neuralEngine) } ?? "–")
                StatRow("Memory in use", s.gpu.map { MacStatsFormat.megabytes($0.memoryInUse) } ?? "–",
                        number: s.gpu.map { Double($0.memoryInUse) })
                StatRow("Power", MacStatsFormat.watts(s.energy?.gpu), number: s.energy?.gpu)
                StatRow("Temperature", MacStatsFormat.temperatures(s.thermal.gpuAverage, hottest: s.thermal.gpuHottest))
            }

            Rule()
            StatsSectionLabel("Using the most")
            ProcessList(groups: ProcessNames.group(s.topGPU, limit: 8), empty: "Nothing is using the GPU right now.",
                        format: MacStatsFormat.share, gap: 0.02)
            Caption("Only apps using the GPU right now.").padding(.top, 8)
            Rule()
            Footer()
        }
    }
}

// MARK: - Fans

/// The fans and their profile, compact (owner, 2026-12-03, mock-up A at https://claude.ai/artifact/VGFVJd6pHshd93PoXiM5Be):
/// one card for the fans, the profile switch, and each option one line, with its explanation behind ⓘ.
struct FansSection: View {
    let stats: MacStats
    /// One fan (the 14″ MacBook Pro with a base chip): every sentence says "the fan" (owner, 2026-12-03).
    private var one: Bool { stats.snapshot.fans.count == 1 }
    let fans = FanControl.shared
    let profiles = FanProfiles.shared
    let power = PowerModeController.shared
    @AppStorage(FanControl.enabledKey) private var fanControl = false
    /// The slider while it's being dragged; sent when it's let go.
    @State private var dragging: Double?
    /// The profile picker's selection slides between the profiles.
    @Namespace private var picker
    /// The ⓘ explanations open (tooltips don't show in the notch's panels; owner, 2026-12-03).
    @State private var manualInfo = false
    @State private var noiseInfo = false
    @State private var coolInfo = false
    private static let manualNote = "Quietest on the left, full speed on the right. If the Mac gets too hot for this speed, macOS takes over again."

    var body: some View {
        let s = stats.snapshot
        VStack(alignment: .leading, spacing: 8) {
            fanCard(s)
            // What's under the switch fades in and out with the profile, the takeover and any note, while the panel
            // eases to its new size, rather than popping in.
            VStack(alignment: .leading, spacing: 8) { control(s) }
                .animation(.easeInOut(duration: 0.2), value: profiles.profile)
                .animation(.easeInOut(duration: 0.2), value: profiles.auto)
                .animation(.easeInOut(duration: 0.2), value: fans.busy)
                .animation(.easeInOut(duration: 0.2), value: fans.note)
                .animation(.easeInOut(duration: 0.2), value: profiles.note)
                .animation(.easeInOut(duration: 0.2), value: helperIndex)
                .animation(.easeInOut(duration: 0.2), value: fanControl)
        }
        .onAppear { profiles.refresh(); power.refresh() }
        .onChange(of: fanControl) { _, on in if on { profiles.refresh() } }
    }

    static func automaticNote(one: Bool) -> String {
        one ? "macOS runs the fan and the power: off until the Mac gets warm, then faster as it heats." : "macOS runs the fans and the power: off until the Mac gets warm, then faster as it heats."
    }

    private var helperIndex: Int {
        switch fans.helper { case .ready: 0; case .needsApproval: 1; case .notInstalled: 2; case .failed: 3 }
    }

    // MARK: Fans

    /// Each fan on its own row (name, speed, bar), then how loud they are.
    private func fanCard(_ s: MacStatsSnapshot) -> some View {
        // A row per fan: its name, speed and bar together (owner, 2026-12-06, mock-up A at
        // https://claude.ai/artifact/QDiD4vFgiLoFshnAyQdiUj), so no speed has to be matched to a bar by position.
        VStack(alignment: .leading, spacing: 9) {
            ForEach(Array(s.fans.enumerated()), id: \.offset) { i, fan in
                let name = MacStatsFormat.fanName(i, of: s.fans.count)
                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        Text(s.fans.count == 2 ? name + " fan" : name).foregroundStyle(IsletInk.primary)
                        Spacer(minLength: 6)
                        Text(MacStatsFormat.rpm(fan.rpm)).monospacedDigit().foregroundStyle(IsletInk.primary).lineLimit(1)
                    }
                    .font(.system(size: 13))
                    MeterBar(fraction: fan.rpm / max(fan.max, 1), colour: Color(nsColor: .labelColor))
                }
                .accessibilityElement(children: .combine)
            }
            Rectangle().fill(IsletInk.rule).frame(height: 1)
            HStack(spacing: 6) {
                Text("How loud").foregroundStyle(IsletInk.secondary)
                Spacer(minLength: 6)
                if let n = MacStatsFormat.noise(rpm: s.fastestFan?.rpm ?? 0, min: range(s).lowerBound) {
                    (Text(n.word).foregroundStyle(n.colour).fontWeight(.semibold)
                        + Text(n.db > 0 ? " · about \(n.db) dB" : "").foregroundStyle(IsletInk.secondary))
                        .monospacedDigit()
                    FanInfo(text: "How loud", open: $noiseInfo)
                }
            }
            .font(.system(size: 12))
            if noiseInfo {
                HStack(alignment: .top, spacing: 8) {
                    Caption((one ? "How loud is an estimate from the fan's speed, for a quiet room." : "How loud is an estimate from the fans' speed, for a quiet room.")
                            + (MacStatsFormat.fanRange(s.fans).map { " An empty bar is the slowest and a full one the fastest: \($0)." } ?? ""))
                    Spacer(minLength: 6)
                    Toggle("Show in menu bar", isOn: Binding(get: { profiles.noiseInMenuBar }, set: { profiles.setNoiseInMenuBar($0) }))
                        .toggleStyle(.checkbox).controlSize(.mini).font(.system(size: 11)).fixedSize()
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: noiseInfo)
        .padding(EdgeInsets(top: 9, leading: 10, bottom: 9, trailing: 10))
        .background(FanPlatter())
        .contextMenu {
            Toggle("Show How Loud in the Menu Bar", isOn: Binding(get: { profiles.noiseInMenuBar },
                                                                   set: { profiles.setNoiseInMenuBar($0) }))
        }
    }

    // MARK: Profile

    @ViewBuilder private func control(_ s: MacStatsSnapshot) -> some View {
        profilePicker
        if profiles.auto { FanAutoSection().transition(.opacity) }
        // Overlapping while one fades into the other, so the two never stack up for a moment.
        ZStack(alignment: .topLeading) {
            Group {
                switch profiles.profile {
                case .automatic:
                    Caption(Self.automaticNote(one: one)).padding(.horizontal, 4)
                case .quiet:
                    quiet
                case .cool:
                    if profiles.canUseHelper { cool(s) } else { setup("Cool") }
                case .manual:
                    if profiles.canUseHelper, case .manual(let rpm) = fans.mode {
                        slider(rpm: rpm, range: range(s))
                    } else if profiles.canUseHelper {
                        slider(rpm: manualStart, range: range(s))
                    } else {
                        setup("Manual")
                    }
                }
            }
            .id(profiles.profile)
            .transition(.opacity)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if fans.busy && (profiles.profile == .manual || (profiles.profile == .cool && profiles.chill)) {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Caption(one ? "Taking over the fan…" : "Taking over the fans…")
            }
            .padding(.horizontal, 4)
            .transition(.opacity)
        }
        if let note = profiles.note ?? fans.note {
            Text(note).font(.system(size: 11)).foregroundStyle(Color.isletRedText).padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
        }
        if profiles.canUseHelper { FanQuietHours(range: range(s)) }
        if profiles.profile.needsHelper && profiles.canUseHelper {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield").font(.system(size: 10))
                Text("Back to macOS on quit, sleep, restart, or at \(MacStatsFormat.temperature(FanHelperInfo.handBackCelsius)).")
            }
            .font(.system(size: 11)).foregroundStyle(IsletInk.tertiary)
            .padding(.horizontal, 4)
        }
    }

    private var quiet: some View {
        FanRow(icon: "tortoise.fill", tint: Color(hex: 0xFFD60A), title: "Energy Mode",
               info: one ? "The Mac draws less power, so it makes less heat and the fan rarely needs to start. macOS still runs it. Apps can feel a little slower. On battery and on the power adapter; choosing another profile puts Energy Mode back to how it was." : "The Mac draws less power, so it makes less heat and the fans rarely need to start. macOS still runs them. Apps can feel a little slower. On battery and on the power adapter; choosing another profile puts Energy Mode back to how it was.") {
            if profiles.busy {
                ProgressView().controlSize(.mini)
            } else {
                Text("Low Power").font(.system(size: 12.5)).foregroundStyle(Color(hex: 0xFFD60A))
            }
        }
        .background(FanPlatter())
    }

    private func cool(_ s: MacStatsSnapshot) -> some View {
        let lo = s.fans.map(\.min).max() ?? 2300, hi = s.fans.map(\.max).min() ?? 7800
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    FanMiniSwitch(options: ["Cool", "Chill"], selected: profiles.chill ? 1 : 0, width: 120) { profiles.setChill($0 == 1) }
                    Spacer(minLength: 6)
                    FanInfo(text: profiles.chill ? "Chill" : "Cool", open: $coolInfo)
                }
                CoolCurve(curve: .of(chill: profiles.chill), now: fans.cool?.smoothed ?? s.thermal.hotSpots, raw: fans.cool?.raw,
                          minRPM: lo, maxRPM: hi, actualRPM: s.fastestFan?.rpm, oneFan: one)
                    .frame(height: 76)
                    .animation(.easeInOut(duration: 0.25), value: profiles.chill)
                if let c = fans.cool { following(c) }
                if coolInfo {
                    Caption((profiles.chill
                          ? one ? "Chill: the fan never goes under \(MacStatsFormat.rpm(FanCurve.chill.base(min: lo, max: hi))), and reaches full speed when the chip's hot spots reach \(MacStatsFormat.temperature(FanCurve.chill.full)). The coolest the Mac can run, and the loudest." : "Chill: the fans never go under \(MacStatsFormat.rpm(FanCurve.chill.base(min: lo, max: hi))), and reach full speed when the chip's hot spots reach \(MacStatsFormat.temperature(FanCurve.chill.full)). The coolest the Mac can run, and the loudest."
                          : one ? "Cool: the fan keeps turning at its lowest speed, rises from \(MacStatsFormat.temperature(FanCurve.cool.start)) and is at full speed by \(MacStatsFormat.temperature(FanCurve.cool.full)). The Mac stays cooler, with more fan noise." : "Cool: the fans keep turning at their lowest speed, rise from \(MacStatsFormat.temperature(FanCurve.cool.start)) and are at full speed by \(MacStatsFormat.temperature(FanCurve.cool.full)). The Mac stays cooler, with more fan noise.")
                            + (one ? " The fan follows whichever part needs cooling most." : " The fans follow whichever part needs cooling most."))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 4)
                        .transition(.opacity)
                }
            }
            .padding(EdgeInsets(top: 8, leading: 10, bottom: 6, trailing: 10))
            .animation(.easeInOut(duration: 0.2), value: coolInfo)
            .background(FanPlatter())
            FanCoolOptions()
        }
    }

    /// "Keeping the battery cool · 81°F": the part setting the pace, in plain words on its own line (owner,
    /// 2026-12-03: the readings and the chip's-scale note confused more than they helped).
    private func following(_ c: FanControl.CoolStatus) -> some View {
        let what: String = {
            switch c.driver {
            case "Battery": return "Keeping the battery cool"
            case "SSD": return "Keeping the SSD cool"
            case "Case": return "Keeping the case cool to the touch"
            case "Busy": return one ? "The chip is busy, so the fan is starting early" : "The chip is busy, so the fans are starting early"
            default: return "Keeping the chip cool"
            }
        }()
        let value = c.driver == "Busy" ? nil : c.partCelsius.map { MacStatsFormat.temperature($0) }
        return Text(what + (value.map { " · " + $0 } ?? ""))
            .font(.system(size: 11)).foregroundStyle(IsletInk.secondary).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Cool or Manual chosen without fan control: turn it on, install the helper, or allow it.
    @ViewBuilder private func setup(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !fanControl {
                Caption(one ? "\(name) changes the fan itself, which is off in Settings > Mac Stats." : "\(name) changes the fans itself, which is off in Settings > Mac Stats.")
                Pill(title: one ? "Let Me Control the Fan" : "Let Me Control the Fans", chevron: false) { fanControl = true }.padding(.top, 8)
            } else {
                switch fans.helper {
                case .ready:
                    EmptyView()
                case .needsApproval:
                    Caption("Allow Dynamic Peninsula's fan helper in Login Items, under Allow in the Background.")
                    Pill(title: "Open Login Items…", chevron: false) { fans.openLoginItems() }.padding(.top, 8)
                case .notInstalled, .failed:
                    Caption(one ? "Changing the fan needs a small helper that runs as an administrator. macOS asks you to allow it once." : "Changing the fans needs a small helper that runs as an administrator. macOS asks you to allow it once.")
                    if case .failed(let why) = fans.helper {
                        Text(why).font(.system(size: 11)).foregroundStyle(Color.isletRedText).padding(.top, 6)
                    }
                    Pill(title: fans.helper == .notInstalled ? "Install Fan Helper…" : "Reinstall Fan Helper…", chevron: false) {
                        fans.install()
                    }
                    .padding(.top, 8)
                }
            }
        }
        .padding(.horizontal, 4)
    }

    /// Auto / macOS / Quiet / Cool / Manual, like the battery's Energy Mode switch.
    private var profilePicker: some View {
        // Auto first, then the profiles; Auto shows the profile it chose as well, more faintly.
        let current: FanProfiles.Profile? = profiles.auto ? nil : profiles.profile
        let items: [FanProfiles.Profile?] = [nil] + FanProfiles.Profile.allCases.map { $0 }
        return HStack(spacing: 2) {
            ForEach(items, id: \.self) { p in
                let selected = p == current
                let chosenByAuto = profiles.auto && p == profiles.profile
                Button {
                    if let p { profiles.select(p, manualRPM: manualStart) } else { profiles.selectAuto() }
                } label: {
                    Text(p?.title ?? "Auto").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(selected ? IsletInk.onKnob : chosenByAuto ? IsletInk.primary : IsletInk.secondary)
                        .lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity).frame(height: 24)
                        .background {
                            if selected { IsletKnob(shape: Capsule()).matchedGeometryEffect(id: "selection", in: picker) }
                            else if chosenByAuto { Capsule().strokeBorder(IsletInk.rule, lineWidth: 1) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(StatsPressStyle(shape: Capsule(), scales: false))
                // Every profile stays pressable while the fans are being taken over: a newer choice overtakes it.
            }
        }
        .padding(3)
        .background(Capsule().fill(IsletInk.faint))
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: current)
    }

    // MARK: Manual

    /// Where Manual starts: the fans' speed now if they're turning, else a quiet 3,000 rpm.
    private var manualStart: Double {
        let r = range(stats.snapshot)
        let now = stats.snapshot.fastestFan?.rpm ?? 0
        return min(max(now > 1 ? (now / 100).rounded() * 100 : 3000, r.lowerBound), r.upperBound)
    }

    private func range(_ s: MacStatsSnapshot) -> ClosedRange<Double> {
        let lo = s.fans.map(\.min).max() ?? 2300, hi = s.fans.map(\.max).min() ?? 7800
        return lo < hi ? lo...hi : 2300...7800
    }

    private func slider(rpm: Double, range: ClosedRange<Double>) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(one ? "Fan" : "Both fans").font(.system(size: 12.5)).foregroundStyle(IsletInk.primary)
                FanInfo(text: Self.manualNote, open: $manualInfo)
                Spacer(minLength: 6)
                Text(MacStatsFormat.rpm(dragging ?? rpm)).font(.system(size: 12.5)).monospacedDigit().foregroundStyle(IsletInk.primary)
            }
            .frame(height: 22)
            if manualInfo { Caption(Self.manualNote).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 2) }
            Slider(value: Binding(get: { dragging ?? rpm }, set: { dragging = $0 }), in: range, step: 100) { editing in
                if !editing, let value = dragging {
                    dragging = nil
                    profiles.setManual(rpm: value)
                }
            }
            .controlSize(.small)
            .disabled(fans.busy)
        }
        .padding(EdgeInsets(top: 5, leading: 10, bottom: 8, trailing: 10))
        .background(FanPlatter())
    }
}

/// Cool's curve: fan speed against the CPU temperature, off below the start (Cool) or at the minimum (Chill), rising
/// to the maximum, with the CPU now marked. Temperatures in the Mac's own unit.
private struct CoolCurve: View {
    let curve: FanCurve
    /// The smoothed reading the fans follow (where the dot sits across).
    let now: Double?
    /// This moment's reading before smoothing (a tick on the axis), when the helper says.
    var raw: Double? = nil
    /// The fans' lowest and highest speeds, and the faster fan's speed now (where the dot sits up).
    var minRPM: Double = 2300
    var maxRPM: Double = 7800
    var actualRPM: Double? = nil
    /// One fan: "the fan" in the words.
    var oneFan = false
    private static let low = 30.0, high = 90.0
    private static let blue = Color(hex: 0x64D2FF)

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height - 14, top: CGFloat = 4
            let x = { (c: Double) in CGFloat((min(max(c, Self.low), Self.high) - Self.low) / (Self.high - Self.low)) * w }
            let y = { (rpm: Double) in h - (h - top) * CGFloat(min(max(rpm / max(maxRPM, 1), 0), 1)) }
            let start = x(curve.start), full = x(curve.full), floorY = y(minRPM)
            let baseY = y(curve.base(min: minRPM, max: maxRPM))
            // Cool leaves the fans to macOS below its start; Chill holds them from the lowest speed up.
            let handsOff = curve.release != nil
            let from: CGFloat = handsOff ? start : 0
            ZStack(alignment: .topLeading) {
                if handsOff {
                    Rectangle().fill(IsletInk.faint.opacity(0.5)).frame(width: start, height: h - top).offset(y: top)
                    Text("macOS").font(.system(size: 9.5, weight: .medium)).foregroundStyle(IsletInk.tertiary)
                        .position(x: start / 2, y: top + 9)
                }
                Path { p in p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: w, y: h)) }
                    .stroke(IsletInk.faint, lineWidth: 1)
                // The lowest speed: the fans can't turn slower than this while they spin, whoever runs them.
                Path { p in p.move(to: CGPoint(x: 0, y: floorY)); p.addLine(to: CGPoint(x: w, y: floorY)) }
                    .stroke(IsletInk.tertiary, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                Text("Lowest \(MacStatsFormat.rpm(minRPM))").font(.system(size: 9)).foregroundStyle(IsletInk.tertiary)
                    .fixedSize().position(x: w - 38, y: floorY + 7)
                Path { p in
                    p.move(to: CGPoint(x: from, y: h))
                    p.addLine(to: CGPoint(x: from, y: baseY))
                    p.addLine(to: CGPoint(x: start, y: baseY))
                    p.addLine(to: CGPoint(x: full, y: top))
                    p.addLine(to: CGPoint(x: w, y: top))
                    p.addLine(to: CGPoint(x: w, y: h))
                    p.closeSubpath()
                }
                .fill(Self.blue.opacity(0.14))
                Path { p in
                    p.move(to: CGPoint(x: from, y: baseY))
                    p.addLine(to: CGPoint(x: start, y: baseY))
                    p.addLine(to: CGPoint(x: full, y: top))
                    p.addLine(to: CGPoint(x: w, y: top))
                }
                .stroke(Self.blue, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                if let now {
                    let nx = x(now)
                    Path { p in p.move(to: CGPoint(x: nx, y: top)); p.addLine(to: CGPoint(x: nx, y: h)) }
                        .stroke(IsletInk.tertiary, style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    if let raw {
                        // This second's reading: it jumps about; the dot follows the smoothed one.
                        Path { p in p.move(to: CGPoint(x: x(raw), y: h - 5)); p.addLine(to: CGPoint(x: x(raw), y: h + 1)) }
                            .stroke(IsletInk.secondary, lineWidth: 1.5)
                    }
                    if let actualRPM {
                        let ny = y(actualRPM)
                        Circle().fill(IsletInk.primary).frame(width: 8, height: 8).position(x: nx, y: ny)
                        Text(actualRPM < 1 ? oneFan ? "Fan off" : "Fans off" : MacStatsFormat.rpm(actualRPM))
                            .font(.system(size: 9.5, weight: .medium)).foregroundStyle(IsletInk.primary).fixedSize()
                            .position(x: min(max(nx + (nx > w - 60 ? -32 : 32), 30), w - 30), y: max(ny - 9, top + 6))
                    }
                }
                let ly = geo.size.height - 5
                label(curve.start, x: max(start, 18), y: ly)
                label(curve.full, x: min(full, w - 18), y: ly)
            }
            .frame(width: w, height: geo.size.height)
        }
        .accessibilityElement()
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        let start = MacStatsFormat.temperature(curve.start), full = MacStatsFormat.temperature(curve.full)
        let fans = actualRPM.map { oneFan ? " The fan is at \(MacStatsFormat.rpm($0)) now." : " The fans are at \(MacStatsFormat.rpm($0)) now." } ?? ""
        let base = MacStatsFormat.rpm(curve.base(min: minRPM, max: maxRPM))
        return (curve.release == nil
            ? "Fan speed by temperature: always at least \(base), rising from \(start) to full speed at \(full)."
            : oneFan ? "Fan speed by temperature: macOS runs the fan below \(start), then it rises to full speed at \(full)." : "Fan speed by temperature: macOS runs the fans below \(start), then they rise to full speed at \(full).") + fans
    }

    private func label(_ celsius: Double, x: CGFloat, y: CGFloat) -> some View {
        Text(MacStatsFormat.temperature(celsius)).font(.system(size: 9.5)).foregroundStyle(IsletInk.secondary).fixedSize()
            .position(x: x, y: y)
    }
}

// MARK: - Parts

struct PageHeader<Trailing: View>: View {
    let title: String
    let trailing: String?
    let number: Double?
    let back: () -> Void
    @ViewBuilder var extra: Trailing

    init(title: String, trailing: String?, number: Double? = nil, back: @escaping () -> Void,
         @ViewBuilder extra: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing
        self.number = number
        self.back = back
        self.extra = extra()
    }

    var body: some View {
        HStack {
            Button(action: back) {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                        .frame(width: 24, height: 24)
                        .background(IsletCard(shape: Circle()))
                    Text(title).font(.system(size: 15, weight: .bold))
                }
                // Room round the name for the hover's pill.
                .padding(.trailing, 10)
                .foregroundStyle(IsletInk.primary)
                .contentShape(Capsule())
            }
            .buttonStyle(StatsPressStyle(shape: Capsule()))
            .keyboardShortcut(.leftArrow, modifiers: [.command])
            .help("Back")
            Spacer()
            if let trailing {
                Text(trailing).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(IsletInk.primary)
            }
            extra
        }
        .padding(.bottom, 12)
    }
}

/// The hardware a page is about, under its title: "Apple M4 Pro", then "12 cores: 8 performance, 4 efficiency".
struct SpecLine: View {
    let title: String?
    let detail: String?

    var body: some View {
        if title != nil || detail != nil {
            VStack(alignment: .leading, spacing: 1) {
                if let title { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(IsletInk.primary) }
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(IsletInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, 12)
            .accessibilityElement(children: .combine)
        }
    }
}

/// Load over the last 10 minutes, stacked when there's more than one series.
private struct LoadChart: View {
    /// Bottom to top.
    let layers: [(colour: Color, values: [Double])]
    let newest: Date?
    /// What the pointer shows over the chart.
    var readout: ChartReadout?

    var body: some View {
        // Each layer sits on the ones under it.
        var stacked: [[Double]] = []
        for layer in layers {
            let below = stacked.last
            stacked.append(layer.values.enumerated().map { i, v in v + (below.map { i < $0.count ? $0[i] : 0 } ?? 0) })
        }
        let colours = layers.map(\.colour)
        return PercentFrame(height: 84, readout: readout) {
            SlidingPlot(series: stacked, newest: newest, top: 1) { drawn, top in
                ZStack {
                    ForEach(drawn.indices, id: \.self) { i in
                        SlotShape(kind: .area, upper: drawn[i], lower: i == 0 ? .zero : drawn[i - 1], top: top)
                            .fill(colours[min(i, colours.count - 1)])
                    }
                }
            }
        }
        .overlay {
            if (layers.first?.values.count ?? 0) < 2 {
                Text("Starting…").font(.system(size: 11)).foregroundStyle(IsletInk.tertiary)
            }
        }
    }
}

/// How full memory was over the last 10 minutes: a thin bar a slot, coloured by the pressure at the time.
private struct MemoryChart: View {
    let points: [MacStatsPoint]

    var body: some View {
        // One series a pressure level, each bar in the series of its own level and nothing in the others.
        let levels: [StatLevel] = [.normal, .warning, .critical]
        let series = levels.map { level in points.map { StatLevel($0.memoryPressure) == level ? $0.memoryFraction : 0 } }
        let colours = levels.map { MacStatsColour.level($0, for: .memory) ?? MacStatsColour.memory }
        let readout = ChartReadout(dates: points.map(\.date)) { i in
            let p = points[i]
            return "\(MacStatsFormat.percent(p.memoryFraction)) full · \(MacStatsFormat.pressure(p.memoryPressure)) pressure"
        }
        return PercentFrame(height: 64, readout: readout) {
            SlidingPlot(series: series, newest: points.last?.date, top: 1) { drawn, top in
                ZStack {
                    ForEach(drawn.indices, id: \.self) { i in
                        SlotShape(kind: .bars, upper: drawn[i], lower: .zero, top: top).fill(colours[i])
                    }
                }
            }
        }
    }
}

/// A plot with 0, 50 and 100% marked across it and labelled on the right; no time labels.
private struct PercentFrame<Plot: View>: View {
    let height: CGFloat
    var readout: ChartReadout?
    @ViewBuilder let plot: Plot

    var body: some View {
        HStack(spacing: 5) {
            plot
                .chartHover(readout)
                .background {
                    GeometryReader { g in
                        Path { p in
                            for f in [0.0, 0.5, 1.0] {
                                let y = min(max((g.size.height * (1 - f)).rounded() + 0.5, 0.5), g.size.height - 0.5)
                                p.move(to: CGPoint(x: 0, y: y))
                                p.addLine(to: CGPoint(x: g.size.width, y: y))
                            }
                        }
                        .stroke(IsletInk.rule, lineWidth: 1)
                    }
                }
            ZStack(alignment: .topLeading) {
                ForEach([0.0, 0.5, 1.0], id: \.self) { f in
                    Text("\(Int(f * 100))%").font(.system(size: 9)).foregroundStyle(IsletInk.tertiary)
                        .fixedSize()
                        .position(x: 12, y: min(max(height * (1 - f), 5), height - 5))
                }
            }
            .frame(width: 24, height: height)
        }
        .frame(height: height)
    }
}

struct Sparkline: View {
    let values: [Double]
    /// The newest slot's start: a new one slides the line along; the same one only updates its value.
    let newest: Date?
    let top: Double
    /// nil: the label colour.
    let colour: Color?
    var height: CGFloat = 26
    var gap: CGFloat = 6

    var body: some View {
        let ink = colour ?? Color(nsColor: .labelColor)
        SlidingPlot(series: [values], newest: newest, top: top) { drawn, top in
            if let line = drawn.first, line.values.count > 1 {
                ZStack {
                    SlotShape(kind: .area, upper: line, lower: .zero, top: top, inset: 0.75).fill(ink.opacity(0.18))
                    SlotShape(kind: .line, upper: line, lower: .zero, top: top, inset: 0.75)
                        .stroke(ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .frame(height: height)
        .padding(.top, gap)
    }
}

/// What a chart shows under the pointer: each slot's start time and its reading, as text.
struct ChartReadout {
    /// One a slot, oldest first, the newest drawn at the right edge (as `SlotShape` places them).
    let dates: [Date]
    let text: (Int) -> String
}

extension View {
    /// The pointer over the chart: a line at the nearest slot, and its time and reading above it (Marco's test, 2.0).
    func chartHover(_ readout: ChartReadout?) -> some View { modifier(ChartHover(readout: readout)) }
}

private struct ChartHover: ViewModifier {
    let readout: ChartReadout?
    @State private var pointer: CGFloat?

    func body(content: Content) -> some View {
        if let readout {
            content
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let p) = phase { pointer = p.x } else { pointer = nil }
                }
                .overlay { GeometryReader { g in mark(readout, in: g.size) }.allowsHitTesting(false) }
        } else {
            content
        }
    }

    @ViewBuilder private func mark(_ readout: ChartReadout, in size: CGSize) -> some View {
        let n = min(readout.dates.count, SlotShape.slots)
        let step = size.width / CGFloat(SlotShape.slots - 1)
        if let pointer, n > 0, step > 0 {
            // Slots back from the newest, kept to the ones drawn.
            let back = min(max(Int(((size.width - pointer) / step).rounded()), 0), n - 1)
            let i = readout.dates.count - 1 - back
            let x = size.width - CGFloat(back) * step
            HoverMark(x: x, size: size, text: "\(readout.dates[i].formatted(date: .omitted, time: .shortened)) · \(readout.text(i))")
        }
    }
}

/// The hover's look, shared by the Stats pages' charts and the battery's (Swift Charts): a line down the chart at `x`
/// and the reading in a dark capsule at the top, on whichever side of the line has room.
struct HoverMark: View {
    let x: CGFloat
    let size: CGSize
    let text: String

    var body: some View {
        let left = x < size.width / 2
        ZStack(alignment: .topLeading) {
            Rectangle().fill(IsletInk.secondary).frame(width: 1, height: size.height).offset(x: min(max(x - 0.5, 0), size.width - 1))
            Text(text)
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Capsule().fill(Color.black.opacity(0.72)))
                .padding(left ? .leading : .trailing, left ? x + 4 : size.width - x + 4)
                .frame(width: size.width, alignment: left ? .leading : .trailing)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

/// The 10 minutes in slots, the newest at the right edge (DESIGN.md "Mac Stats (1.7)", Motion), for the sparklines
/// and the pages' charts alike. Within a slot, a new reading eases the newest point (and the scale) to its value; a
/// new slot slides everything along a step, so the plot never jumps.
struct SlidingPlot<Content: View>: View {
    let series: [[Double]]
    let newest: Date?
    let top: Double
    @ViewBuilder let content: (_ drawn: [SlotValues], _ top: Double) -> Content

    /// What's drawn: set together with `shift`, so a new slot never shows a frame out of place. Empty until the
    /// first showing, which draws `series` as it is.
    @State private var drawn: [SlotValues] = []
    @State private var drawnTop: Double = 1
    /// 1 when a slot has just started, the plot one step right of where it belongs; it eases to 0 to slide along.
    @State private var shift: CGFloat = 0
    @State private var slot: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let step = geo.size.width / CGFloat(SlotShape.slots - 1)
            let started = !drawn.isEmpty
            content(started ? drawn : series.map(SlotValues.init), started ? drawnTop : top)
                .offset(x: shift * step)
        }
        .clipped()
        .onAppear {
            drawn = series.map(SlotValues.init)
            drawnTop = top
            slot = newest
        }
        .onChange(of: series) { _, now in update(now) }
    }

    private func update(_ now: [[Double]]) {
        let values = now.map(SlotValues.init)
        let motion = reduceMotion ? nil : MacStatsMotion.reading
        guard newest != slot, !drawn.isEmpty else {
            // The same slot: the newest point and the scale ease to the reading.
            withAnimation(motion) {
                drawn = values
                drawnTop = top
            }
            slot = newest
            return
        }
        slot = newest
        // A new slot: drawn one step right, where the old points already are, then slid into place.
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            drawn = values
            shift = 1
        }
        withAnimation(motion) {
            shift = 0
            drawnTop = top
        }
    }
}

/// A series' values in a form SwiftUI can animate between, so a plot's points ease to their new heights.
struct SlotValues: VectorArithmetic {
    var values: [Double]

    static var zero: SlotValues { SlotValues(values: []) }
    static func + (a: SlotValues, b: SlotValues) -> SlotValues { combine(a, b, +) }
    static func - (a: SlotValues, b: SlotValues) -> SlotValues { combine(a, b, -) }
    mutating func scale(by rhs: Double) { values = values.map { $0 * rhs } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }

    /// Element by element; a shorter one counts as 0 past its end (only `zero`: the plots never animate between
    /// different lengths, a new slot is drawn without animation).
    private static func combine(_ a: SlotValues, _ b: SlotValues, _ f: (Double, Double) -> Double) -> SlotValues {
        let n = max(a.values.count, b.values.count)
        return SlotValues(values: (0..<n).map { i in
            f(i < a.values.count ? a.values[i] : 0, i < b.values.count ? b.values[i] : 0)
        })
    }
}

/// One series across the plot, one slot a step, the newest at the right edge.
struct SlotShape: Shape {
    enum Kind { case area, line, bars }
    static let slots = 120
    static let barWidth: CGFloat = 1.2

    var kind: Kind
    /// Only the newest point of each series, and the scale, are animated: within a slot nothing else changes, and
    /// easing all 120 points every frame (new arrays each time) was the panel's biggest drawing cost. A new slot is
    /// drawn without animation, so the older points never need to ease.
    private var upperHead: [Double]
    private var upperTip: Double
    private var upperCount: Int
    private var lowerHead: [Double]
    private var lowerTip: Double
    private var lowerCount: Int
    /// The value at the top edge.
    var top: Double
    /// Room kept at the top and bottom, for a stroke's width.
    var inset: CGFloat = 0

    /// `lower`: what an area sits on (a stacked chart's layer below); `zero` for the baseline.
    init(kind: Kind, upper: SlotValues, lower: SlotValues, top: Double, inset: CGFloat = 0) {
        self.kind = kind
        let up = upper.values.suffix(Self.slots), lo = lower.values.suffix(Self.slots)
        upperHead = Array(up.dropLast())
        upperTip = up.last ?? 0
        upperCount = up.count
        lowerHead = Array(lo.dropLast())
        lowerTip = lo.last ?? 0
        lowerCount = lo.count
        self.top = top
        self.inset = inset
    }

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, Double> {
        get { AnimatablePair(AnimatablePair(upperTip, lowerTip), top) }
        set {
            upperTip = newValue.first.first
            lowerTip = newValue.first.second
            top = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let n = upperCount
        guard n > 0, top > 0 else { return Path() }
        func up(_ i: Int) -> Double { i < n - 1 ? upperHead[i] : upperTip }
        let r = rect.insetBy(dx: 0, dy: inset)
        let step = rect.width / CGFloat(Self.slots - 1)
        func x(_ i: Int) -> CGFloat { rect.maxX - CGFloat(n - 1 - i) * step }
        func y(_ v: Double) -> CGFloat { r.maxY - CGFloat(min(max(v / top, 0), 1)) * r.height }
        // The lower series ends at the same newest slot, and may be the shorter.
        let m = min(lowerCount, n)
        func below(_ i: Int) -> Double {
            guard m > 0 else { return 0 }
            let e = lowerCount - m + max(0, i - (n - m))
            return e < lowerCount - 1 ? lowerHead[e] : lowerTip
        }

        var p = Path()
        switch kind {
        case .line:
            guard n > 1 else { return p }
            p.addLines((0..<n).map { CGPoint(x: x($0), y: y(up($0))) })
        case .area:
            guard n > 1 else { return p }
            p.move(to: CGPoint(x: x(0), y: y(below(0))))
            for i in 0..<n { p.addLine(to: CGPoint(x: x(i), y: y(up(i)))) }
            for i in (0..<n).reversed() { p.addLine(to: CGPoint(x: x(i), y: y(below(i)))) }
            p.closeSubpath()
        case .bars:
            for i in 0..<n where up(i) > 0 {
                let h = r.maxY - y(up(i))
                p.addRect(CGRect(x: x(i) - Self.barWidth, y: r.maxY - h, width: Self.barWidth, height: h))
            }
        }
        return p
    }
}

struct MeterBar: View {
    let fraction: Double
    let colour: Color
    /// The share of the bar shown, for the page's intro (1: all of it).
    var reveal = 1.0

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height, w = geo.size.width * min(max(fraction, 0), 1) * reveal
            Capsule().fill(IsletInk.faint)
                .overlay(alignment: .leading) {
                    // Never narrower than it is tall, slid back under the track's rounded end instead: a small load
                    // shows as a sliver of the bar's round end, not a squashed oval.
                    Capsule().fill(colour).frame(width: max(w, h)).offset(x: min(w - h, 0))
                        .opacity(w > 0 ? 1 : 0)
                }
                .clipShape(Capsule())
        }
        .frame(height: 5)
        .readingMotion(fraction)
    }
}

private struct VBar: View {
    let fraction: Double
    let colour: Color

    var body: some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(IsletInk.faint)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(colour).frame(height: geo.size.height * min(max(fraction, 0), 1))
                }
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        }
        .readingMotion(fraction)
    }
}

struct ProcessList: View {
    let groups: [ProcessGroup]
    let empty: String
    let format: (Double) -> String
    /// How much more a row must use to pass the one above it (`ProcessOrder`).
    let gap: Double
    /// Hovering a row offers to quit it (the CPU and Memory pages).
    var stoppable = false

    /// Every row the same height and room for all five, so a row with a second line or a sixth app never changes
    /// the page's height (which moved the whole panel).
    static let rows = 5
    static let rowHeight: CGFloat = 30
    static let spacing: CGFloat = 4

    /// The order shown last, so rows only change places for a clear difference (`ProcessOrder`).
    @State private var order: [String] = []

    var body: some View {
        let ranked = ProcessOrder.steady(groups, after: order, gap: gap)
        Group {
            if groups.isEmpty {
                Text(empty).font(.system(size: 12)).foregroundStyle(IsletInk.tertiary)
            } else {
                VStack(spacing: Self.spacing) {
                    ForEach(ranked.prefix(Self.rows)) { g in
                        ProcessRow(group: g, value: format(g.value), stoppable: stoppable && ProcessStopper.canStop(g))
                            .frame(height: Self.rowHeight)
                            .transition(.opacity)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: CGFloat(Self.rows) * Self.rowHeight + CGFloat(Self.rows - 1) * Self.spacing, alignment: .top)
        .onChange(of: ranked.map(\.id), initial: true) { _, ids in order = ids }
    }
}

/// Keeps the "Using the most" lists steady: two apps using about the same swapped places on nearly every reading,
/// and the rows kept sliding past each other. A row now only passes the one above it when it uses clearly more.
enum ProcessOrder {
    /// `previous`: the ids in the order last shown. `gap`: how much more, besides a tenth more, a row needs to pass
    /// the one above (in the list's own unit).
    static func steady(_ groups: [ProcessGroup], after previous: [String], gap: Double) -> [ProcessGroup] {
        let rank = Dictionary(previous.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        // The last order first, newcomers after it, biggest first.
        var list = groups.sorted { a, b in
            switch (rank[a.id], rank[b.id]) {
            case let (x?, y?): x < y
            case (.some, nil): true
            case (nil, .some): false
            case (nil, nil): a.value > b.value
            }
        }
        // Then each row moves up past every row it clearly beats.
        for i in list.indices.dropFirst() {
            var j = i
            while j > 0, list[j].value > list[j - 1].value * 1.1 + gap {
                list.swapAt(j, j - 1)
                j -= 1
            }
        }
        return list
    }
}

private struct ProcessRow: View {
    let group: ProcessGroup
    let value: String
    let stoppable: Bool
    private let stopper = ProcessStopper.shared
    @State private var hovering = false

    var body: some View {
        let g = group
        let state = stopper.state(g)
        HStack(spacing: 8) {
            ProcessIcon(group: g).frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 0) {
                Text(g.name).font(.system(size: 13)).foregroundStyle(IsletInk.primary).lineLimit(1)
                if let detail = g.detail {
                    Text(detail).font(.system(size: 10)).foregroundStyle(IsletInk.tertiary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            switch state {
            case .quitting:
                Text("Quitting…").font(.system(size: 12)).foregroundStyle(IsletInk.tertiary)
                    .transition(.opacity)
            case .stubborn:
                Button { stopper.forceQuit(g) } label: {
                    Text("Force Quit").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 9).frame(height: 20)
                        .background(Capsule().fill(Color.isletRed))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("\(g.name) didn't quit. Force Quit loses anything unsaved.")
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            case nil:
                if stoppable && hovering {
                    Button { stopper.quit(g) } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 14))
                            .foregroundStyle(IsletInk.secondary)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Quit \(g.name)")
                    .accessibilityLabel("Quit \(g.name)")
                    .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
                Text(value).font(.system(size: 13)).monospacedDigit().foregroundStyle(IsletInk.primary)
            }
        }
        .contentShape(Rectangle())
        .onHover { over in withAnimation(.easeOut(duration: 0.15)) { hovering = over } }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: state)
        .help(g.members.count > 1 ? g.members.joined(separator: ", ") : g.detail ?? g.members.first ?? g.name)
    }
}

private struct ProcessIcon: View {
    let group: ProcessGroup
    var body: some View { icon(group) }

    @ViewBuilder private func icon(_ g: ProcessGroup) -> some View {
        if let app = g.appPath {
            Image(nsImage: ProcessNames.icon(app)).resizable().interpolation(.high)
        } else {
            // macOS's own processes and anything else without an app.
            RoundedRectangle(cornerRadius: 4, style: .continuous).fill(IsletInk.faint)
                .overlay(Image(systemName: g.detail != nil ? "gearshape.fill" : "terminal.fill")
                    .font(.system(size: 9)).foregroundStyle(IsletInk.secondary))
                .padding(1)
        }
    }
}

struct Footer: View {
    var body: some View {
        HStack {
            Text("Updated every \(MacStatsSettings.intervalSeconds) s").font(.system(size: 11)).foregroundStyle(IsletInk.tertiary)
            Spacer()
            Pill(title: "Activity Monitor…", chevron: false) {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"),
                                                   configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }
}

struct Pill: View {
    let title: String
    let chevron: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 11, weight: .semibold))
                if chevron { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)) }
            }
            .foregroundStyle(IsletInk.primary)
            .padding(.horizontal, 10).frame(height: 22)
            .background(IsletCard(shape: Capsule()))
            .contentShape(Capsule())
        }
        .buttonStyle(StatsPressStyle(shape: Capsule()))
    }
}

struct Rule: View {
    var body: some View { Rectangle().fill(IsletInk.rule).frame(height: 1).padding(.vertical, 12) }
}

struct StatsSectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 13)).foregroundStyle(IsletInk.secondary).padding(.bottom, 8) }
}

struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        // No text-change transition: the digits' blur effect, on four captions every reading, kept the overview at about
        // 45% of a core (1.7.1).
        Text(text).font(.system(size: 11)).foregroundStyle(IsletInk.tertiary).fixedSize(horizontal: false, vertical: true)
    }
}

struct StatRow: View {
    let label: String
    let value: String
    var colour: Color?
    /// What `value` shows, when it's one number, so its digits roll the right way.
    var number: Double?
    init(_ label: String, _ value: String, colour: Color? = nil, number: Double? = nil) {
        self.label = label
        self.value = value
        self.colour = colour
        self.number = number
    }

    var body: some View {
        HStack {
            Text(label).foregroundStyle(IsletInk.secondary)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().lineLimit(1)
                .foregroundStyle(colour.map { AnyShapeStyle($0) } ?? AnyShapeStyle(IsletInk.primary))
        }
        .font(.system(size: 13))
    }
}

private struct KeyRow: View {
    let label: String
    let value: String
    let key: Color?
    let number: Double
    init(_ label: String, _ value: String, _ key: Color?, number: Double) {
        self.label = label
        self.value = value
        self.key = key
        self.number = number
    }

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(key ?? .clear).frame(width: 8, height: 8)
            Text(label).foregroundStyle(IsletInk.secondary)
            Spacer(minLength: 12)
            Text(value).monospacedDigit().foregroundStyle(IsletInk.primary)
        }
        .font(.system(size: 13))
    }
}

private struct Legend: View {
    let name: String
    let colour: Color
    var body: some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(colour).frame(width: 7, height: 7)
            Text(name).font(.system(size: 10)).foregroundStyle(IsletInk.secondary).fixedSize()
        }
        .padding(.leading, 6)
    }
}

// MARK: - Charts

/// The history in 5-second slots (120 over the 10 minutes), averaged: at one reading a second the charts would
/// otherwise redraw 600 marks a series every second while the panel is open.
enum ChartHistory {
    static let slot: TimeInterval = 5

    static func buckets(_ history: [MacStatsPoint]) -> [MacStatsPoint] {
        var out: [MacStatsPoint] = []
        var run: [MacStatsPoint] = []
        func flush() {
            guard var p = run.first else { return }
            let n = Double(run.count)
            p.date = Date(timeIntervalSinceReferenceDate: (run[0].date.timeIntervalSinceReferenceDate / slot).rounded(.down) * slot)
            p.efficiency = run.map(\.efficiency).reduce(0, +) / n
            p.performance = run.map(\.performance).reduce(0, +) / n
            p.user = run.map(\.user).reduce(0, +) / n
            p.system = run.map(\.system).reduce(0, +) / n
            p.gpu = run.map(\.gpu).reduce(0, +) / n
            p.memoryFraction = run.map(\.memoryFraction).reduce(0, +) / n
            p.memoryPressure = run.last!.memoryPressure
            p.down = run.map(\.down).reduce(0, +) / n
            p.up = run.map(\.up).reduce(0, +) / n
            let watts = run.compactMap(\.watts)
            p.watts = watts.isEmpty ? nil : watts.reduce(0, +) / Double(watts.count)
            out.append(p)
            run = []
        }
        for p in history {
            if let first = run.first,
               (p.date.timeIntervalSinceReferenceDate / slot).rounded(.down) != (first.date.timeIntervalSinceReferenceDate / slot).rounded(.down) {
                flush()
            }
            run.append(p)
        }
        flush()
        return out
    }
}

// MARK: - Motion

/// The panel's motion (DESIGN.md "Mac Stats (1.7)", Motion): the battery stats' spring for each reading.
enum MacStatsMotion {
    /// 0.45 s, not 0.7 (1.7.1): every frame of an animation redraws the panel's layers on the CPU, so a shorter spring
    /// took the CPU page from about 50% of a core to about 30% (measured with the panel open, 2 s readings).
    /// 0.45 s, not 0.7 (1.7.1). Every frame of an animation redraws the panel's layers on the CPU, so the time spent
    /// animating is what the panel costs: measured with the CPU page open and 2 s readings, 0.7 s with rolling digits
    /// used about 50% of a core, this about 25%, and no animation at all about 4%.
    static let lively = Animation.spring(response: 0.45, dampingFraction: 0.9)
    /// Set by the panel (`MacStatsView`) once the pointer has been still over it for a while: the readings then just
    /// step (1.7.1). An open panel redraws on the CPU every animation frame, so a panel that's only being looked at
    /// stops animating and costs about as little as a closed one.
    @MainActor static var calm = false
    @MainActor static var lastActive = Date()
    /// Seconds without the pointer moving over the panel before it goes calm.
    static let calmAfter: TimeInterval = 3
    @MainActor static var reading: Animation { calm ? .linear(duration: 0.01) : lively }
    /// A page fading in: the same curve and length as the panel easing to its size (`MenuBarPanel.settle`).
    static let settle = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.28)
}

struct ReadingMotion<Value: Equatable>: ViewModifier {
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : MacStatsMotion.reading, value: value)
    }
}

extension View {
    /// Eases to each reading on the panel's spring; not with Reduce Motion.
    func readingMotion<Value: Equatable>(_ value: Value) -> some View { modifier(ReadingMotion(value: value)) }
}

/// The tiles', pills' and back button's feedback: a faint veil while the pointer is over it, a little press.
struct StatsPressStyle<S: Shape>: ButtonStyle {
    let shape: S
    /// Whether a press shrinks it a little (not the mode switch's segments, which sit in a track).
    var scales = true

    func makeBody(configuration: Configuration) -> some View {
        StatsPressBody(configuration: configuration, shape: shape, scales: scales)
    }
}

struct StatsPressBody<S: Shape>: View {
    let configuration: ButtonStyleConfiguration
    let shape: S
    let scales: Bool
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pressed = configuration.isPressed
        configuration.label
            .overlay {
                shape.fill(IsletInk.primary.opacity(pressed ? 0.1 : hovering && enabled ? 0.05 : 0))
                    .allowsHitTesting(false)
            }
            .scaleEffect(pressed && scales && !reduceMotion ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.75), value: pressed)
            .onHover { over in withAnimation(.easeOut(duration: 0.15)) { hovering = over } }
    }
}

// MARK: - Colours and wording

enum MacStatsColour {
    // Read each time: the colours can be changed in Settings.
    static var efficiency: Color { Color(nsColor: MacStatsMenuBar.colour(.efficiency)) }
    static var performance: Color { Color(nsColor: MacStatsMenuBar.colour(.performance)) }
    static var gpu: Color { Color(nsColor: MacStatsMenuBar.colour(.gpu)) }
    static var memory: Color { Color(nsColor: MacStatsMenuBar.colour(.memory)) }

    /// Yellow or red, or nil for the usual colour; nothing while "Warn in yellow and red" is off.
    static func level(_ level: StatLevel) -> Color? {
        guard MacStatsSettings.on(MacStatsSettings.warnings) else { return nil }
        return MacStatsMenuBar.colour(level).map { Color(nsColor: $0) }
    }

    /// `level(_:)` for one stat: nothing where that stat's own warning switch is off.
    static func level(_ level: StatLevel, for part: MacStatsSettings.WarnPart) -> Color? {
        guard MacStatsSettings.warns(part) else { return nil }
        return MacStatsMenuBar.colour(level).map { Color(nsColor: $0) }
    }
}

enum MacStatsFormat {
    static func percent(_ x: Double?) -> String { x.map { "\(Int(($0 * 100).rounded()))%" } ?? "–" }

    /// A process's share of a core or the GPU: "59.5%".
    static func share(_ x: Double) -> String { String(format: "%.1f%%", x * 100) }

    static func number(_ x: Double) -> String { String(format: "%.1f", x) }

    static func watts(_ w: Double?) -> String { w.map { String(format: "%.1f W", $0) } ?? "–" }

    static func gigabytes(_ bytes: UInt64, decimals: Int = 1) -> String {
        String(format: "%.\(decimals)f GB", Double(bytes) / 1_073_741_824)
    }

    static func megabytes(_ bytes: UInt64) -> String { "\(Int((Double(bytes) / 1_048_576).rounded())) MB" }

    /// "679 MB", or "1.86 GB" from a gigabyte up.
    static func megabytesOrGigabytes(_ bytes: Double) -> String {
        bytes >= 1_073_741_824 ? String(format: "%.2f GB", bytes / 1_073_741_824) : "\(Int((bytes / 1_048_576).rounded())) MB"
    }

    static func rpm(_ rpm: Double) -> String {
        rpm < 1 ? "Off" : "\(Int(rpm.rounded()).formatted(.number.grouping(.automatic))) rpm"
    }

    /// "2,317 to 7,826 rpm": what the fans can do, from the slowest one's minimum to the fastest one's maximum.
    static func fanRange(_ fans: [FanSample]) -> String? {
        guard let low = fans.map(\.min).min(), let high = fans.map(\.max).max(), high > low, high > 0 else { return nil }
        return low > 0 ? "\(Int(low.rounded()).formatted()) to \(rpm(high))" : "Up to \(rpm(high))"
    }

    static func pressure(_ p: MemoryPressure) -> String {
        switch p {
        case .normal: "normal"
        case .warning: "high"
        case .critical: "critical"
        }
    }

    /// "Left" and "Right" for a MacBook Pro's two fans; numbered otherwise.
    static func fanName(_ i: Int, of count: Int) -> String {
        count == 2 ? (i == 0 ? "Left" : "Right") : count == 1 ? "Fan" : "Fan \(i + 1)"
    }

    /// Whole degrees, in the region's units (°F in the US).
    static func temperature(_ celsius: Double?) -> String {
        guard let celsius else { return "–" }
        return temperatureFormatter.string(from: Measurement(value: celsius, unit: UnitTemperature.celsius))
    }

    /// Made once: building one takes longer than formatting with it, and a page formats several every reading.
    private nonisolated(unsafe) static let temperatureFormatter: MeasurementFormatter = {
        let f = MeasurementFormatter()
        f.unitOptions = .naturalScale
        f.numberFormatter.maximumFractionDigits = 0
        return f
    }()

    /// Whether temperatures show in Fahrenheit: the formatter follows the Mac's own Temperature setting.
    static var fahrenheit: Bool { temperature(0).contains("F") }

    static func temperatures(_ average: Double?, hottest: Double?) -> String {
        guard average != nil else { return "–" }
        return temperature(average) + (hottest.map { " · hottest \(temperature($0))" } ?? "")
    }

    /// "Up 6 days, 10 hr".
    static func uptime(now: Date = Date()) -> String? {
        guard let boot = MacStats.bootDate else { return nil }
        let f = now.timeIntervalSince(boot) >= 86_400 ? uptimeDays : uptimeHours
        return f.string(from: boot, to: now).map { "Up \($0)" }
    }

    private nonisolated(unsafe) static let uptimeDays = uptimeFormatter([.day, .hour])
    private nonisolated(unsafe) static let uptimeHours = uptimeFormatter([.hour, .minute])
    private static func uptimeFormatter(_ units: NSCalendar.Unit) -> DateComponentsFormatter {
        let f = DateComponentsFormatter()
        f.allowedUnits = units
        f.unitsStyle = .short
        f.maximumUnitCount = 2
        return f
    }
}
