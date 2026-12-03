import SwiftUI

// The 2.0 design language (docs/DESIGN.md "Design language"). Every text, colour, corner and gap in the island, the
// panels and the pages comes from here, so the whole app reads as one. Settings and onboarding keep macOS's own
// styles. Mockup: https://claude.ai/artifact/TaWzpPksk9wjXdfqXzyvam

/// Six text sizes, all SF Pro. Numbers use monospaced digits so they don't jitter as they change.
enum IsletFont {
    /// 22 semibold: big readings (battery %, time to full on a page).
    static let display = Font.system(size: 22, weight: .semibold)
    /// 15 semibold: panel headings, the song's title in the panel.
    static let title = Font.system(size: 15, weight: .semibold)
    /// 13 semibold: everything in the compact island (wings, wide bar, chin).
    static let headline = Font.system(size: 13, weight: .semibold)
    /// 12 medium: tile and row titles.
    static let body = Font.system(size: 12, weight: .medium)
    /// 11 medium: notes, subtitles, captions.
    static let caption = Font.system(size: 11, weight: .medium)
    /// 10 semibold, small caps with tracking (`.islabel()`): section labels.
    static let label = Font.system(size: 10, weight: .semibold)

    /// The same sizes with monospaced digits, for anything that shows a changing number.
    static func numbers(_ font: Font) -> Font { font.monospacedDigit() }
}

extension View {
    /// A section label: Label size, uppercase, a little tracking, tertiary.
    func isletSectionLabel() -> some View {
        self.font(IsletFont.label).textCase(.uppercase).tracking(0.6).foregroundStyle(IsletColor.tertiary)
    }
}

/// Text and fills are white at set strengths, so they read the same on solid black and on glass. Accents are macOS's
/// own dark-mode system colours, each with one meaning everywhere.
enum IsletColor {
    // Text
    static let label = Color(hex: 0xF5F5F7)
    static let secondary = Color(.sRGB, red: 235 / 255, green: 235 / 255, blue: 245 / 255, opacity: 0.62)
    static let tertiary = Color(.sRGB, red: 235 / 255, green: 235 / 255, blue: 245 / 255, opacity: 0.40)

    // Fills (tiles, chips, buttons, rows)
    static let fill = Color.white.opacity(0.08)
    static let fillHover = Color.white.opacity(0.12)
    static let fillPressed = Color.white.opacity(0.18)
    static let separator = Color.white.opacity(0.10)

    // Accents, one job each
    /// On, selected, interactive.
    static let blue = Color(hex: 0x0A84FF)
    /// Charging, playing, success, unlock.
    static let green = Color(hex: 0x32D74B)
    /// Caution, Low Power.
    static let yellow = Color(hex: 0xFFD60A)
    /// Orange: Low Power's menu bar battery only where macOS uses it.
    static let orange = Color(hex: 0xFF9F0A)
    /// Critical, error.
    static let red = Color(hex: 0xFF453A)
    /// Red text on black (brighter than `red` for contrast).
    static let redText = Color(hex: 0xFF6961)
    /// Focus.
    static let indigo = Color(hex: 0x5E5CE6)
    /// GPU, upload.
    static let purple = Color(hex: 0xBF5AF2)
    /// Face scan, memory.
    static let cyan = Color(hex: 0x64D2FF)
    /// Shazam, music.
    static let pink = Color(hex: 0xFF375F)
}

/// Corner radii. A shape inside another uses the outer radius minus the gap between them (`concentric`).
enum IsletRadius {
    /// Artwork in the wings, chips.
    static let xs: CGFloat = 6
    /// Rows, buttons, artwork in the chin.
    static let sm: CGFloat = 10
    /// Tiles.
    static let md: CGFloat = 14
    /// Tiles in the menu bar panels: the panel's 24 pt corner less its 12 pt inset, so the corners nest.
    static let platter: CGFloat = 12
    /// Cards (notifications, the AirPods card).
    static let lg: CGFloat = 20

    /// The radius for a shape inset `gap` inside one with radius `outer`, never below `xs`.
    static func concentric(_ outer: CGFloat, inset gap: CGFloat) -> CGFloat { max(xs, outer - gap) }
}

/// A 4 pt grid.
enum IsletSpace {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24

    /// The panel's content inset from its edges.
    static let panelInset: CGFloat = 16
    /// Between tiles.
    static let tileGap: CGFloat = 8
    /// A Control Center style row.
    static let rowHeight: CGFloat = 34
    /// Icon circles: rows and tiles.
    static let rowIcon: CGFloat = 24
    static let tileIcon: CGFloat = 28
}
