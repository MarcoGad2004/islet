import Foundation
import IOKit
import Metal

/// What's inside this Mac, for the line under each stats page's title (DESIGN.md "Mac Stats (1.7)", Panel). It can't
/// change while the Mac runs, so it's read once. Anything macOS doesn't say is left out rather than guessed.
struct HardwareSpecs: Sendable, Equatable {
    struct CoreKind: Sendable, Equatable {
        /// macOS's own name: "Performance", "Efficiency", and whatever later chips call theirs.
        var name: String
        var count: Int
    }

    /// "Apple M4 Pro".
    var chip: String?
    var cpuCores: Int?
    /// Fastest first, as macOS lists them.
    var coreKinds: [CoreKind] = []
    var gpu: String?
    var gpuCores: Int?
    /// "Metal 4"; nil when this macOS can't say.
    var metal: String?
    var rayTracing = false
    var memoryBytes: UInt64?
    /// "LPDDR5" and "Hynix", as System Information has them.
    var memoryType: String?
    var memoryMaker: String?

    /// "12 cores: 8 performance, 4 efficiency", or "12 cores" when they're all alike.
    var cpuDetail: String? {
        guard let n = cpuCores else { return nil }
        let total = Self.counted(n, "core")
        guard coreKinds.count > 1 else { return total }
        return total + ": " + coreKinds.map { "\($0.count) \($0.name.lowercased())" }.joined(separator: ", ")
    }

    /// "16 cores · Metal 4 · Ray tracing".
    var gpuDetail: String? {
        Self.joined([gpuCores.map { Self.counted($0, "core") }, metal, rayTracing ? "Ray tracing" : nil])
    }

    /// "48 GB".
    var memoryTitle: String? { memoryBytes.map { "\(Int((Double($0) / 1_073_741_824).rounded())) GB" } }

    /// "LPDDR5 · Hynix".
    var memoryDetail: String? { Self.joined([memoryType, memoryMaker]) }

    private static func counted(_ n: Int, _ what: String) -> String { "\(n) \(what)\(n == 1 ? "" : "s")" }

    private static func joined(_ parts: [String?]) -> String? {
        let known = parts.compactMap { $0 }
        return known.isEmpty ? nil : known.joined(separator: " · ")
    }

    /// Runs `system_profiler` (about 60 ms) and opens the GPU, so not on the main thread.
    static func read() -> HardwareSpecs {
        var s = HardwareSpecs()
        s.chip = sysctlString("machdep.cpu.brand_string")
        s.cpuCores = sysctlInt("hw.physicalcpu")
        s.coreKinds = (0..<max(sysctlInt("hw.nperflevels") ?? 0, 0)).compactMap { level in
            guard let name = sysctlString("hw.perflevel\(level).name"),
                  let count = sysctlInt("hw.perflevel\(level).physicalcpu"), count > 0 else { return nil }
            return CoreKind(name: name, count: count)
        }
        if let device = MTLCreateSystemDefaultDevice() {
            s.gpu = device.name
            if #available(macOS 26.0, *), device.supportsFamily(.metal4) { s.metal = "Metal 4" }
            else if device.supportsFamily(.metal3) { s.metal = "Metal 3" }
            // In hardware from the M3's GPU on. (`supportsRaytracing` is also true where it's done in software.)
            s.rayTracing = device.supportsFamily(.apple9)
        }
        s.gpuCores = GPUReader.coreCount()
        s.memoryBytes = sysctlInt("hw.memsize").map(UInt64.init)
        if let memory = systemProfilerMemory() { (s.memoryType, s.memoryMaker) = parseMemory(memory) }
        return s
    }

    /// `{"SPMemoryDataType": [{"dimm_type": "LPDDR5", "dimm_manufacturer": "Hynix", …}]}` on Apple silicon.
    static func parseMemory(_ data: Data) -> (type: String?, maker: String?) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (root["SPMemoryDataType"] as? [[String: Any]])?.first else { return (nil, nil) }
        func text(_ key: String) -> String? {
            guard let s = (first[key] as? String)?.trimmingCharacters(in: .whitespaces), !s.isEmpty,
                  s.lowercased() != "unknown" else { return nil }
            return s
        }
        return (text("dimm_type"), text("dimm_manufacturer"))
    }

    private static func systemProfilerMemory() -> Data? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        p.arguments = ["SPMemoryDataType", "-json"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        // If it ever hangs, the rest of the specs still show.
        nonisolated(unsafe) let proc = p
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8) { if proc.isRunning { proc.terminate() } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return data
    }
}
