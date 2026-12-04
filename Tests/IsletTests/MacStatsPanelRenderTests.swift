import SwiftUI
import XCTest
@testable import Islet

/// Renders the Mac Stats panel's pages from live readings to PNGs, to look at the layout without opening the panel.
/// Only runs when asked: `TEST_RUNNER_MACSTATS_RENDER_DIR=/some/folder xcodebuild test -only-testing:IsletTests/MacStatsPanelRenderTests`.
/// TEST_RUNNER_MACSTATS_RENDER_FANS=1 draws them as on a one-fan Mac.
@MainActor
final class MacStatsPanelRenderTests: XCTestCase {
    func testRenderPages() async throws {
        guard let dir = ProcessInfo.processInfo.environment["MACSTATS_RENDER_DIR"] else { throw XCTSkip("Set MACSTATS_RENDER_DIR to render") }
        PanelHeight.scrolls = false // an image renderer leaves a scroll view's content out
        defer { PanelHeight.scrolls = true }
        let stats = MacStats.shared
        stats.interval = .seconds(1)
        // Set fan limit for rendering
        ThermalReader.fanLimit = ProcessInfo.processInfo.environment["MACSTATS_RENDER_FANS"].flatMap { Int($0) }
        defer { ThermalReader.fanLimit = nil }
        stats.start()
        stats.wantsProcesses = true
        stats.panelOpen = true // the readings and charts only the open panel takes
        try await Task.sleep(for: .seconds(6))
        // The Storage page's sizes. By default a made-up measurement, so the render reads no folders and can't raise
        // a permission prompt; TEST_RUNNER_MACSTATS_RENDER_SCAN=1 measures for real (read only), as when the page opens.
        StorageCenter.shared.readDisk()
        if ProcessInfo.processInfo.environment["MACSTATS_RENDER_SCAN"] == "1" {
            StorageCenter.shared.refresh()
            let began = Date()
            for _ in 0..<360 where StorageCenter.shared.scanning { try await Task.sleep(for: .milliseconds(500)) }
            print("Storage scan: \(StorageCenter.shared.scanning ? "still measuring" : "done") after \(Int(Date().timeIntervalSince(began))) s;",
                  (StorageCenter.shared.report?.rows ?? []).map { "\($0.kind.rawValue) \(StorageFormat.bytes($0.bytes)) (\($0.items.count))" }.joined(separator: ", "))
        } else {
            StorageCenter.shared.showForRendering(Self.sampleReport)
        }
        var pages: [(String, MacStatsPage)] = [("overview", .overview), ("cpu", .cpu), ("memory", .memory), ("gpu", .gpu), ("fans", .fans),
                                               ("power", .power), ("network", .network), ("temperature", .temperature), ("storage", .storage)]
        if let review = StorageCenter.shared.report?.rows.filter({ $0.kind.action == .review && !$0.items.isEmpty }).max(by: { $0.bytes < $1.bytes }) {
            pages.append(("review", .review(review.kind)))
        }
        for (name, page) in pages {
            let state = MacStatsPanelState()
            state.page = page
            let view = MacStatsView(stats: stats, state: state)
                .background(Color(white: 0.13))
                .environment(\.colorScheme, .dark)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            renderer.colorMode = .nonLinear // 8-bit sRGB: pages with app icons otherwise came out as dim HDR PNGs
            let image = try XCTUnwrap(renderer.nsImage)
            let raw = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            let rep = raw.converting(to: .sRGB, renderingIntent: .default) ?? raw
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
        stats.stop()
    }

    static var sampleReport: CleanupReport {
        let gb: Int64 = 1_000_000_000
        let old = Date().addingTimeInterval(-200 * 86400)
        func item(_ name: String, _ bytes: Int64, _ detail: String, suggested: Bool = false) -> CleanupItem {
            CleanupItem(id: "/Users/example/" + name, name: name, bytes: bytes, detail: detail, url: nil, lastUsed: old, suggested: suggested)
        }
        var r = CleanupReport()
        r.measured = Date()
        r.trashBytes = 2 * gb
        r.rows = [
            CleanupRow(kind: .largeFiles, bytes: 24 * gb, detail: "Over 1 GB, biggest first", items: [
                item("Ubuntu 24.04.utm", 18 * gb, "Last opened Jun 3"), item("Holiday 4K.mov", 6 * gb, "Last opened Feb 11")]),
            CleanupRow(kind: .appCaches, bytes: 3 * gb, detail: "Rebuilt as the apps need them · Spotify 1.8 GB", items: []),
            CleanupRow(kind: .unusedApps, bytes: 5 * gb, detail: "Not opened in 6 months", items: [
                item("GarageBand.app", 4 * gb, "Last opened in March"), item("Old Game.app", gb, "Last opened in January")]),
            CleanupRow(kind: .logs, bytes: 300_000_000, detail: "Older than 30 days", items: []),
            CleanupRow(kind: .oldDownloads, bytes: 7 * gb, detail: "In Downloads over 30 days", items: [
                item("Xcode_16.xip", 5 * gb, "Installer · August", suggested: true), item("Report.pdf", 2 * gb, "Added in September")]),
            CleanupRow(kind: .xcodeBuildData, bytes: 11 * gb, detail: "Rebuilt the next time you build · Cadence 4 GB", items: []),
            CleanupRow(kind: .packageCaches, bytes: 2 * gb, detail: "Downloaded again when needed · npm, Homebrew", items: []),
        ]
        return r
    }

    /// Settings > Mac Stats, drawn in an offscreen window (a grouped Form is AppKit underneath).
    func testRenderSettingsPage() throws {
        guard let dir = ProcessInfo.processInfo.environment["MACSTATS_RENDER_DIR"] else { throw XCTSkip("Set MACSTATS_RENDER_DIR to render") }
        let d = UserDefaults.standard
        let was = d.object(forKey: MacStatsSettings.enabled)
        d.set(true, forKey: MacStatsSettings.enabled)
        defer { d.set(was, forKey: MacStatsSettings.enabled) }
        let host = NSHostingView(rootView: MacStatsSettingsPage().frame(width: 520, height: 1400))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 1400), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("settings.png"))
    }

    /// The menu bar item in a few states, dark and light, at 4x.
    func testRenderMenuBar() throws {
        guard let dir = ProcessInfo.processInfo.environment["MACSTATS_RENDER_DIR"] else { throw XCTSkip("Set MACSTATS_RENDER_DIR to render") }
        typealias C = MacStatsMenuBarContent
        var quiet = C()
        quiet.temperature = .init(text: "106°", level: .normal)
        quiet.power = .init(text: "9 W", level: .normal)
        quiet.fan = .init(text: "Off", level: .normal, unit: "fans")
        quiet.bars = [.init(part: .efficiency, value: 0.47, level: .normal), .init(part: .performance, value: 0.06, level: .normal),
                      .init(part: .gpu, value: 0.28, level: .normal), .init(part: .memory, value: 0.59, level: .normal)]
        var busy = quiet
        busy.temperature = .init(text: "183°", level: .warning)
        busy.power = .init(text: "48 W", level: .normal)
        busy.fan = .init(text: "5.3k", level: .normal, unit: "rpm")
        busy.bars = [.init(part: .efficiency, value: 0.64, level: .normal), .init(part: .performance, value: 0.78, level: .warning),
                     .init(part: .gpu, value: 0.3, level: .normal), .init(part: .memory, value: 0.61, level: .normal)]
        var hot = busy
        hot.temperature = .init(text: "205°", level: .critical)
        hot.fan = .init(text: "7.8k", level: .normal, unit: "manual")
        hot.fansHeld = true
        hot.bars = [.init(part: .efficiency, value: 0.98, level: .critical), .init(part: .performance, value: 0.95, level: .critical),
                    .init(part: .gpu, value: 0.82, level: .warning), .init(part: .memory, value: 0.94, level: .critical)]
        var metersOnly = quiet
        metersOnly.temperature = nil
        metersOnly.power = nil
        metersOnly.fan = nil
        var noPerformance = quiet
        noPerformance.bars.remove(at: 1)
        let rows: [(C, Bool, Bool)] = [(quiet, true, true), (busy, true, true), (hot, true, true), (quiet, false, true), (hot, false, true),
                                       (metersOnly, true, true), (noPerformance, true, true), (quiet, true, false)]
        let scale: CGFloat = 4, rowH: CGFloat = 30, width: CGFloat = 140
        let sheet = NSImage(size: NSSize(width: width * scale, height: rowH * scale * CGFloat(rows.count)))
        sheet.lockFocus()
        for (i, row) in rows.enumerated() {
            let y = rowH * scale * CGFloat(rows.count - 1 - i)
            (row.1 ? NSColor(white: 0.06, alpha: 1) : NSColor(white: 0.9, alpha: 1)).setFill()
            NSRect(x: 0, y: y, width: width * scale, height: rowH * scale).fill()
            let image = MacStatsMenuBar.image(row.0, colourParts: row.2)
            NSAppearance(named: row.1 ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                image.draw(in: NSRect(x: 10 * scale, y: y + (rowH - image.size.height) / 2 * scale,
                                      width: image.size.width * scale, height: image.size.height * scale))
            }
        }
        sheet.unlockFocus()
        let rep = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(sheet.tiffRepresentation)))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("menubar.png"))
    }
}
