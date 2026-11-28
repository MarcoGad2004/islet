import SwiftUI
import XCTest
@testable import Islet

/// Renders what an available update shows (the panel's header and update page, Settings' card and notes) to PNGs, to
/// look at the layout without an update. Only runs when asked:
/// `TEST_RUNNER_UPDATE_RENDER_DIR=/some/folder xcodebuild test -only-testing:IsletTests/UpdateRenderTests`.
@MainActor
final class UpdateRenderTests: XCTestCase {
    private var dir = ""
    private let notes: String = {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let log = (try? String(contentsOf: repo.appendingPathComponent("CHANGELOG.md"), encoding: .utf8)) ?? ""
        let section = log.components(separatedBy: "\n## ").first { $0.hasPrefix("1.7.5 ") } ?? ""
        return section.components(separatedBy: "\n").dropFirst().joined(separator: "\n")
    }()

    override func setUp() async throws {
        guard let d = ProcessInfo.processInfo.environment["UPDATE_RENDER_DIR"] else { throw XCTSkip("Set UPDATE_RENDER_DIR to render") }
        dir = d
    }

    override func tearDown() async throws { Updater.shared.preview(.idle, notes: "") }

    private func save(_ view: some View, width: CGFloat, height: CGFloat, as name: String) throws {
        let size = NSRect(x: 0, y: 0, width: width, height: height)
        let host = NSHostingView(rootView: view.frame(width: width, height: height, alignment: .top))
        let window = NSWindow(contentRect: size, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(1.2))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    func testRenderPanel() throws {
        Updater.shared.preview(.available("v9.9"), notes: notes)
        let dnd = FocusMode(id: "dnd", name: "Do Not Disturb", symbol: "moon.fill")
        for (name, flush, media, focus, page) in [("music", true, true, false, false), ("focus", true, false, true, false),
                                                  ("music-focus", true, true, true, false), ("stem", false, false, false, false),
                                                  ("stem-music", false, true, false, false),
                                                  ("page", true, true, false, true), ("page-stem", false, false, false, true)] {
            let store = IslandStore()
            store.updater = Updater.shared
            store.power = PowerMonitor()
            store.levels = LevelsController()
            store.mediaMonitor = MediaMonitor()
            store.focus = FocusMonitor()
            store.panelLayoutCheck = { flush }
            store.setGeometry(NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), width: 190, height: 34))
            if media {
                store.setMedia(MediaInfo(bundleID: "com.apple.Music", title: "A song", artist: "Someone", album: "", playing: false,
                                         duration: 100, elapsed: 0, timestamp: Date(), rate: 0))
            }
            store.expand()
            store.showControlsPage()
            store.focus?.preview(focus ? dnd : nil)
            if page { store.setControlDetail(.update) }
            // As the island draws it: the notch's height, then the body (moved up by the lift when flush), clipped.
            let height = 34 + store.expandedBodyHeight - store.flushLift
            let view = ExpandedView(store: store)
                .padding(.top, 34)
                .frame(width: 500, height: height, alignment: .top)
                .background(Color.black)
                .clipped()
                .overlay(alignment: .top) { Rectangle().stroke(Color.red.opacity(0.7)).frame(width: 190, height: 34) }
            try save(view, width: 500, height: height, as: name)
        }
    }

    func testRenderSettings() throws {
        let u = Updater.shared
        func form(_ compact: Bool) -> some View {
            Form {
                Section { UpdateCard(updater: u, tag: "v9.9", compact: compact) }
                Section { SettingsHero(symbol: "checkmark", color: .green, title: "Everything is set up", detail: "All permissions are allowed.") }
            }
            .formStyle(.grouped)
        }
        u.preview(.available("v9.9"), notes: notes)
        try save(form(false), width: 510, height: 340, as: "card")
        try save(form(true), width: 510, height: 220, as: "card-compact")
        try save(Form { Section("What's new in 9.9") { ReleaseNotesText(notes: u.releaseNotes).padding(.vertical, 4) } }.formStyle(.grouped),
                 width: 510, height: 520, as: "notes")
        u.preview(.downloading("v9.9"), notes: notes, step: "Downloading 9.9 · 64%", fraction: 0.45)
        try save(form(false), width: 510, height: 300, as: "installing")
        try save(form(true), width: 510, height: 260, as: "installing-compact")
        u.preview(.failed("Download failed: The network connection was lost."), notes: notes, failedTag: "v9.9")
        try save(form(false), width: 510, height: 360, as: "failed")
    }
}
