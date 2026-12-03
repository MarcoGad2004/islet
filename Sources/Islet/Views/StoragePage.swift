import AppKit
import SwiftUI

// The Storage page (2.0), from the Stats panel's Storage card: the startup disk's split, the Clean up list, drives
// with Eject. Clear deletes what rebuilds itself or downloads again; your own files only ever go to the Trash, picked
// in Review. Sizes are measured as the page opens (kept an hour; the refresh button measures again).

struct StoragePage: View {
    let open: (MacStatsPage) -> Void
    let back: () -> Void
    @State private var center = StorageCenter.shared

    // 2.0 (owner, 2026-12-02, layout B of https://claude.ai/artifact/LoY6emnL5cbp8Pk3JwV7E9): for everyone, not
    // developers. The disk, a ring of what you can get back, one Clear for the caches that says exactly what it
    // deletes, then one line per kind of thing that opens its own page. No Developer section: build data and package
    // caches are part of Caches, and simulators, emulators and archives are one "App data" line, shown only when there
    // are some.
    var body: some View {
        VStack(alignment: .leading, spacing: IsletSpace.tileGap) {
            PageHeader(title: "Storage", trailing: nil, back: back) {
                Text(center.disk.name).font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
            }
            .padding(.bottom, -10)
            DiskCard(disk: center.disk)
            if let report = center.report {
                GetBackCard(kinds: StorageKind.all(report), scanning: center.scanning)
                CachesCard(report: report)
                KindsCard(report: report, open: open)
            } else {
                // First measurement: the cards' places, quiet, until their sizes arrive.
                StatsCard {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.mini)
                        Text("Measuring…").font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
                    }
                    ForEach(0..<4, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6).fill(IsletColor.fill).frame(height: 28).padding(.top, 8)
                    }
                }
            }
            // Other drives only: the startup disk is the card at the top.
            if center.drives.contains(where: { !$0.isStartup }) { DrivesCard() }
            HStack {
                ControlsChip()
                Spacer()
                LinkButton(title: "Cleaned in the last 30 days…") { open(.cleanupLog) }
            }
            .padding(.horizontal, 4)
            .padding(.top, 2)
        }
        .onAppear { center.pageOpened() }
        .onDisappear { center.pageClosed() }
    }
}

/// One kind of thing on the main page: a line in the list, a slice of the ring.
struct StorageKind: Identifiable {
    var id: String { title }
    let title: String
    let detail: String
    let symbol: String
    let colour: Color
    let bytes: Int64
    let kinds: [CleanupKind]

    static let caches: [CleanupKind] = [.appCaches, .xcodeBuildData, .deviceSupport, .packageCaches, .logs]
    static let appData: [CleanupKind] = [.simulators, .androidEmulators, .archives]

    /// Biggest first; empty ones left out. The Trash is last, as it's always there.
    static func all(_ r: CleanupReport) -> [StorageKind] {
        func bytes(_ kinds: [CleanupKind]) -> Int64 { r.rows.filter { kinds.contains($0.kind) }.reduce(0) { $0 + $1.bytes } }
        var list = [
            StorageKind(title: "Large files", detail: "Over 1 GB, not opened in 3 months", symbol: "doc.fill",
                        colour: IsletColor.indigo, bytes: bytes([.largeFiles]), kinds: [.largeFiles]),
            StorageKind(title: "App data", detail: appDataDetail(r), symbol: "shippingbox.fill",
                        colour: Color(hex: 0x40C8E0), bytes: bytes(appData), kinds: appData),
            StorageKind(title: "Caches", detail: "Rebuild by themselves", symbol: "sparkles",
                        colour: IsletColor.blue, bytes: bytes(caches), kinds: caches),
            StorageKind(title: "Unused apps", detail: "Not opened in 6 months", symbol: "square.grid.2x2.fill",
                        colour: IsletColor.orange, bytes: bytes([.unusedApps]), kinds: [.unusedApps]),
            StorageKind(title: "Downloads", detail: "Installers and half-finished downloads", symbol: "arrow.down",
                        colour: IsletColor.green, bytes: bytes([.oldDownloads]), kinds: [.oldDownloads]),
        ].filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        if let t = r.trashBytes, t > 0 {
            list.append(StorageKind(title: "Trash", detail: "Frees space when emptied", symbol: "trash.fill",
                                    colour: Color(hex: 0x8E8E93), bytes: t, kinds: []))
        }
        return list
    }

    /// "Simulators, emulators and archives", naming only those there are.
    private static func appDataDetail(_ r: CleanupReport) -> String {
        let names: [(CleanupKind, String)] = [(.simulators, "Simulators"), (.androidEmulators, "emulators"), (.archives, "archives")]
        let here = names.filter { k in r.rows.contains { $0.kind == k.0 && $0.bytes > 0 } }.map(\.1)
        guard !here.isEmpty else { return "" }
        var parts = here
        parts[0] = parts[0].prefix(1).uppercased() + parts[0].dropFirst()
        return parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + " and " + parts.last!
    }
}

/// A kind's icon: its symbol, white, on a rounded square of its colour, like System Settings' rows.
private struct KindIcon: View {
    let kind: StorageKind
    var size: CGFloat = 24
    var body: some View {
        Image(systemName: kind.symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(kind.colour))
    }
}

/// The ring of what you can get back, each kind its slice, the total in the middle.
private struct GetBackCard: View {
    let kinds: [StorageKind]
    let scanning: Bool
    @State private var center = StorageCenter.shared

    var body: some View {
        let total = kinds.reduce(Int64(0)) { $0 + $1.bytes }
        StatsCard {
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(IsletColor.fill, lineWidth: 11)
                    ForEach(Array(slices(total).enumerated()), id: \.offset) { _, s in
                        Circle().trim(from: s.from, to: s.to)
                            .stroke(s.colour, style: StrokeStyle(lineWidth: 11, lineCap: .butt))
                            .rotationEffect(.degrees(-90))
                    }
                    VStack(spacing: 0) {
                        Text(StorageFormat.bytes(total)).font(IsletFont.numbers(.system(size: 15, weight: .semibold)))
                            .foregroundStyle(IsletColor.label).lineLimit(1).minimumScaleFactor(0.7)
                        Text("to get back").font(.system(size: 9.5, weight: .medium)).foregroundStyle(IsletColor.secondary)
                    }
                    .padding(.horizontal, 14)
                }
                .frame(width: 96, height: 96)
                .animation(.spring(response: 0.6, dampingFraction: 0.9), value: kinds.map(\.bytes))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text("Space you can get back").font(IsletFont.headline).foregroundStyle(IsletColor.label)
                        Spacer(minLength: 0)
                        if scanning {
                            ProgressView().controlSize(.mini)
                        } else {
                            Button { center.refresh() } label: {
                                Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold)).foregroundStyle(IsletColor.secondary)
                                    .frame(width: 18, height: 18).contentShape(Circle())
                            }
                            .buttonStyle(StatsPressStyle(shape: Circle()))
                            .help("Measure again")
                        }
                    }
                    Text("Open any kind below to see what's in it before anything goes.")
                        .font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Each kind's share of the ring, with a hairline gap between slices.
    private func slices(_ total: Int64) -> [(from: CGFloat, to: CGFloat, colour: Color)] {
        guard total > 0 else { return [] }
        var at: CGFloat = 0
        let gap: CGFloat = kinds.count > 1 ? 0.006 : 0
        return kinds.map { k in
            let share = CGFloat(Double(k.bytes) / Double(total))
            defer { at += share }
            return (at, max(at + 0.004, at + share - gap), k.colour)
        }
    }
}

/// Caches and logs: what Clear deletes, how much of each, what that means, and one button that asks once.
private struct CachesCard: View {
    let report: CleanupReport
    @State private var center = StorageCenter.shared
    @State private var confirming = false
    @State private var pressed = false

    var body: some View {
        let rows = report.rows.filter { StorageKind.caches.contains($0.kind) && $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        let total = rows.reduce(Int64(0)) { $0 + $1.bytes }
        let working = StorageKind.caches.contains { center.rowState[$0] == .working }
        let freed = StorageKind.caches.reduce(Int64(0)) { sum, k in
            if case .freed(let b) = center.rowState[k] { return sum + b }
            return sum
        }
        let kind = StorageKind(title: "Caches", detail: "", symbol: "sparkles", colour: IsletColor.blue, bytes: total, kinds: [])
        StatsCard {
            HStack(spacing: 10) {
                KindIcon(kind: kind, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Caches and logs").font(IsletFont.headline).foregroundStyle(IsletColor.label)
                    Text("Files apps keep to speed things up").font(IsletFont.caption).foregroundStyle(IsletColor.secondary)
                }
                Spacer(minLength: 4)
                Text(StorageFormat.bytes(total)).font(IsletFont.numbers(IsletFont.headline)).foregroundStyle(IsletColor.label)
            }
            if !rows.isEmpty {
                VStack(spacing: 3) {
                    ForEach(rows) { row in
                        HStack {
                            Text(row.kind.title).foregroundStyle(IsletColor.secondary)
                            Spacer()
                            Text(StorageFormat.bytes(row.bytes)).monospacedDigit().foregroundStyle(IsletColor.label)
                        }
                        .font(.system(size: 11.5))
                        .help(row.detail)
                    }
                }
                .padding(.top, 9)
                Text("Deleted for good, not moved to the Trash. Apps make them again when they need them, so some may open a little slower the first time. Your documents, photos and apps aren't touched.")
                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(IsletColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            Group {
                if working {
                    status("Clearing…", done: false)
                } else if pressed && freed > 0 {
                    status("Cleared \(StorageFormat.bytes(freed))", done: true)
                } else if total == 0 {
                    status("Nothing to clear", done: false)
                } else if confirming {
                    VStack(spacing: 8) {
                        Text("Delete \(StorageFormat.bytes(total)) of caches? This can't be undone.")
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(IsletColor.label)
                            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                        HStack(spacing: 8) {
                            wide("Cancel", fill: IsletColor.fill) { confirming = false }
                            wide("Delete", fill: IsletColor.blue) {
                                confirming = false
                                pressed = true
                                for row in rows { center.clear(row.kind) }
                            }
                        }
                    }
                    .transition(.opacity)
                } else {
                    wide("Clear \(StorageFormat.bytes(total)) of Caches", fill: IsletColor.blue) { confirming = true }
                }
            }
            .padding(.top, 10)
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: confirming)
            .animation(.spring(response: 0.3, dampingFraction: 0.86), value: working)
        }
    }

    private func wide(_ title: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(fill == IsletColor.blue ? Color.white : IsletColor.label)
                .frame(maxWidth: .infinity).frame(height: 28)
                .background(Capsule().fill(fill))
                .contentShape(Capsule())
        }
        .buttonStyle(StatsPressStyle(shape: Capsule()))
    }

    private func status(_ text: String, done: Bool) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).monospacedDigit()
            .foregroundStyle(done ? Color(hex: 0x7EE29A) : IsletColor.secondary)
            .frame(maxWidth: .infinity).frame(height: 28)
    }
}

/// One line per kind (not Caches, which has its own card): icon, name, a short line, size, and its page.
private struct KindsCard: View {
    let report: CleanupReport
    let open: (MacStatsPage) -> Void
    @State private var center = StorageCenter.shared
    @State private var confirmEmpty = false

    var body: some View {
        let kinds = StorageKind.all(report).filter { $0.title != "Caches" }
        VStack(spacing: 0) {
            ForEach(kinds) { k in
                if k.title == "Trash" { trash(k) } else { line(k) }
            }
            if report.needsFullDiskAccess && report.trashBytes == nil {
                KindLine(kind: StorageKind(title: "Trash", detail: "Needs Full Disk Access to measure", symbol: "trash.fill",
                                           colour: Color(hex: 0x8E8E93), bytes: 0, kinds: []), size: nil) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(url) }
                } trailing: { Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .bold)).foregroundStyle(IsletColor.tertiary) }
            }
            KindLine(kind: StorageKind(title: "Photos, Messages and iCloud", detail: "macOS manages these itself", symbol: "icloud.fill",
                                       colour: Color(hex: 0x5AC8FA), bytes: 0, kinds: []), size: nil) {
                center.openStorageSettings()
            } trailing: { Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .bold)).foregroundStyle(IsletColor.tertiary) }
        }
        .padding(.vertical, 6).padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .background(IsletCard(shape: RoundedRectangle(cornerRadius: IsletRadius.platter, style: .continuous)))
    }

    private func line(_ k: StorageKind) -> some View {
        // After a Review, the line says where things went.
        let moved = k.kinds.reduce(Int64(0)) { sum, kind in
            if case .movedToTrash(let b) = center.rowState[kind] { return sum + b }
            return sum
        }
        let shown = StorageKind(title: k.title, detail: moved > 0 ? "\(StorageFormat.bytes(moved)) moved to the Trash" : k.detail,
                                symbol: k.symbol, colour: k.colour, bytes: k.bytes, kinds: k.kinds)
        return KindLine(kind: shown, size: k.bytes) {
            if k.kinds.count == 1, let kind = k.kinds.first { open(.review(kind)) } else { open(.appData) }
        } trailing: {
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(IsletColor.tertiary)
        }
    }

    private func trash(_ k: StorageKind) -> some View {
        KindLine(kind: k, size: k.bytes, action: nil) {
            switch center.trashState {
            case .working: StateChip(text: "Emptying…", kind: .busy)
            case .freed(let b) where b > 0: StateChip(text: "Freed \(StorageFormat.bytes(b))", kind: .done)
            default:
                if confirmEmpty {
                    Chip(title: "Empty Trash?", tint: IsletColor.red) { confirmEmpty = false; center.emptyTrash() }
                } else {
                    Chip(title: "Empty", tint: IsletColor.blue) {
                        confirmEmpty = true
                        Task { try? await Task.sleep(for: .seconds(4)); confirmEmpty = false }
                    }
                }
            }
        }
    }
}

/// A line of the kinds list. With an action the whole line is a button and lights up under the pointer.
private struct KindLine<Trailing: View>: View {
    let kind: StorageKind
    let size: Int64?
    let action: (() -> Void)?
    @ViewBuilder let trailing: Trailing

    init(kind: StorageKind, size: Int64?, action: (() -> Void)?, @ViewBuilder trailing: () -> Trailing) {
        self.kind = kind
        self.size = size
        self.action = action
        self.trailing = trailing()
    }

    var body: some View {
        let content = HStack(spacing: 10) {
            KindIcon(kind: kind)
            VStack(alignment: .leading, spacing: 1) {
                Text(kind.title).font(.system(size: 12, weight: .semibold)).foregroundStyle(IsletColor.label).lineLimit(1)
                if !kind.detail.isEmpty {
                    Text(kind.detail).font(.system(size: 10.5, weight: .medium)).foregroundStyle(IsletColor.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let size {
                Text(StorageFormat.bytes(size)).font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.secondary)
            }
            trailing
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .contentShape(Rectangle())
        if let action {
            Button(action: action) { content }
                .buttonStyle(StatsPressStyle(shape: RoundedRectangle(cornerRadius: 8, style: .continuous), scales: false))
        } else {
            content
        }
    }
}

/// App data: simulators, emulators and archives, each with its Review.
struct AppDataPage: View {
    let open: (MacStatsPage) -> Void
    let back: () -> Void
    @State private var center = StorageCenter.shared

    var body: some View {
        let rows = (center.report?.rows ?? []).filter { StorageKind.appData.contains($0.kind) && $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        VStack(alignment: .leading, spacing: IsletSpace.tileGap) {
            PageHeader(title: "App data", trailing: nil, back: back) {
                Text(StorageFormat.bytes(rows.reduce(0) { $0 + $1.bytes })).font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.secondary)
            }
            .padding(.bottom, -10)
            StatsCard {
                Text("Copies apps and developer tools can make or download again.")
                    .font(IsletFont.caption).foregroundStyle(IsletColor.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 4)
                if rows.isEmpty {
                    Text("Nothing here.").font(IsletFont.caption).foregroundStyle(IsletColor.secondary).padding(.vertical, 6)
                }
                ForEach(rows) { row in CleanupRowView(row: row, open: open) }
            }
        }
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
            VStack(spacing: 6) {
                HStack(spacing: 12) {
                    part(StatsInk.apps, "Apps & files", disk.appsAndFiles)
                    part(StatsInk.macOS, "macOS", disk.macOS)
                }
                HStack(spacing: 12) {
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
                .fixedSize()
        }
        .frame(maxWidth: .infinity)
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
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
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
                    Text("\(StorageFormat.bytes(drive.available)) available").font(IsletFont.numbers(IsletFont.caption)).foregroundStyle(IsletColor.secondary)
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
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            ReviewItemRow(item: item, picked: picked.contains(item.id), first: i == 0) {
                                if picked.contains(item.id) { picked.remove(item.id) } else { picked.insert(item.id) }
                            }
                        }
                    }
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
                    VStack(alignment: .leading, spacing: 10) {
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
            }
        }
        .onAppear { entries = StorageCenter.shared.log }
    }
}

/// A card: 12 pt inside, the tile radius, the panel's card fill.
struct StatsCard<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IsletRadius.platter, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(IsletSpace.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(IsletCard(shape: shape))
    }
}
