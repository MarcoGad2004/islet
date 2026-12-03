import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The fan options added on 2026-12-03 (owner; mock-ups https://claude.ai/artifact/7xJhgL1DESSwtU7DQ6Wsfh): Auto's
// rules, Get ahead of heat and Keep cool (inside Cool and Chill), quiet hours, and how loud the fans are.

/// Auto: the rules, and what they chose now.
struct FanAutoSection: View {
    let profiles = FanProfiles.shared

    var body: some View {
        let r = profiles.autoRules
        VStack(alignment: .leading, spacing: 8) {
            Caption("Picks the profile for what the Mac is doing. The first rule that fits wins.")
            VStack(spacing: 0) {
                rule(icon: "macwindow", title: appsTitle(r.apps), detail: "Apps you pick", choice: r.appsChoice) { c in
                    var n = r; n.appsChoice = c; profiles.setAutoRules(n)
                } extra: { appsMenu(r) }
                divider
                rule(icon: "powerplug.fill", title: "On the power adapter", detail: "Charging or full", choice: r.adapter) { c in
                    var n = r; n.adapter = c; profiles.setAutoRules(n)
                }
                divider
                rule(icon: "battery.75percent", title: "On battery", detail: "Lap or on the go", choice: r.battery) { c in
                    var n = r; n.battery = c; profiles.setAutoRules(n)
                }
                divider
                rule(icon: "desktopcomputer", title: "Otherwise", detail: "A Mac without a battery", choice: r.otherwise) { c in
                    var n = r; n.otherwise = c; profiles.setAutoRules(n)
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(IsletInk.faint))
            if let applied = profiles.applied {
                VStack(spacing: 5) {
                    StatRow("Now", applied.title)
                    if let why = profiles.appliedReason { StatRow("Because", why) }
                    if let next = profiles.pending?.choice, next != applied {
                        StatRow("Next", "\(next.title) in a few seconds")
                    }
                }
                .padding(.top, 4)
            }
            Caption("Waits about 30 seconds before switching, so plugging in for a moment or opening an app briefly doesn't flip it back and forth.")
        }
        .padding(.top, 10)
    }

    private var divider: some View { Rectangle().fill(IsletInk.rule).frame(height: 1).padding(.leading, 40) }

    private func appsTitle(_ apps: [String]) -> String {
        let names = apps.map(FanSituations.appName)
        switch names.count {
        case 0: return "No apps yet"
        case 1...3: return names.joined(separator: ", ") + " open"
        default: return names.prefix(2).joined(separator: ", ") + " and \(names.count - 2) more open"
        }
    }

    private func rule(icon: String, title: String, detail: String, choice: FanSituations.Choice,
                      set: @escaping (FanSituations.Choice) -> Void) -> some View {
        rule(icon: icon, title: title, detail: detail, choice: choice, set: set) { EmptyView() }
    }

    private func rule<Extra: View>(icon: String, title: String, detail: String, choice: FanSituations.Choice,
                                   set: @escaping (FanSituations.Choice) -> Void,
                                   @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(IsletInk.primary)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(IsletInk.faint))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(IsletInk.primary).lineLimit(1)
                HStack(spacing: 6) {
                    Text(detail).font(.system(size: 11)).foregroundStyle(IsletInk.secondary)
                    extra()
                }
            }
            Spacer(minLength: 6)
            Menu {
                ForEach(FanSituations.Choice.allCases, id: \.self) { c in
                    Button(c.title) { set(c) }
                }
            } label: {
                Text(choice.title).font(.system(size: 12, weight: .semibold))
            }
            .menuStyle(.borderlessButton).fixedSize()
        }
        .padding(.horizontal, 9).padding(.vertical, 8)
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

/// Cool and Chill's options: Get ahead of heat, and what to keep cool.
struct FanCoolOptions: View {
    let profiles = FanProfiles.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FanOptionToggle(icon: "bolt.fill", tint: Color(hex: 0x64D2FF), title: "Get ahead of heat",
                            isOn: Binding(get: { profiles.preCool }, set: { profiles.setPreCool($0) }),
                            caption: "When the chip stays busy, the fans start rising right away instead of waiting for the heat to arrive a few seconds later.")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Keep cool").font(.system(size: 13)).foregroundStyle(IsletInk.primary)
                    Spacer()
                    Picker("Keep cool", selection: Binding(get: { profiles.comfort }, set: { profiles.setComfort($0) })) {
                        Text("The chip").tag(false)
                        Text("The case").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                }
                Caption(profiles.comfort
                        ? "Steers by the case near the palm rests, so the Mac stays pleasant to touch. The chip can run warmer while the case is cool, and still gets the fans if it nears its limits."
                        : "Steers by the chip's hot spots, the battery and the SSD: the coolest chip, even when the case already feels fine.")
            }
        }
    }
}

/// Quiet hours: on top of any profile.
struct FanQuietHours: View {
    let profiles = FanProfiles.shared
    let range: ClosedRange<Double>
    @State private var dragging: Double?

    var body: some View {
        let q = profiles.quietHours
        VStack(alignment: .leading, spacing: 8) {
            FanOptionToggle(icon: "moon.fill", tint: Color(hex: 0xBF5AF2), title: "Quiet hours",
                            isOn: Binding(get: { q.on }, set: { on in var n = q; n.on = on; profiles.setQuietHours(n) }),
                            caption: "At set times the fans stay under a speed you choose, whatever the profile. For late nights, meetings and recordings.")
            if q.on {
                VStack(spacing: 8) {
                    timeRow("From", minute: q.from) { m in var n = q; n.from = m; profiles.setQuietHours(n) }
                    timeRow("To", minute: q.to) { m in var n = q; n.to = m; profiles.setQuietHours(n) }
                    HStack {
                        Text("Also while the mic or camera is on").font(.system(size: 13)).foregroundStyle(IsletInk.primary)
                        Spacer()
                        Toggle("Also while the mic or camera is on",
                               isOn: Binding(get: { q.micOrCamera }, set: { on in var n = q; n.micOrCamera = on; profiles.setQuietHours(n) }))
                            .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                    }
                    let cap = dragging ?? min(max(q.cap, range.lowerBound), range.upperBound)
                    StatRow("Fans no faster than", MacStatsFormat.rpm(cap))
                    Slider(value: Binding(get: { cap }, set: { dragging = ($0 / 100).rounded() * 100 }), in: range) { editing in
                        if !editing, let d = dragging { var n = q; n.cap = d; profiles.setQuietHours(n); dragging = nil }
                    }
                    .controlSize(.small)
                    if let noise = MacStatsFormat.noise(rpm: cap, min: range.lowerBound) {
                        Caption("About \(noise.db) dB at most: \(noise.word.lowercased()).").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    StatRow("Now", profiles.quietNow ? (FanControl.shared.capped ? "Holding the fans down" : "Quiet hours") : "Not in quiet hours")
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "checkmark.shield").font(.system(size: 11)).foregroundStyle(IsletInk.secondary)
                        Caption("The limit lifts if the CPU reaches \(MacStatsFormat.temperature(FanHelperInfo.handBackCelsius)), so the Mac never overheats.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: q.on)
    }

    private func timeRow(_ label: String, minute: Int, set: @escaping (Int) -> Void) -> some View {
        HStack {
            Text(label).font(.system(size: 13)).foregroundStyle(IsletInk.primary)
            Spacer()
            Menu {
                ForEach(Array(stride(from: 0, to: 24 * 60, by: 30)), id: \.self) { m in
                    Button(Self.time(m)) { set(m) }
                }
            } label: {
                Text(Self.time(minute)).font(.system(size: 13)).monospacedDigit()
            }
            .menuStyle(.borderlessButton).fixedSize()
        }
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

/// How loud the fans are, estimated from their speed.
struct FanNoiseRow: View {
    let profiles = FanProfiles.shared
    let rpm: Double
    let min: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let n = MacStatsFormat.noise(rpm: rpm, min: min) {
                HStack {
                    Text("How loud").foregroundStyle(IsletInk.secondary)
                    Spacer(minLength: 12)
                    Text(n.db > 0 ? "About \(n.db) dB · " : "").foregroundStyle(IsletInk.primary).monospacedDigit()
                        + Text(n.word).foregroundStyle(n.colour).fontWeight(.semibold)
                }
                .font(.system(size: 13))
                HStack {
                    Caption("An estimate from the fans' speed, for a quiet room.")
                    Spacer()
                    Toggle("Show in menu bar", isOn: Binding(get: { profiles.noiseInMenuBar }, set: { profiles.setNoiseInMenuBar($0) }))
                        .toggleStyle(.checkbox).controlSize(.mini).font(.system(size: 11))
                }
            }
        }
    }
}

struct FanOptionToggle: View {
    let icon: String
    let tint: Color
    let title: String
    let isOn: Binding<Bool>
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
                Text(title).font(.system(size: 13)).foregroundStyle(IsletInk.primary)
                Spacer()
                Toggle(title, isOn: isOn).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            Caption(caption)
        }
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
