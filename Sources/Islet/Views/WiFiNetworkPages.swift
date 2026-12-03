import SwiftUI

// A network's own page and the Known Networks page inside the Wi-Fi panel (2.0, thread "Bring Wi-Fi settings into the
// notch"; mock-up https://claude.ai/artifact/VtrZ7r2ReAmPcjZFugUjrf). What System Settings > Wi-Fi offers that macOS
// lets an app do: the details, Auto-Join, Renew Lease and Forget (the last three through the helper). Private Wi-Fi
// Address, Limit IP Address Tracking and switching Low Data Mode stay in Wi-Fi Settings (RESEARCH.md "Wi-Fi details").

/// `IslandStore.controlItem` for the Known Networks page (an SSID can't start with a NUL).
let wifiKnownNetworksItem = "\u{0}known"

/// One saved network: its details, Auto-Join, Renew Lease (the one the Mac is on) and Forget.
struct WiFiNetworkPage: View {
    let wifi: WiFiController
    let ssid: String
    var close: () -> Void
    @State private var details = WiFiDetails()
    @State private var confirming = false
    @State private var error: String?
    private var helper: WiFiHelper { .shared }

    private var connected: Bool { wifi.ssid == ssid }
    private var scanned: WiFiNetwork? { wifi.networks.first { $0.ssid == ssid } }

    var body: some View {
        Group {
            if confirming {
                DetailConfirmCard(title: "Forget “\(ssid)”?",
                                  message: "Your Mac won't join it again, and its saved password is removed from this Mac.",
                                  confirm: "Forget", busy: helper.busy == "forget:\(ssid)",
                                  cancel: { withAnimation(IsletSpring.snappy.animation) { confirming = false } },
                                  action: forget)
            } else {
                PanelScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        DetailHero(title: ssid, subtitle: subtitle) {
                            Image(systemName: icon, variableValue: Double(scanned?.bars ?? 3) / 3)
                        }
                        autoJoin
                        DetailFacts(facts: details.facts, columns: 2)
                        actions
                    }
                }
            }
        }
        .task(id: ssid) {
            helper.loadSaved()
            while !Task.isCancelled {
                details = connected ? .connected(lowData: wifi.lowData) : .nearby(ssid)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var icon: String {
        (scanned?.hotspot ?? WiFiController.looksLikeHotspot(ssid)) || (connected && wifi.hotspot) ? "personalhotspot" : "wifi"
    }

    private var subtitle: String {
        if connected { return ["Connected", details.summary].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
        if scanned != nil { return ["Saved · in range", details.summary].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
        if let last = helper.saved?[ssid]?.lastJoined { return "Saved · last joined \(last.formatted(.relative(presentation: .named)))" }
        return "Saved · not in range"
    }

    /// Auto-Join through the helper; without it, why it's missing and the way to allow it.
    @ViewBuilder private var autoJoin: some View {
        if !helper.available {
            HStack(spacing: 8) {
                Text("Auto-Join and Forget need Dynamic Peninsula's helper.").font(IsletFont.caption)
                    .foregroundStyle(IsletColor.secondary).lineLimit(2)
                Spacer(minLength: 6)
                DetailPill(title: "Allow…") { helper.install() }
            }
            .padding(.horizontal, 8)
        } else if let saved = helper.saved?[ssid] {
            DetailSwitchCard(title: "Auto-Join", subtitle: "Join this network on its own when it's in range",
                             isOn: Binding(get: { saved.autoJoin }, set: { on in
                                 Task { error = await helper.setAutoJoin(ssid, on) }
                             }))
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if connected {
                DetailPill(title: helper.busy == "renew" ? "Renewing…" : "Renew Lease") {
                    guard let iface = wifi.interfaceName else { return }
                    Task { error = await helper.renewLease(iface) }
                }
                .disabled(!helper.available || helper.busy != nil)
            }
            if let error { Text(error).font(IsletFont.caption).foregroundStyle(IsletColor.redText).lineLimit(1) }
            Spacer(minLength: 6)
            DetailPill(title: "Forget This Network…", role: .destructiveTinted) {
                error = nil
                withAnimation(IsletSpring.snappy.animation) { confirming = true }
            }
            .disabled(!helper.available)
        }
        .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 6)
    }

    private func forget() {
        guard let iface = wifi.interfaceName else { return }
        Task {
            if let e = await helper.forget(ssid, interface: iface) {
                error = e
                withAnimation(IsletSpring.snappy.animation) { confirming = false }
            } else {
                wifi.forgotten(ssid)
                close()
            }
        }
    }
}

/// Every network macOS has saved, with its Auto-Join switch; ⓘ (or a click) opens its page.
struct KnownNetworksPage: View {
    let wifi: WiFiController
    var open: (String) -> Void
    @State private var names: [String] = []
    private var helper: WiFiHelper { .shared }

    var body: some View {
        PanelScrollView {
            VStack(spacing: 2) {
                SectionLabel(text: names.isEmpty ? "KNOWN NETWORKS" : "KNOWN NETWORKS · \(names.count)")
                if names.isEmpty {
                    Text(wifi.locationAllowed ? "No saved networks." : "Network names need Location access.")
                        .font(.system(size: 12)).foregroundStyle(IsletColor.secondary).frame(maxWidth: .infinity).padding(.top, 20)
                }
                ForEach(names, id: \.self) { n in
                    let inRange = wifi.networks.contains { $0.ssid == n }
                    DetailRow(title: n, selected: wifi.ssid == n, info: { open(n) }, action: { open(n) }) {
                        Image(systemName: WiFiController.looksLikeHotspot(n) ? "personalhotspot" : "wifi")
                    } trailing: {
                        HStack(spacing: 8) {
                            if wifi.ssid == n { Text("Connected") } else if inRange { Text("In range") }
                            if let saved = helper.saved?[n] {
                                Toggle("", isOn: Binding(get: { saved.autoJoin }, set: { on in
                                    Task { _ = await helper.setAutoJoin(n, on) }
                                }))
                                .labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(IsletColor.green)
                                .help("Auto-Join")
                            }
                        }
                        .font(.system(size: 10)).foregroundStyle(IsletColor.tertiary)
                    }
                }
            }
        }
        .task {
            names = wifi.savedNetworks()
            helper.loadSaved()
        }
    }
}
