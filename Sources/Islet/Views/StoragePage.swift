import AppKit
import SwiftUI

// The Storage page (2.0), from the Stats panel's Storage card: the startup disk's split, the Clean up list, drives
// with Eject. Clear deletes what rebuilds itself or downloads again; your own files only ever go to the Trash, picked
// in Review. Sizes are measured as the page opens (kept an hour; the refresh button measures again).

struct StoragePage: View {
    let open: (MacStatsPage) -> Void
    let back: () -> Void
    @State private var center = StorageCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: IsletSpace.tileGap + 2) {
            PageHeader(title: "Storage", trailing: nil, back: back) {
                Text(center.disk.name).font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
            }
            .padding(.bottom, -12)
            DiskCard(disk: center.disk)
            CleanUpCard(open: open)
            DrivesCard()
            HStack {
                ControlsChip()
                Spacer()
                LinkButton(title: "Cleaned in the last 30 days…") { open(.cleanupLog) }
            }
            .padding(.horizontal, 2)
        }
        .onAppear { center.pageOpened() }
        .onDisappear { center.pageClosed() }
    }
}

private struct DiskCard: View {
    let disk: StartupDisk

    var body: some View {
        StatsCard {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                StatsNumber(value: Double(disk.available) / 1e9, format: { "\(Int($0.rounded())) GB" })
                    .font(IsletFont.numbers(IsletFont.display)).foregroundStyle(IsletColor.label)
                    .animation(.spring(response: 0.6, dampingFraction: 0.9), value: disk.available)
                Text(" available of \(StorageFormat.bytes(disk.total))").font(IsletFont.body).foregroundStyle(IsletColor.secondary)
            }
            StorageBar(disk: disk, height: 10).padding(.top, 10)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    part(StatsInk.apps, "Apps & files", disk.appsAndFiles)
                    part(StatsInk.macOS, "macOS", disk.macOS)
                }
                GridRow {
                    part(StatsInk.purgeable, "Purgeable", disk.purgeable)
                    part(StatsInk.track, "Free", disk.free)
                }
            }
            .padding(.top, 10)
        }
    }

    private func part(_ colour: Color, _ name: String, _ bytes: Int64) -> some View {
        HStack {
            LegendDot(colour: colour, text: name)
            Spacer(minLength: 4)
            Text(StorageFormat.bytes(bytes)).font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.label)
        }
        .fixedSize(horizontal: false, vertical: true)
        .lineLimit(1)
    }
}

private struct CleanUpCard: View {
    let open: (MacStatsPage) -> Void
    @State private var center = StorageCenter.shared
    @State private var confirmEmpty = false

    var body: some View {
        let report = center.report
        StatsCard {
            HStack(spacing: 6) {
                Text("Clean up").font(IsletFont.headline).foregroundStyle(IsletColor.label)
                Spacer()
                if center.scanning {
                    ProgressView().controlSize(.mini)
                    Text("Measuring…").font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
                } else if let report {
                    Text("\(StorageFormat.bytes(report.clearableBytes)) to clear now")
                        .font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.secondary)
                    Button { center.refresh() } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold)).foregroundStyle(IsletColor.secondary)
                            .frame(width: 18, height: 18).contentShape(Circle())
                    }
                    .buttonStyle(StatsPressStyle(shape: Circle()))
                    .help("Measure again")
                }
            }
            .padding(.bottom, 4)

            if let report, !report.rows.isEmpty || !center.scanning {
                ForEach(report.rows(in: .everyone)) { row in CleanupRowView(row: row, open: open) }
                trashRow(report)
                let dev = report.rows(in: .developer).filter { $0.bytes > 0 }
                if !dev.isEmpty {
                    Text("Developer").isletSectionLabel().padding(.top, 12).padding(.bottom, 2)
                    ForEach(dev) { row in CleanupRowView(row: row, open: open) }
                }
            } else {
                // First measurement: the rows' places, quiet, until their sizes arrive.
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 4).fill(IsletColor.fill).frame(height: 30).padding(.vertical, 4)
                }
            }
            settingsRow
            Text("Clear deletes things that rebuild or download again. Your own files only ever go to the Trash.")
                .font(.system(size: 10.5, weight: .medium)).foregroundStyle(IsletColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
    }

    @ViewBuilder private func trashRow(_ report: CleanupReport) -> some View {
        if let bytes = report.trashBytes {
            let empty = bytes < 10_000_000
            RowLayout(title: "Trash", size: bytes, detail: "Frees space when emptied", dim: empty) {
                switch center.trashState {
                case .working: StateChip(text: "Emptying…", kind: .busy)
                case .freed(let b) where b > 0: StateChip(text: "Freed \(StorageFormat.bytes(b))", kind: .done)
                default:
                    if confirmEmpty {
                        Chip(title: "Empty Trash?", tint: IsletColor.red) { confirmEmpty = false; center.emptyTrash() }
                    } else {
                        Chip(title: "Empty", tint: empty ? nil : IsletColor.blue) {
                            guard !empty else { return }
                            confirmEmpty = true
                            Task { try? await Task.sleep(for: .seconds(4)); confirmEmpty = false }
                        }
                    }
                }
            }
        } else if report.needsFullDiskAccess {
            RowLayout(title: "Trash", size: nil, detail: "Needs Full Disk Access to measure", dim: true) {
                Chip(title: "Settings", chevron: true) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                }
            }
        }
    }

    private var settingsRow: some View {
        RowLayout(title: "Photos, Messages and iCloud", size: nil, detail: "macOS manages these itself", dim: false) {
            Chip(title: "Settings", chevron: true) { center.openStorageSettings() }
        }
    }
}

/// One Clean up row: its name and size, the one-line consequence, and Clear or Review (or what it's doing).
private struct CleanupRowView: View {
    let row: CleanupRow
    let open: (MacStatsPage) -> Void
    @State private var center = StorageCenter.shared

    var body: some View {
        let state = center.rowState[row.kind]
        let done: Bool = { if case .freed = state { return true }; if case .movedToTrash = state { return true }; return false }()
        RowLayout(title: row.kind.title, size: row.bytes, detail: failure(state) ?? row.detail, dim: done || row.bytes == 0) {
            switch state {
            case .working:
                StateChip(text: row.kind.action == .clear ? "Clearing…" : "Working…", kind: .busy)
            case .freed(let b) where row.kind.action == .clear:
                StateChip(text: "Freed \(StorageFormat.bytes(b))", kind: .done)
            case .movedToTrash(let b) where row.items.isEmpty:
                StateChip(text: "In the Trash · \(StorageFormat.bytes(b))", kind: .done)
            default:
                switch row.kind.action {
                case .clear:
                    Chip(title: "Clear", tint: row.bytes > 0 ? IsletColor.blue : nil) { if row.bytes > 0 { center.clear(row.kind) } }
                case .review:
                    Chip(title: "Review") { if !row.items.isEmpty { open(.review(row.kind)) } }
                }
            }
        }
    }

    private func failure(_ state: StorageCenter.RowState?) -> String? {
        if case .failed(let why) = state { return "Couldn't clean: \(why.components(separatedBy: ": ").last ?? why)" }
        return nil
    }
}

/// The row frame the Clean up list shares: title and size, a caption under them, a control on the right.
private struct RowLayout<Trailing: View>: View {
    let title: String
    let size: Int64?
    let detail: String
    let dim: Bool
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(IsletColor.label)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        if let size { Text(StorageFormat.bytes(size)).font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.secondary) }
                    }
                    Text(detail).font(.system(size: 10.5, weight: .medium)).foregroundStyle(IsletColor.secondary)
                        .lineLimit(1).truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .padding(.vertical, 8)
        }
        .opacity(dim ? 0.5 : 1)
        .animation(.easeOut(duration: 0.3), value: dim)
    }
}

private struct StateChip: View {
    enum Kind { case busy, done }
    let text: String
    let kind: Kind
    var body: some View {
        Text(text).font(.system(size: 11, weight: .semibold)).monospacedDigit()
            .foregroundStyle(kind == .done ? Color(hex: 0x7EE29A) : IsletColor.secondary)
            .padding(.horizontal, 9).frame(height: 22)
            .background(Capsule().fill(kind == .done ? IsletColor.green.opacity(0.22) : IsletColor.fill))
            .transition(.scale(scale: 0.9).combined(with: .opacity))
    }
}

// MARK: - Drives

private struct DrivesCard: View {
    @State private var center = StorageCenter.shared
    @State private var failed: String?

    var body: some View {
        StatsCard {
            Text("Drives").font(IsletFont.headline).foregroundStyle(IsletColor.label).padding(.bottom, 6)
            ForEach(center.drives) { drive in
                HStack(spacing: 8) {
                    Image(systemName: drive.isStartup ? "internaldrive" : "externaldrive")
                        .font(.system(size: 12)).foregroundStyle(drive.isStartup ? IsletColor.label : IsletColor.secondary)
                        .frame(width: 16)
                    Text(drive.name).font(IsletFont.body).foregroundStyle(IsletColor.label).lineLimit(1)
                    Spacer()
                    Text("\(StorageFormat.bytes(drive.available)) free").font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.secondary)
                    if drive.ejectable {
                        Chip(title: "Eject") {
                            failed = center.eject(drive) ? nil : "\(drive.name) is in use. Quit the apps using it, then try again."
                        }
                    }
                }
                .frame(height: 26)
            }
            if let failed { Caption(failed).padding(.top, 4) }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: center.drives)
    }
}

// MARK: - Review

/// A Review row's items to pick from. Picked ones go to the Trash (simulators and emulators: deleted through Xcode or
/// Android's tools). Suggested items start picked.
struct StorageReviewPage: View {
    let kind: CleanupKind
    let back: () -> Void
    @State private var center = StorageCenter.shared
    @State private var picked: Set<String> = []
    @State private var started = false

    var body: some View {
        let row = center.report?.rows.first { $0.kind == kind }
        let items = row?.items ?? []
        let pickedBytes = items.filter { picked.contains($0.id) }.reduce(Int64(0)) { $0 + $1.bytes }
        let toTrash = kind.reviewDisposal == .moveToTrash
        VStack(alignment: .leading, spacing: IsletSpace.tileGap + 2) {
            PageHeader(title: kind.title, trailing: nil, back: back) {
                Text(StorageFormat.bytes(row?.bytes ?? 0)).font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.secondary)
            }
            .padding(.bottom, -12)
            StatsCard {
                if items.isEmpty {
                    Text("Nothing left to review here.").font(IsletFont.caption).foregroundStyle(IsletColor.secondary).padding(.vertical, 6)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                                ReviewItemRow(item: item, picked: picked.contains(item.id), first: i == 0) {
                                    if picked.contains(item.id) { picked.remove(item.id) } else { picked.insert(item.id) }
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 380)
                    .scrollIndicators(.never)
                }
            }
            VStack(spacing: 6) {
                Button {
                    guard !picked.isEmpty else { return }
                    center.review(kind, picked: picked)
                    back()
                } label: {
                    Text(picked.isEmpty ? (toTrash ? "Pick what to move to the Trash" : "Pick what to delete")
                         : toTrash ? "Move \(picked.count) to the Trash · \(StorageFormat.bytes(pickedBytes))"
                                   : "Delete \(picked.count) · \(StorageFormat.bytes(pickedBytes))")
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(picked.isEmpty ? IsletColor.secondary : .white)
                        .frame(maxWidth: .infinity).frame(height: 30)
                        .background(Capsule().fill(picked.isEmpty ? IsletColor.fill : IsletColor.blue))
                        .contentShape(Capsule())
                }
                .buttonStyle(StatsPressStyle(shape: Capsule()))
                .disabled(picked.isEmpty)
                .animation(.spring(response: 0.3, dampingFraction: 0.86), value: picked.isEmpty)
                Text(toTrash ? "Nothing is deleted here. Empty the Trash to get the space back."
                             : kind == .simulators ? "Deleted through Xcode, which can make them again." : "Deleted through Android's tools.")
                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(IsletColor.secondary)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            guard !started else { return }
            started = true
            picked = Set(items.filter(\.suggested).map(\.id))
        }
    }
}

private struct ReviewItemRow: View {
    let item: CleanupItem
    let picked: Bool
    let first: Bool
    let toggle: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if !first { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
            HStack(spacing: 10) {
                Button(action: toggle) {
                    HStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(picked ? IsletColor.blue : .clear)
                                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.white.opacity(picked ? 0 : 0.3), lineWidth: 1.5))
                            if picked {
                                Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                            }
                        }
                        .frame(width: 16, height: 16)
                        .animation(.spring(response: 0.26, dampingFraction: 0.7), value: picked)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(IsletColor.label)
                                .lineLimit(1).truncationMode(.middle)
                            if !item.detail.isEmpty {
                                Text(item.detail).font(.system(size: 10.5, weight: .medium)).foregroundStyle(IsletColor.secondary).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(StorageFormat.bytes(item.bytes)).font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.label)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if item.url != nil {
                    Button { StorageCenter.shared.showInFinder(item) } label: {
                        Image(systemName: "magnifyingglass").font(.system(size: 10, weight: .semibold)).foregroundStyle(IsletColor.label)
                            .frame(width: 24, height: 24).background(Circle().fill(IsletColor.fill)).contentShape(Circle())
                    }
                    .buttonStyle(StatsPressStyle(shape: Circle()))
                    .help("Show in Finder")
                }
            }
            .padding(.vertical, 8)
        }
    }
}

// MARK: - Log

/// "Cleaned in the last 30 days": every clean, newest first, with the first few of its paths.
struct CleanupLogPage: View {
    let back: () -> Void
    @State private var entries: [CleanupLog.Entry] = []

    var body: some View {
        VStack(alignment: .leading, spacing: IsletSpace.tileGap + 2) {
            PageHeader(title: "Cleaned", trailing: nil, back: back) {
                Text("Last 30 days").font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
            }
            .padding(.bottom, -12)
            StatsCard {
                if entries.isEmpty {
                    Text("Nothing cleaned in the last 30 days.").font(IsletFont.caption).foregroundStyle(IsletColor.secondary).padding(.vertical, 6)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(entries) { e in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(e.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(IsletColor.label)
                                        Spacer()
                                        Text(e.movedToTrash ? "\(StorageFormat.bytes(e.freed)) to the Trash" : "Freed \(StorageFormat.bytes(e.freed))")
                                            .font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.secondary)
                                    }
                                    Text(e.date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(IsletColor.tertiary)
                                    let shown = e.paths.prefix(3).map { $0.replacingOccurrences(of: StorageFiles.home.path, with: "~") }
                                    Text(shown.joined(separator: "\n") + (e.paths.count > 3 ? "\nand \(e.paths.count - 3) more" : ""))
                                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(IsletColor.secondary)
                                        .lineLimit(4).truncationMode(.middle)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 420)
                    .scrollIndicators(.never)
                }
            }
        }
        .onAppear { entries = StorageCenter.shared.log }
    }
}

/// A card: 12 pt inside, the tile radius, the panel's card fill.
struct StatsCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IsletRadius.md, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(IsletSpace.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(IsletCard(shape: shape))
    }
}
