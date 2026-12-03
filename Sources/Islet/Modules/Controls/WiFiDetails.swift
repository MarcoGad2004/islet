import CoreWLAN
import Foundation
import SystemConfiguration

/// A network's details for its page in the Wi-Fi panel (2.0), as System Settings' Details shows them. All of it is
/// readable without admin rights: CoreWLAN for the radio, SystemConfiguration's live state for the addresses.
struct WiFiDetails: Equatable {
    var facts: [DetailFacts.Fact] = []
    /// Shown as the hero's line: "Wi-Fi 6E · 6 GHz".
    var summary: String?

    /// The network the Mac is on: addresses, router, DNS, the radio.
    static func connected(lowData: Bool) -> WiFiDetails {
        guard let i = CWWiFiClient.shared().interface(), let name = i.interfaceName else { return WiFiDetails() }
        let net = SCState(interface: name)
        let ch = i.wlanChannel()
        let standard = Self.standard(i.activePHYMode(), band: ch?.channelBand)
        var f: [DetailFacts.Fact] = []
        f.append(.init(label: "IP address", value: net.ipv4 ?? "—"))
        f.append(.init(label: "Router", value: net.router ?? "—"))
        f.append(.init(label: "Subnet mask", value: net.mask ?? ""))
        f.append(.init(label: "DNS", value: net.dns.prefix(2).joined(separator: ", ")))
        f.append(.init(label: "IPv6", value: net.ipv6 ?? ""))
        f.append(.init(label: "Wi-Fi address", value: Self.macAddress(i, bsdName: name)))
        f.append(.init(label: "Security", value: Self.security(i.security())))
        f.append(.init(label: "Channel", value: ch.map(Self.channel) ?? ""))
        f.append(.init(label: "Signal", value: "\(i.rssiValue()) dBm"))
        f.append(.init(label: "Noise", value: i.noiseMeasurement() == 0 ? "" : "\(i.noiseMeasurement()) dBm"))
        f.append(.init(label: "Link speed", value: i.transmitRate() > 0 ? "\(Int(i.transmitRate())) Mbps" : ""))
        f.append(.init(label: "Standard", value: standard.map { "\($0.name) · \($0.spec)" } ?? ""))
        if lowData { f.append(.init(label: "Low Data Mode", value: "On")) }
        let band = ch.flatMap { Self.band($0.channelBand) }
        return WiFiDetails(facts: f, summary: [standard?.name, band].compactMap { $0 }.joined(separator: " · "))
    }

    /// A saved network that's in range but not joined: what the last scan saw of it.
    static func nearby(_ ssid: String) -> WiFiDetails {
        guard let i = CWWiFiClient.shared().interface() else { return WiFiDetails() }
        let seen = (i.cachedScanResults() ?? []).filter { $0.ssid == ssid }.max { $0.rssiValue < $1.rssiValue }
        guard let n = seen else { return WiFiDetails() }
        var f: [DetailFacts.Fact] = []
        f.append(.init(label: "Security", value: Self.security(of: n)))
        f.append(.init(label: "Signal", value: "\(n.rssiValue) dBm"))
        f.append(.init(label: "Channel", value: n.wlanChannel.map(Self.channel) ?? ""))
        let band = n.wlanChannel.flatMap { Self.band($0.channelBand) }
        return WiFiDetails(facts: f, summary: band)
    }

    // MARK: Wording

    static func standard(_ mode: CWPHYMode, band: CWChannelBand?) -> (name: String, spec: String)? {
        switch mode.rawValue {
        case 7: return ("Wi-Fi 7", "802.11be")
        case 6: return (band == .band6GHz ? "Wi-Fi 6E" : "Wi-Fi 6", "802.11ax")
        case 5: return ("Wi-Fi 5", "802.11ac")
        case 4: return ("Wi-Fi 4", "802.11n")
        case 3: return ("802.11g", "802.11g")
        case 1: return ("802.11a", "802.11a")
        case 2: return ("802.11b", "802.11b")
        default: return nil
        }
    }

    static func band(_ b: CWChannelBand) -> String? {
        switch b {
        case .band2GHz: "2.4 GHz"
        case .band5GHz: "5 GHz"
        case .band6GHz: "6 GHz"
        default: nil
        }
    }

    static func channel(_ c: CWChannel) -> String {
        let width: String? = switch c.channelWidth {
        case .width20MHz: "20 MHz"
        case .width40MHz: "40 MHz"
        case .width80MHz: "80 MHz"
        case .width160MHz: "160 MHz"
        default: nil
        }
        return ["\(c.channelNumber)", band(c.channelBand), width].compactMap { $0 }.joined(separator: " · ")
    }

    static func security(_ s: CWSecurity) -> String {
        switch s {
        case .none: "None"
        case .WEP, .dynamicWEP: "WEP"
        case .wpaPersonal, .wpaPersonalMixed: "WPA Personal"
        case .wpa2Personal: "WPA2 Personal"
        case .personal: "WPA2/WPA3 Personal"
        case .wpa3Personal: "WPA3 Personal"
        case .wpa3Transition: "WPA2/WPA3 Personal"
        case .wpaEnterprise, .wpaEnterpriseMixed: "WPA Enterprise"
        case .wpa2Enterprise, .enterprise: "WPA2 Enterprise"
        case .wpa3Enterprise: "WPA3 Enterprise"
        case .OWE, .oweTransition: "Enhanced Open"
        default: "Unknown"
        }
    }

    /// A scanned network offers several kinds; the strongest one it supports names it.
    static func security(of n: CWNetwork) -> String {
        let order: [CWSecurity] = [.wpa3Enterprise, .wpa2Enterprise, .wpaEnterprise, .wpa3Personal, .wpa3Transition, .wpa2Personal,
                                   .wpaPersonal, .OWE, .oweTransition, .WEP, .dynamicWEP, .none]
        return order.first { n.supportsSecurity($0) }.map(security) ?? "Unknown"
    }

    /// The address the Mac uses on this network, marked private when it isn't the hardware one (Private Wi-Fi Address).
    static func macAddress(_ i: CWInterface, bsdName: String) -> String {
        guard let now = i.hardwareAddress()?.lowercased() else { return "" }
        let all = (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? []
        let hw = all.first { SCNetworkInterfaceGetBSDName($0) as String? == bsdName }
            .flatMap { SCNetworkInterfaceGetHardwareAddressString($0) as String? }?.lowercased()
        return hw != nil && hw != now ? "\(now) · private" : now
    }
}

/// The Wi-Fi interface's live addresses from SystemConfiguration (State:/Network/Service/<id>/...).
private struct SCState {
    var ipv4: String?
    var mask: String?
    var router: String?
    var ipv6: String?
    var dns: [String] = []

    init(interface: String) {
        guard let store = SCDynamicStoreCreate(nil, "Dynamic Peninsula" as CFString, nil, nil) else { return }
        let keys = (SCDynamicStoreCopyKeyList(store, "State:/Network/Service/.*/IPv4" as CFString) as? [String]) ?? []
        // The service whose IPv4 is on this interface.
        for key in keys {
            guard let v4 = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
                  v4["InterfaceName"] as? String == interface else { continue }
            ipv4 = (v4["Addresses"] as? [String])?.first
            mask = (v4["SubnetMasks"] as? [String])?.first
            router = v4["Router"] as? String
            let base = String(key.dropLast("IPv4".count))
            if let v6 = SCDynamicStoreCopyValue(store, (base + "IPv6") as CFString) as? [String: Any] {
                ipv6 = (v6["Addresses"] as? [String])?.first { !$0.lowercased().hasPrefix("fe80") }
            }
            if let d = SCDynamicStoreCopyValue(store, (base + "DNS") as CFString) as? [String: Any] {
                dns = d["ServerAddresses"] as? [String] ?? []
            }
            break
        }
        if dns.isEmpty, let d = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any] {
            dns = d["ServerAddresses"] as? [String] ?? []
        }
    }
}
