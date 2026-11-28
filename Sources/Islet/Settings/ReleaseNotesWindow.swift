import AppKit
import SwiftUI

/// A small window with one version's release notes (its CHANGELOG.md section, as published on GitHub). Opened from the
/// island's "What's new" after an update, or from the panel's update page or Settings before installing.
@MainActor
enum ReleaseNotesWindow {
    private static var window: NSWindow?

    static func show(version: String, notes: String) {
        let view = ReleaseNotesView(version: version, notes: notes) { window?.close() }
        if let w = window {
            w.contentView = NSHostingView(rootView: view)
        } else {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 520),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 380, height: 300)
            w.contentView = NSHostingView(rootView: view)
            w.center()
            window = w
        }
        window?.title = "What's new in Dynamic Peninsula \(version)"
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct ReleaseNotesView: View {
    let version: String
    let notes: String
    let close: () -> Void

    var body: some View {
        let parsed = ReleaseNotes(notes)
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Dynamic Peninsula \(version)").font(.title.weight(.semibold))
                    if parsed.isEmpty { Text("No release notes for this version.").foregroundStyle(.secondary) }
                    ReleaseNotesText(notes: parsed)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
    }
}
