import SwiftUI

/// A release's notes (its CHANGELOG.md section, as published on GitHub), read once: the blocks to show them in full,
/// and what the update page and Settings' card pick out of them.
struct ReleaseNotes: Equatable {
    enum Kind: Equatable { case heading, paragraph, bullet(Int) }
    struct Block: Equatable { var kind: Kind; var text: String }

    let blocks: [Block]
    /// The paragraph the newest version's notes open with; nil when they start straight with a list.
    let summary: String?
    /// What each change is called: the bold words its line starts with, else the line itself.
    let changes: [String]
    let fixes: [String]

    /// How many changes the update page lists.
    static let shown = 4

    var isEmpty: Bool { blocks.isEmpty }
    /// The first few changes, or the first few fixes when a release has nothing else.
    var highlights: [String] { Array((changes.isEmpty ? fixes : changes).prefix(Self.shown)) }
    var highlightsTitle: String { changes.isEmpty && !fixes.isEmpty ? "FIXED" : "WHAT'S NEW" }

    /// What the highlights leave out: "2 more and 2 fixes". Nil when they are everything.
    var rest: String? {
        let more = max((changes.isEmpty ? fixes : changes).count - Self.shown, 0)
        var parts: [String] = []
        if more > 0 { parts.append("\(more) more") }
        if !changes.isEmpty, !fixes.isEmpty { parts.append(fixes.count == 1 ? "1 fix" : "\(fixes.count) fixes") }
        return parts.isEmpty ? nil : parts.joined(separator: " and ")
    }

    init(_ notes: String) {
        blocks = Self.parse(notes)
        var summary: String?, changes: [String] = [], fixes: [String] = []
        var inFixes = false, listed = false
        for b in blocks {
            switch b.kind {
            case .heading:
                inFixes = b.text.lowercased().hasPrefix("fix")
            case .paragraph:
                if summary == nil, !listed { summary = b.text }
            case .bullet(let level):
                listed = true
                guard level == 0 else { continue }
                if inFixes { fixes.append(Self.name(b.text)) } else { changes.append(Self.name(b.text)) }
            }
        }
        self.summary = summary.map(Self.plain)
        self.changes = changes
        self.fixes = fixes
    }

    /// "**Copy sign-in codes.** A notification…" → "Copy sign-in codes".
    private static func name(_ bullet: String) -> String {
        var s = bullet
        if s.hasPrefix("**"), let end = s.dropFirst(2).range(of: "**") { s = String(s[s.index(s.startIndex, offsetBy: 2)..<end.lowerBound]) }
        s = plain(s)
        return s.hasSuffix(".") ? String(s.dropLast()) : s
    }

    private static func plain(_ s: String) -> String { String(inline(s).characters) }

    static func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    /// The Markdown CHANGELOG.md uses: bold headings, nested "- " lists, hard-wrapped lines.
    private static func parse(_ notes: String) -> [Block] {
        var out: [Block] = []
        var open = false // a block that wrapped lines continue
        for raw in notes.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " }.count
            if trimmed.isEmpty { open = false; continue }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                out.append(Block(kind: .bullet(indent / 2), text: String(trimmed.dropFirst(2)))); open = true
            } else if trimmed.hasPrefix("#") {
                out.append(Block(kind: .heading, text: trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces))); open = false
            } else if trimmed.hasPrefix("**") && trimmed.hasSuffix("**") && !open {
                out.append(Block(kind: .heading, text: String(trimmed.dropFirst(2).dropLast(2)))); open = false
            } else if open, !out.isEmpty {
                out[out.count - 1].text += " " + trimmed
            } else {
                out.append(Block(kind: .paragraph, text: trimmed)); open = true
            }
        }
        return out
    }
}

/// The notes in full: the release notes window, and Settings' Updates page.
struct ReleaseNotesText: View {
    let notes: ReleaseNotes

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(notes.blocks.enumerated()), id: \.offset) { _, b in
                switch b.kind {
                case .heading:
                    Text(ReleaseNotes.inline(b.text)).font(.headline).padding(.top, 6)
                case .paragraph:
                    Text(ReleaseNotes.inline(b.text)).fixedSize(horizontal: false, vertical: true)
                case .bullet(let level):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(level == 0 ? "•" : "◦").foregroundStyle(.secondary)
                        Text(ReleaseNotes.inline(b.text)).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(level) * 18)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
