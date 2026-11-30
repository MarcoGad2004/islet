import SwiftUI

/// The update page, opened from the update button in the panel's header: the version, what's new in it, and the button
/// that installs it. The install's progress shows in the notch (DESIGN.md "Update button and page").
struct UpdatePage: View {
    let updater: Updater
    let tag: String
    /// Closes the panel: before installing, and when the release notes window opens.
    let close: () -> Void

    private static let row: CGFloat = 24

    /// The panel's body for this many highlights (under the header: the version, the list and the footer).
    static func bodyHeight(_ notes: ReleaseNotes) -> CGFloat {
        IslandLayout.expandedUpdateBodyHeight - CGFloat(ReleaseNotes.shown - max(notes.highlights.count, 1)) * row
    }

    var body: some View {
        let notes = updater.releaseNotes
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Dynamic Peninsula \(Updater.plain(tag))").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.isletText)
                    Text("You have \(updater.currentVersion)").font(.system(size: 12)).foregroundStyle(Color.isletSecondary)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Button { close(); updater.install(tag) } label: {
                    Text("Update and Restart").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(Color(hex: 0x0A84FF)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.isletPress)
                .fixedSize()
            }
            .frame(height: 48)
            .padding(.top, 4)

            if notes.highlights.isEmpty {
                // Notes without a list still have their opening paragraph.
                Text(notes.summary ?? "No release notes for this version.")
                    .font(.system(size: 12)).foregroundStyle(Color.isletSecondary).lineLimit(3)
                    .padding(.horizontal, 8).padding(.top, 10)
            } else {
                SectionLabel(text: notes.highlightsTitle)
                ForEach(Array(notes.highlights.enumerated()), id: \.offset) { _, text in
                    HStack(spacing: 9) {
                        Circle().fill(Color(hex: 0x0A84FF)).frame(width: 5, height: 5)
                        Text(text).font(.system(size: 12)).foregroundStyle(Color.isletText).lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: Self.row)
                }
            }

            Spacer(minLength: 0)
            HStack {
                if let rest = notes.rest {
                    Text(rest).font(.system(size: 11)).foregroundStyle(Color.isletSecondary)
                }
                Spacer()
                if !notes.isEmpty {
                    Button { close(); updater.showNotes(tag) } label: {
                        Text("Release Notes…").font(.system(size: 11, weight: .semibold)).foregroundStyle(IsletInk.primary)
                            .padding(.horizontal, 10).frame(height: 22)
                            .background(IsletCard(shape: Capsule()))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.isletPress)
                }
            }
            .padding(.leading, 8).padding(.bottom, 4)
        }
    }
}
