import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The fan options added on 2026-12-03 (owner; mock-ups https://claude.ai/artifact/7xJhgL1DESSwtU7DQ6Wsfh): Auto's
// rules, Get ahead of heat and Keep cool (inside Cool and Chill), quiet hours, and how loud the fans are.

/// Auto: what it chose and why, then its rules, one line each.
struct FanAutoSection: View {
    let profiles = FanProfiles.shared

    var body: some View {
        let r = profiles.autoRules
        VStack(spacing: 0) {
            FanRow(icon: "sparkles", tint: IsletInk.primary, title: "Now",
                   info: "Auto picks the profile for what the Mac is doing; the first rule that fits wins. It waits about 30 seconds before switching, so plugging in for a moment or opening an app briefly doesn't flip it back and forth. On the power adapter means charging or full; Otherwise is for a Mac without a battery.") {
                Text(nowText).font(.system(size: 12)).foregroundStyle(IsletInk.secondary).lineLimit(1).truncationMode(.head)
            }
            FanRowDivider()
            rule(icon: "macwindow", title: appsTitle(r.apps), help: "When one of the apps you pick is open.", choice: r.appsChoice) { c in
                var n = r; n.appsChoice = c; profiles.setAutoRules(n)
            } extra: { appsMenu(r) }
            FanRowDivider()
            rule(icon: "powerplug.fill", title: "On the power adapter", help: "Charging or full.", choice: r.adapter) { c in
                var n = r; n.adapter = c; profiles.setAutoRules(n)
            }
            FanRowDivider()
            rule(icon: "battery.75percent", title: "On battery", help: "On your lap or on the go.", choice: r.battery) { c in
                var n = r; n.battery = c; profiles.setAutoRules(n)
            }
            FanRowDivider()
            rule(icon: "desktopcomputer", title: "Otherwise", help: "A Mac without a battery.", choice: r.otherwise) { c in
                var n = r; n.otherwise = c; profiles.setAutoRules(n)
            }
        }
        .background(FanPlatter())
    }

    /// "Cool · On battery", or the next choice while it waits.
    private var nowText: String {
        guard let applied = profiles.applied else { return "Checking…" }
        if let next = profiles.pending?.choice, next != applied { return "\(applied.title), \(next.title) soon" }
        return applied.title + (profiles.appliedReason.map { " · " + $0 } ?? "")
    }

    private func appsTitle(_ apps: [String]) -> String {
        let names = apps.map(FanSituations.appName)
        switch names.count {
        case 0: return "No apps yet"
        case 1...2: return names.joined(separator: ", ") + " open"
        default: return names.prefix(1).joined() + " and \(names.count - 1) more open"
        }
    }

    private func rule(icon: String, title: String, help: String, choice: FanSituations.Choice,
                      set: @escaping (FanSituations.Choice) -> Void) -> some View {
        rule(icon: icon, title: title, help: help, choice: choice, set: set) { EmptyView() }
    }

    private func rule<Extra: View>(icon: String, title: String, help: String, choice: FanSituations.Choice,
                                   set: @escaping (FanSituations.Choice) -> Void,
                                   @ViewBuilder extra: () -> Extra) -> some View {
        let extra = extra()
        return FanRow(icon: icon, tint: IsletInk.secondary, title: title) {
            extra
            Menu {
                ForEach(FanSituations.Choice.allCases, id: \.self) { c in
                    Button(c.title) { set(c) }
                }
            } label: {
                Text(choice.title).font(.system(size: 12, weight: .semibold))
            }
            .menuStyle(.borderlessButton).fixedSize()
        }
    }

    private func appsMenu(_ r: FanSituations.Rules) -> some View {
        Menu {
            Button("Add an App…") { addApp(r) }
            if !r.apps.isEmpty {
                Divider()
                ForEach(r.apps, id: \.self) { id in
                    Button("Remove \(FanSituations.appName(id))") {
                        var n = r; n.apps.removeAll { $0 == id }; profiles.setAutoRules(n)
                    }
                }
            }
        } label: {
            Text("Edit").font(.system(size: 11, weight: .medium))
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func addApp(_ r: FanSituations.Rules) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        var n = r
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier, !n.apps.contains(id) { n.apps.append(id) }
        }
        profiles.setAutoRules(n)
    }
}

/// Cool and Chill's options, one line each: Get ahead of heat, what to keep cool, and High Power.
struct FanCoolOptions: View {
    let profiles = FanProfiles.shared
    let power = PowerModeController.shared

    var body: some View {
        VStack(spacing: 0) {
            FanRow(icon: "bolt.fill", tint: Color(hex: 0x64D2FF), title: "Get ahead of heat",
                   info: MacStats.shared.oneFan ? "When the chip stays busy, the fan starts rising right away instead of waiting for the heat to arrive a few seconds later." : "When the chip stays busy, the fans start rising right away instead of waiting for the heat to arrive a few seconds later.") {
                FanSwitch(title: "Get ahead of heat", isOn: Binding(get: { profiles.preCool }, set: { profiles.setPreCool($0) }))
            }
            FanRowDivider()
            FanRow(icon: "laptopcomputer", tint: IsletInk.primary, title: "Keep cool",
                   info: profiles.comfort
                       ? (MacStats.shared.oneFan ? "Case: steers by the case near the palm rests, so the Mac stays pleasant to touch. The chip can run warmer while the case is cool, and still gets the fan if it nears its limits." : "Case: steers by the case near the palm rests, so the Mac stays pleasant to touch. The chip can run warmer while the case is cool, and still gets the fans if it nears its limits.")
                       : "Chip: steers by the chip's hot spots, the battery and the SSD. The coolest chip, even when the case already feels fine.") {
                FanMiniSwitch(options: ["Chip", "Case"], selected: profiles.comfort ? 1 : 0, width: 100) { profiles.setComfort($0 == 1) }
            }
            if power.hasHighPower {
                FanRowDivider()
                FanRow(icon: "hare.fill", tint: Color(hex: 0xFF9F0A), title: "Also use High Power",
                       info: profiles.highPowerAdapterOnly
                           ? "On this Mac High Power only works on the power adapter. Off again when you leave Cool."
                           : (MacStats.shared.oneFan ? "Lets the chip run faster for longer, with the fan ready for it. Uses more battery. Off again when you leave Cool." : "Lets the chip run faster for longer, with the fans ready for it. Uses more battery. Off again when you leave Cool.")) {
                    if profiles.busy { ProgressView().controlSize(.mini) }
                    FanSwitch(title: "Also use High Power", isOn: Binding(get: { profiles.highPower }, set: { profiles.setHighPower($0) }))
                        .disabled(profiles.busy)
                }
            }
        }
        .background(FanPlatter())
    }
}

/// Fan limit, on top of any profile (owner, 2026-12-09; it was Quiet hours): Off, Always or On a schedule, and the
/// speed the fans stay under. One line with what it does now, opening to its settings.
struct FanQuietHours: View {
    let profiles = FanProfiles.shared
    let range: ClosedRange<Double>
    @State private var dragging: Double?
    /// Open or folded, as it was left.
    @AppStorage("fanQuietHoursOpen") private var open = false

    var body: some View {
        let q = profiles.quietHours
        VStack(spacing: 0) {
            Button { open.toggle() } label: {
                FanRow(icon: "gauge.with.dots.needle.33percent", tint: Color(hex: 0xBF5AF2), title: "Fan limit") {
                    Text(summary(q)).font(.system(size: 12)).foregroundStyle(IsletInk.secondary).monospacedDigit().lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(IsletInk.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(spacing: 0) {
                    FanRowDivider()
                    FanRow(title: "Limit", info: (MacStats.shared.oneFan
                            ? "The fan stays under a speed you choose, whatever the profile: all the time, or at set times. For long jobs overnight, meetings and recordings. The Mac runs warmer and can slow itself down to stay safe."
                            : "The fans stay under a speed you choose, whatever the profile: all the time, or at set times. For long jobs overnight, meetings and recordings. The Mac runs warmer and can slow itself down to stay safe.")) {
                        FanMiniSwitch(options: ["Off", "Always", "Schedule"], selected: !q.on ? 0 : q.always == true ? 1 : 2, width: 170) { i in
                            var n = q; n.on = i != 0; n.always = i == 1; profiles.setQuietHours(n)
                        }
                    }
                    if q.on && q.always != true {
                        FanRowDivider()
                        FanRow(title: "Hours") {
                            timeMenu(q.from) { m in var n = q; n.from = m; profiles.setQuietHours(n) }
                            Text("to").font(.system(size: 12)).foregroundStyle(IsletInk.secondary)
                            timeMenu(q.to) { m in var n = q; n.to = m; profiles.setQuietHours(n) }
                        }
                        FanRowDivider()
                        FanRow(title: "Also with mic or camera") {
                            FanSwitch(title: "Also while the mic or camera is on",
                                      isOn: Binding(get: { q.micOrCamera }, set: { on in var n = q; n.micOrCamera = on; profiles.setQuietHours(n) }))
                        }
                    }
                    FanRowDivider()
                    let cap = dragging ?? min(max(q.cap, range.lowerBound), range.upperBound)
                    VStack(spacing: 2) {
                        FanRow(title: (MacStats.shared.oneFan ? "Fan no faster than" : "Fans no faster than"),
                               info: "The limit lifts if the CPU reaches \(MacStatsFormat.temperature(FanHelperInfo.handBackCelsius)), so the Mac never overheats.") {
                            Text(MacStatsFormat.rpm(cap) + (MacStatsFormat.noise(rpm: cap, min: range.lowerBound).map { " · \($0.word.lowercased())" } ?? ""))
                                .font(.system(size: 12)).monospacedDigit().foregroundStyle(IsletInk.primary)
                        }
                        Slider(value: Binding(get: { cap }, set: { dragging = ($0 / 100).rounded() * 100 }), in: range) { editing in
                            if !editing, let d = dragging { var n = q; n.cap = d; profiles.setQuietHours(n); dragging = nil }
                        }
                        .controlSize(.small)
                        .padding(EdgeInsets(top: 0, leading: 10, bottom: 8, trailing: 10))
                    }
                }
                .transition(.opacity)
            }
        }
        .background(FanPlatter())
        .animation(.easeInOut(duration: 0.2), value: open)
    }

    /// "Off", "Under 3,500 rpm", "10 PM – 8 AM", or "Holding the fans down".
    private func summary(_ q: FanSituations.QuietHours) -> String {
        guard q.on else { return "Off" }
        if profiles.quietNow && FanControl.shared.capped { return (MacStats.shared.oneFan ? "Holding the fan down" : "Holding the fans down") }
        if q.always == true { return "Under " + MacStatsFormat.rpm(min(max(q.cap, range.lowerBound), range.upperBound)) }
        return "\(Self.time(q.from)) – \(Self.time(q.to))" + (profiles.quietNow ? " · now" : "")
    }

    private func timeMenu(_ minute: Int, set: @escaping (Int) -> Void) -> some View {
        Menu {
            ForEach(Array(stride(from: 0, to: 24 * 60, by: 30)), id: \.self) { m in
                Button(Self.time(m)) { set(m) }
            }
        } label: {
            Text(Self.time(minute)).font(.system(size: 12)).monospacedDigit()
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    /// "10:00 PM", in the Mac's own time format.
    static func time(_ minute: Int) -> String {
        var c = DateComponents()
        c.hour = minute / 60
        c.minute = minute % 60
        let date = Calendar.current.date(from: c) ?? Date()
        return date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - Parts

/// One 30 pt line on a fan platter: icon, name, ⓘ, then its value or control at the end.
struct FanRow<Trailing: View>: View {
    let icon: String?
    let tint: AnyShapeStyle
    let title: String
    let info: String?
    let trailing: () -> Trailing

    init<S: ShapeStyle>(icon: String? = nil, tint: S = IsletInk.primary, title: String, info: String? = nil,
         @ViewBuilder trailing: @escaping () -> Trailing) {
        self.icon = icon
        self.tint = AnyShapeStyle(tint)
        self.title = title
        self.info = info
        self.trailing = trailing
    }

    /// The explanation, open under the row after a click on ⓘ (tooltips don't show in the notch's panels; owner,
    /// 2026-12-03).
    @State private var showInfo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint).frame(width: 14)
                }
                Text(title).font(.system(size: 12.5)).foregroundStyle(IsletInk.primary).lineLimit(1)
                if let info { FanInfo(text: info, open: $showInfo) }
                Spacer(minLength: 6)
                trailing()
            }
            .frame(minHeight: 30)
            if showInfo, let info {
                Caption(info)
                    .padding(.leading, icon == nil ? 0 : 22)
                    .padding(.bottom, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .animation(.easeInOut(duration: 0.2), value: showInfo)
    }
}

/// ⓘ: click to open or close the explanation (shown where `open` puts it).
struct FanInfo: View {
    let text: String
    @Binding var open: Bool

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: open ? "info.circle.fill" : "info.circle").font(.system(size: 10.5))
                .foregroundStyle(open ? IsletInk.secondary : IsletInk.tertiary)
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(open ? "Hide explanation" : "Explain")
        .accessibilityHint(text)
    }
}

struct FanRowDivider: View {
    var body: some View { Rectangle().fill(IsletInk.rule).frame(height: 1).padding(.leading, 32) }
}

/// The flat 12 pt platter the fan cards sit on (Stats glass style B).
struct FanPlatter: View {
    var body: some View { IsletCard(shape: RoundedRectangle(cornerRadius: IsletRadius.platter, style: .continuous)) }
}

struct FanSwitch: View {
    let title: String
    let isOn: Binding<Bool>
    var body: some View { Toggle(title, isOn: isOn).toggleStyle(.switch).controlSize(.mini).labelsHidden() }
}

/// A small two-way switch with the white knob: Cool | Chill, Chip | Case.
struct FanMiniSwitch: View {
    let options: [String]
    let selected: Int
    var width: CGFloat = 120
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, name in
                let on = i == selected
                Button { set(i) } label: {
                    Text(name).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(on ? IsletInk.onKnob : IsletInk.secondary)
                        .frame(maxWidth: .infinity).frame(height: 20)
                        .background { if on { IsletKnob(shape: Capsule()) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(StatsPressStyle(shape: Capsule(), scales: false))
            }
        }
        .padding(2)
        .background(Capsule().fill(IsletInk.faint))
        .frame(width: width)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: selected)
    }
}

extension MacStatsFormat {
    /// How loud fans at `rpm` sound, from their lowest speed `min` (about 18 dB, a whisper, on a MacBook Pro): fan
    /// noise rises about 50 log10 of the speed ratio. nil while the fans are off.
    static func noise(rpm: Double, min: Double) -> (db: Int, word: String, colour: Color)? {
        guard min > 0 else { return nil }
        guard rpm >= 1 else { return (0, "Silent", Color(hex: 0x30D158)) }
        let db = Int((18 + 50 * log10(Swift.max(rpm, min * 0.5) / min)).rounded())
        switch db {
        case ..<22: return (db, "Whisper", Color(hex: 0x30D158))
        case ..<30: return (db, "Soft hum", Color(hex: 0x64D2FF))
        case ..<38: return (db, "Audible", Color(hex: 0xFFD60A))
        default: return (db, "Loud", Color(hex: 0xFF9F0A))
        }
    }
}
