import AppKit
import SwiftUI

// The parts of an item's own page inside the Wi-Fi and Bluetooth pages (2.0): a network's or a device's details,
// opened from the ⓘ that a row shows under the pointer. Back in the left ear returns to the list; the radio's switch
// stays in the right ear. Shared so both pages look and behave the same.
// Mock-ups: Bluetooth https://claude.ai/artifact/W6U5CzZjpq75HEbNjr12XX, Wi-Fi https://claude.ai/artifact/VtrZ7r2ReAmPcjZFugUjrf

/// A small capsule button on a page: Disconnect, Connect, Forget This Device…, Cancel.
struct DetailPill: View {
    enum Role { case normal, prominent, destructive, destructiveTinted }
    var title: String
    var role: Role = .normal
    var action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.isletPress)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 9).frame(height: 20)
            .background(Capsule().fill(fill))
            .contentShape(Capsule())
    }

    private var foreground: Color {
        switch role {
        case .normal: IsletColor.label
        case .prominent, .destructive: .white
        case .destructiveTinted: IsletColor.redText
        }
    }

    private var fill: Color {
        switch role {
        case .normal: Color.white.opacity(0.12)
        case .prominent: IsletColor.blue
        case .destructive: IsletColor.red
        case .destructiveTinted: IsletColor.red.opacity(0.22)
        }
    }
}

/// The ⓘ at the end of a row, shown while the pointer is on the row (`DetailRow.info`): opens the item's page.
struct DetailInfoButton: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "info.circle").font(.system(size: 14, weight: .regular))
                .foregroundStyle(IsletColor.secondary).frame(width: 20, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.isletPress)
        .help("Details")
        .accessibilityLabel("Details")
    }
}

/// The top of an item's page: its icon large, its name, a status line, and room under them (a device's batteries).
struct DetailHero<Icon: View, Extra: View>: View {
    var title: String
    var subtitle: String
    @ViewBuilder var icon: () -> Icon
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: IsletRadius.md, style: .continuous).fill(IsletColor.fill)
                icon().font(.system(size: 24, weight: .regular)).foregroundStyle(IsletColor.label)
            }
            .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(IsletFont.title).foregroundStyle(IsletColor.label).lineLimit(1)
                Text(subtitle).font(IsletFont.caption).foregroundStyle(IsletColor.secondary).lineLimit(1)
                extra().padding(.top, 3)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 6)
    }
}

extension DetailHero where Extra == EmptyView {
    init(title: String, subtitle: String, @ViewBuilder icon: @escaping () -> Icon) {
        self.init(title: title, subtitle: subtitle, icon: icon, extra: { EmptyView() })
    }
}

/// A destructive step asked about inside the page (never an alert, which would take focus from the notch): what will
/// happen, Cancel, and the red button.
struct DetailConfirmCard: View {
    var title: String
    var message: String
    var confirm: String
    var busy = false
    var cancel: () -> Void
    var action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IsletRadius.md, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(IsletColor.label).lineLimit(2)
            Text(message).font(.system(size: 11.5)).foregroundStyle(IsletColor.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                DetailPill(title: "Cancel", action: cancel)
                DetailPill(title: confirm, role: .destructive, action: action).disabled(busy)
            }
        }
        .padding(14)
        .background(IsletCard(shape: shape))
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }
}

/// A switch on its own card under the hero (Wi-Fi's Auto-Join): a title, an optional line under it, the switch.
struct DetailSwitchCard: View {
    var title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IsletRadius.sm, style: .continuous)
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(IsletFont.body).foregroundStyle(IsletColor.label)
                if let subtitle { Text(subtitle).font(IsletFont.caption).foregroundStyle(IsletColor.tertiary).lineLimit(1) }
            }
            Spacer(minLength: 6)
            Toggle("", isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(IsletColor.green)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(IsletCard(shape: shape))
        .padding(.horizontal, 8)
    }
}

/// An item's facts (firmware, address, IP, DNS…), label on the left and value on the right, in one or two columns.
/// Clicking a value copies it and says "Copied" in its place for a moment.
struct DetailFacts: View {
    struct Fact: Identifiable, Equatable {
        var label: String
        var value: String
        var id: String { label }
    }
    var facts: [Fact]
    var columns = 1
    @State private var copied: String?

    var body: some View {
        let shown = facts.filter { !$0.value.isEmpty }
        let perColumn = Int((Double(shown.count) / Double(max(columns, 1))).rounded(.up))
        HStack(alignment: .top, spacing: 18) {
            ForEach(0..<max(columns, 1), id: \.self) { c in
                let slice = Array(shown.dropFirst(c * perColumn).prefix(perColumn))
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                    ForEach(slice) { f in
                        GridRow {
                            Text(f.label).foregroundStyle(IsletColor.tertiary).lineLimit(1)
                            Button { copy(f) } label: {
                                Text(copied == f.id ? "Copied" : f.value)
                                    .foregroundStyle(copied == f.id ? IsletColor.green : IsletColor.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                                    .contentShape(Rectangle())
                                    .contentTransition(.opacity)
                            }
                            .buttonStyle(.isletPress)
                            .help("Click to copy")
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .font(IsletFont.numbers(.system(size: 11)))
        .padding(.horizontal, 8).padding(.top, 6)
        .animation(.easeOut(duration: 0.15), value: copied)
    }

    private func copy(_ f: Fact) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(f.value, forType: .string)
        copied = f.id
        Task { try? await Task.sleep(for: .seconds(1.2)); if copied == f.id { copied = nil } }
    }
}
