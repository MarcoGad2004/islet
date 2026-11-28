import SwiftUI

/// A new version on Settings' Dynamic Peninsula page: what it is, what's new and the button that installs it, which
/// turns into the progress (DESIGN.md "Settings"). An update is never a problem to fix, so nothing here is orange
/// unless installing it failed.
struct UpdateCard: View {
    let updater: Updater
    let tag: String
    /// Something needs fixing: one quiet row under it instead.
    var compact = false

    var body: some View {
        if compact {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    icon(34)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).fontWeight(.semibold)
                        Text("You have \(updater.currentVersion)").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if !installing { UpdateInstallButton(updater: updater, tag: tag) }
                }
                status
            }
            .padding(.vertical, 2)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    icon(48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title3.weight(.semibold))
                        Text("You have \(updater.currentVersion)").foregroundStyle(.secondary)
                    }
                }
                if !installing {
                    if let summary = updater.releaseNotes.summary {
                        Text(summary).fixedSize(horizontal: false, vertical: true)
                    }
                    status
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        if !updater.releaseNotes.isEmpty { Button("Release Notes…") { updater.showNotes(tag) } }
                        UpdateInstallButton(updater: updater, tag: tag, prominent: true)
                    }
                } else {
                    status
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var installing: Bool { if case .downloading = updater.state { true } else { false } }

    private var title: String {
        let name = "Dynamic Peninsula \(Updater.plain(tag))"
        return switch updater.state {
        case .downloading: "Updating to \(name)"
        case .failed: "\(name) didn't install"
        default: "\(name) is available"
        }
    }

    private func icon(_ size: CGFloat) -> some View {
        Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: size, height: size)
    }

    @ViewBuilder private var status: some View {
        if installing {
            UpdateProgress(updater: updater)
        } else if case .failed(let message) = updater.state {
            Text(message).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Install and Restart", or "Try Again" after it failed.
struct UpdateInstallButton: View {
    let updater: Updater
    let tag: String
    var prominent = false

    var body: some View {
        let failed = if case .failed = updater.state { true } else { false }
        let button = Button(failed ? "Try Again" : "Install and Restart") { updater.install(tag) }
        if prominent { button.buttonStyle(.borderedProminent) } else { button }
    }
}

/// The install's progress, the same steps as the notch. A view of its own, so each percent redraws only this.
struct UpdateProgress: View {
    let updater: Updater

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: min(max(updater.fraction, 0), 1)).progressViewStyle(.linear)
            HStack {
                Text(updater.step).monospacedDigit()
                Spacer(minLength: 8)
                Text("Restarts when it's installed")
            }
            .font(.callout).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}
