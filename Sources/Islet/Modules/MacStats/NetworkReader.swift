import Darwin
import Foundation

/// Download and upload rates for the Stats panel's Network tile (2.0): the interfaces' byte counters from
/// `getifaddrs`, read on Mac Stats' existing tick, so it adds no timer and no wake-ups of its own. No rights needed,
/// and nothing leaves the Mac.
struct NetworkSample: Sendable, Equatable {
    /// Bytes per second over the last reading.
    var down: Double
    var up: Double
    /// Whether any interface besides loopback is up with an address.
    var online: Bool
    /// Bytes since the Mac started, for the page.
    var totalDown: UInt64
    var totalUp: UInt64
}

final class NetworkReader {
    private var last: (date: Date, down: UInt64, up: UInt64)?
    /// Each interface's last 32-bit counter, to carry it across the counter wrapping at 4 GB.
    private var counters: [String: (inBytes: UInt32, outBytes: UInt32)] = [:]
    private var totals: [String: (down: UInt64, up: UInt64)] = [:]

    /// Interfaces counted: Ethernet and Wi-Fi (en*), cellular hotspots (pdp_ip*), USB/Thunderbolt bridges. Not
    /// loopback, AirDrop's awdl/llw (their traffic isn't internet) or VPN tunnels (their bytes also pass en*).
    static func counts(_ name: String) -> Bool {
        name.hasPrefix("en") || name.hasPrefix("pdp_ip") || name.hasPrefix("bridge")
    }

    func sample(now: Date = Date()) -> NetworkSample? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        var online = false
        var seen = Set<String>()
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = p.pointee
            let name = String(cString: ifa.ifa_name)
            guard Self.counts(name), let addr = ifa.ifa_addr else { continue }
            let up = (ifa.ifa_flags & UInt32(IFF_UP)) != 0 && (ifa.ifa_flags & UInt32(IFF_RUNNING)) != 0
            let family = Int32(addr.pointee.sa_family)
            if up, family == AF_INET || family == AF_INET6 { online = true }
            guard family == AF_LINK, let data = ifa.ifa_data, seen.insert(name).inserted else { continue }
            let d = data.assumingMemoryBound(to: if_data.self).pointee
            let previous = counters[name]
            counters[name] = (d.ifi_ibytes, d.ifi_obytes)
            var total = totals[name] ?? (UInt64(d.ifi_ibytes), UInt64(d.ifi_obytes))
            if let previous {
                total.down &+= UInt64(d.ifi_ibytes &- previous.inBytes)
                total.up &+= UInt64(d.ifi_obytes &- previous.outBytes)
            }
            totals[name] = total
        }
        let down = totals.values.reduce(0) { $0 &+ $1.down }
        let up = totals.values.reduce(0) { $0 &+ $1.up }
        defer { last = (now, down, up) }
        guard let last, now > last.date else {
            return NetworkSample(down: 0, up: 0, online: online, totalDown: down, totalUp: up)
        }
        let dt = now.timeIntervalSince(last.date)
        // An interface that went away takes its total with it: never a negative rate.
        let dDown = down >= last.down ? Double(down - last.down) : 0
        let dUp = up >= last.up ? Double(up - last.up) : 0
        return NetworkSample(down: dDown / dt, up: dUp / dt, online: online, totalDown: down, totalUp: up)
    }
}
