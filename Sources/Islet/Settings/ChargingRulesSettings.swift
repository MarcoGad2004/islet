import SwiftUI

/// Settings > Battery's Charging rules (2.0; mock-up https://claude.ai/artifact/7591fTa4hsz6qHhzPa3rPh): the switch,
/// then Overnight, Home and Away, each with its own limit. The limits are the ones macOS offers (80 to 100%).
struct ChargingRulesSections: View {
    let rules: ChargingRules

    var body: some View {
        Section {
            Toggle(isOn: bind(\.enabled)) {
                SettingsLabel("Charging rules", rules.supported
                    ? "Changes your Mac's charge limit to suit where you are and when. The first rule that fits wins. Your usual limit\(usualText) comes back when rules are off or Dynamic Peninsula quits."
                    : "This Mac doesn't have a charge limit macOS can change.")
            }
            .disabled(!rules.supported)
        } header: { Text("Charging Rules") }

        if rules.config.enabled && rules.supported {
            Section {
                Toggle("Overnight", isOn: bind(\.overnightOn))
                if rules.config.overnightOn {
                    DatePicker("Starts", selection: time(\.overnightStart), displayedComponents: .hourAndMinute)
                    DatePicker("Full by", selection: time(\.overnightFullBy), displayedComponents: .hourAndMinute)
                    limitPicker("Hold at", \.overnightHold, full: false)
                }
            } header: { Text("Overnight") } footer: {
                Text("Holds the battery lower through the night, then charges the rest so it's full when you get up. If the Mac is asleep then, it finishes when it wakes.")
            }

            Section {
                Toggle("Home", isOn: bind(\.homeOn))
                if rules.config.homeOn {
                    ForEach(rules.config.homeNetworks, id: \.self) { name in
                        LabeledContent {
                            Button("Remove") { rules.update { $0.homeNetworks.removeAll { $0 == name } } }
                        } label: {
                            Label(name, systemImage: "wifi")
                        }
                    }
                    Menu("Add Wi-Fi Network") {
                        let known = rules.knownNetworks.filter { !rules.config.homeNetworks.contains($0) }
                        if known.isEmpty { Text("No other networks this Mac knows") }
                        ForEach(known, id: \.self) { name in
                            Button(name) { rules.update { $0.homeNetworks.append(name) } }
                        }
                    }
                    LabeledContent {
                        HStack {
                            if rules.config.homePlace != nil {
                                Button("Clear") { rules.update { $0.homePlace = nil } }
                            }
                            Button(rules.config.homePlace == nil ? "Set to Where I Am" : "Move Here") { rules.setHomeHere() }
                        }
                    } label: {
                        SettingsLabel("Home spot", rules.config.homePlace == nil
                            ? "Optional. Home also counts within about 200 m of here, on any network or none."
                            : "Set. Home also counts within about 200 m of it.")
                    }
                    limitPicker(rules.config.weekendDifferent ? "Monday to Friday" : "Limit", \.homeLimit, full: true)
                    Toggle(isOn: bind(\.weekendDifferent)) {
                        SettingsLabel("Different limit on weekends", "More charge for days on the go, less for days at home.")
                    }
                    if rules.config.weekendDifferent {
                        limitPicker("Saturday and Sunday", \.weekendLimit, full: true)
                    }
                }
            } header: { Text("Home") } footer: {
                if rules.config.homeOn && rules.config.homeNetworks.isEmpty && rules.config.homePlace == nil {
                    Text("Add a network or set the home spot, or Home never applies.")
                }
            }

            Section {
                Toggle(isOn: bind(\.awayOn)) {
                    SettingsLabel("Away", "Anywhere that isn't home.")
                }
                if rules.config.awayOn { limitPicker("Limit", \.awayLimit, full: true) }
            } header: { Text("Away") }

            Section {
                Toggle("Show in the notch when a rule starts holding", isOn: bind(\.notify))
            }
        }
    }

    private var usualText: String {
        guard let u = rules.usualLimit else { return "" }
        return u >= 100 ? " (none)" : " (\(u)%)"
    }

    private func bind<T>(_ key: WritableKeyPath<ChargingRulesConfig, T>) -> Binding<T> {
        Binding(get: { rules.config[keyPath: key] }, set: { v in rules.update { $0[keyPath: key] = v } })
    }

    /// Minutes after midnight as a time of day.
    private func time(_ key: WritableKeyPath<ChargingRulesConfig, Int>) -> Binding<Date> {
        Binding(get: {
            Calendar.current.date(byAdding: .minute, value: rules.config[keyPath: key], to: Calendar.current.startOfDay(for: Date())) ?? Date()
        }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            rules.update { $0[keyPath: key] = (c.hour ?? 0) * 60 + (c.minute ?? 0) }
        })
    }

    /// One of the limits macOS offers; 100% (no limit) only where `full`.
    private func limitPicker(_ title: String, _ key: WritableKeyPath<ChargingRulesConfig, Int>, full: Bool) -> some View {
        Picker(title, selection: bind(key)) {
            ForEach(rules.offered.filter { full || $0 < 100 }, id: \.self) { l in
                Text(l >= 100 ? "100% (no limit)" : "\(l)%").tag(l)
            }
        }
    }
}
