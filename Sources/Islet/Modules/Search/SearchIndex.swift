import AppKit
import Contacts

/// What a contact can be asked to do: from their quick buttons, or by typing it ("call mom").
enum ContactAction: String, CaseIterable {
    case message, call, faceTime, email

    var verb: String {
        switch self {
        case .message: "Message"
        case .call: "Call"
        case .faceTime: "FaceTime"
        case .email: "Email"
        }
    }

    var symbol: String {
        switch self {
        case .message: "message.fill"
        case .call: "phone.fill"
        case .faceTime: "video.fill"
        case .email: "envelope.fill"
        }
    }

    /// Words that ask for it at the start of a search.
    static let words: [String: ContactAction] = [
        "call": .call, "phone": .call, "ring": .call,
        "text": .message, "message": .message, "msg": .message, "imessage": .message, "sms": .message,
        "facetime": .faceTime, "ft": .faceTime, "video": .faceTime,
        "email": .email, "mail": .email, "e-mail": .email,
    ]

    /// "call mom" -> (.call, "mom"). Nil unless a known word is followed by at least one letter of a name.
    static func parse(_ text: String) -> (ContactAction, String)? {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard let space = t.firstIndex(of: " ") else { return nil }
        let rest = t[space...].trimmingCharacters(in: .whitespaces)
        guard let a = words[t[..<space].lowercased()], !rest.isEmpty else { return nil }
        return (a, rest)
    }
}

/// One row search can show (DESIGN.md "Search").
struct SearchItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case app, contact, shortcut, file, setting, calc, siri, spotlight, web
        /// 2.0: a typed control ("wifi off"), a jump to a Stats page ("storage"), a unit or date answer, and an Xcode
        /// project, workspace or Swift package (opens in Xcode).
        case command, stats, answer, project
    }
    /// "kind:identity". Also the key Islet remembers opened results by.
    var id: String
    var kind: Kind
    var name: String
    /// A file's folder (shown on the right), a Shortcut's identifier, the sum for an answer.
    var detail = ""
    var url: URL?
    /// Positions in `name` that matched, drawn brighter.
    var marks: [Int] = []
    var score = 0.0
    /// When it was last opened (the system's record for apps and files), for ranking and the recent row.
    var lastUsed: Date?
    /// A contact's other names to match on (nickname, company).
    var aliases: [String] = []
    /// A contact's number for calls and texts (their iPhone or mobile first) and email, and all of their numbers and
    /// emails (to find a conversation with them).
    var phone: String?
    var email: String?
    var handles: [String] = []
    /// "Call Mom": a contact with what to do on Return.
    var action: ContactAction?
    /// A typed control or Stats jump, and how its row draws: a symbol on a circle in `tint` (grey when nil), a small
    /// switch showing what it will be (`toggle`), or a level bar (`level`, 0...1).
    var command: SearchCommand?
    var symbol: String?
    var tint: UInt32?
    var toggle: Bool?
    var level: Double?
    /// What a typed control's row turns into when Return does it (the switch flips, the level slides).
    var target: CommandLook?
    /// How a typed control draws now.
    var look: CommandLook? { symbol.map { CommandLook(symbol: $0, tint: tint, toggle: toggle, level: level) } }
    /// A unit or date answer.
    var answer: SearchAnswer?
    /// A project: "Xcode project", "Xcode workspace" or "Swift package".
    var projectKind: String?

    /// What this contact can do with what's saved for them: calls need a number; texts and FaceTime a number or an
    /// email (iMessage); email an email.
    var contactActions: [ContactAction] {
        guard kind == .contact else { return [] }
        return ContactAction.allCases.filter { a in
            switch a {
            case .message, .faceTime: phone != nil || email != nil
            case .call: phone != nil
            case .email: email != nil
            }
        }
    }

    /// The kind under a top hit.
    var kindLabel: String {
        switch kind {
        case .app: "Application"
        case .shortcut: "Shortcut"
        case .file: SearchIndex.shortPath(detail)
        case .contact:
            if let action { action == .email ? (email ?? "") : (action == .call ? (phone ?? "") : (phone ?? email ?? "")) }
            else { detail.isEmpty ? "Contact" : detail }
        case .setting: "System Settings"
        case .calc: "Calculator"
        case .command, .stats: detail
        case .answer: answer?.kind == .date ? "Date" : "Conversion"
        case .project: "\(projectKind ?? "Xcode project") · \(SearchIndex.shortPath(detail))"
        case .siri: detail.isEmpty ? "Type what to ask" : "“\(detail)” · answers in Spotlight"
        case .spotlight, .web: ""
        }
    }
}

/// How a typed control draws: its symbol on a circle in `tint` (grey when nil), and a switch or a level bar.
struct CommandLook: Equatable {
    var symbol: String
    var tint: UInt32? = nil
    var toggle: Bool? = nil
    var level: Double? = nil
}

/// Matching and ranking (DESIGN.md "Search", "Matching"): a word's start beats the middle of a word, which beats the
/// letters in order (from three letters). Ties go to what was opened most recently.
enum SearchMatch {
    static func match(_ name: String, _ query: [String]) -> (score: Double, marks: [Int])? {
        guard !query.isEmpty else { return nil }
        let n = name.map { $0.lowercased() }
        let q = query
        func matches(at i: Int) -> Bool {
            guard i + q.count <= n.count else { return false }
            for j in 0..<q.count where n[i + j] != q[j] { return false }
            return true
        }
        func isWordStart(_ i: Int) -> Bool {
            i == 0 || !(n[i - 1].first?.isLetter ?? false || n[i - 1].first?.isNumber ?? false)
        }
        if matches(at: 0) { return (100 - Double(n.count - q.count) * 0.3, Array(0..<q.count)) }
        var firstInside: Int?
        if n.count > q.count {
            for i in 1...(n.count - q.count) where matches(at: i) {
                if isWordStart(i) { return (82 - Double(i) * 0.2, Array(i..<(i + q.count))) }
                if firstInside == nil { firstInside = i }
            }
        }
        if let i = firstInside { return (62 - Double(i) * 0.3, Array(i..<(i + q.count))) }
        let letters = q.filter { $0 != " " }
        guard letters.count >= 3 else { return nil }
        // Letters in order count only from the start of a word ("xcd" finds Xcode; "mom" doesn't find "System
        // Information" from the m in the middle of "System").
        guard let first = letters.first, let start = (0..<n.count).first(where: { n[$0] == first && isWordStart($0) }) else { return nil }
        var pos = start, last = -1, gaps = 0
        var marks: [Int] = []
        for ch in letters {
            guard let j = (pos..<n.count).first(where: { n[$0] == ch }) else { return nil }
            if last >= 0 { gaps += j - last - 1 }
            marks.append(j); last = j; pos = j + 1
        }
        let s = 42 - Double(gaps) * 1.6 - Double(marks[0]) * 0.6
        return s > 18 ? (s, marks) : nil
    }

    static func query(_ text: String) -> [String] { text.trimmingCharacters(in: .whitespaces).map { $0.lowercased() } }

    /// Up to 14 for something used today, fading over a couple of weeks.
    static func recency(_ d: Date?) -> Double {
        guard let d else { return 0 }
        let days = max(0, Date().timeIntervalSince(d) / 86_400)
        return 14 * exp(-days / 14)
    }
}

/// A sum typed into search ("12*7.5", "(3+4)/2", "15% * 80"): a small parser, never `eval` or `NSExpression`.
enum SearchCalculator {
    static func evaluate(_ raw: String) -> Double? {
        let src = Array(raw.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "x", with: "*").replacingOccurrences(of: ",", with: "")
            .filter { !$0.isWhitespace })
        let allowed = Set("0123456789.+-*/()^%")
        // The parser recurses per bracket and sign: a pasted wall of "(" or "-" must not run out of stack.
        guard src.count <= 200 else { return nil }
        guard !src.isEmpty, src.allSatisfy({ allowed.contains($0) }), src.contains(where: \.isNumber) else { return nil }
        // At least one operator between two numbers, so "12" or "-4" alone isn't a sum.
        let ops = Set("+-*/^")
        guard src.indices.dropFirst().contains(where: { ops.contains(src[$0]) && (src[$0 - 1].isNumber || src[$0 - 1] == ")" || src[$0 - 1] == "%") })
        else { return nil }
        var i = 0
        func peek() -> Character? { i < src.count ? src[i] : nil }
        func number() throws -> Double {
            if peek() == "(" {
                i += 1; let v = try add()
                guard peek() == ")" else { throw CalcError.bad }
                i += 1; return try percent(v)
            }
            if peek() == "-" { i += 1; return -(try number()) }
            let start = i
            while let c = peek(), c.isNumber || c == "." { i += 1 }
            guard i > start, let v = Double(String(src[start..<i])) else { throw CalcError.bad }
            return try percent(v)
        }
        func percent(_ v: Double) throws -> Double {
            if peek() == "%" { i += 1; return v / 100 }
            return v
        }
        func power() throws -> Double {
            let b = try number()
            if peek() == "^" { i += 1; return pow(b, try power()) }
            return b
        }
        func mul() throws -> Double {
            var v = try power()
            while let c = peek(), c == "*" || c == "/" { i += 1; let r = try power(); v = c == "*" ? v * r : v / r }
            return v
        }
        func add() throws -> Double {
            var v = try mul()
            while let c = peek(), c == "+" || c == "-" { i += 1; let r = try mul(); v = c == "+" ? v + r : v - r }
            return v
        }
        guard let v = try? add(), i == src.count, v.isFinite else { return nil }
        return v
    }

    static func format(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 8
        f.usesGroupingSeparator = true
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    private enum CalcError: Error { case bad }
}

/// Where results come from (RESEARCH.md Q39-Q43): the app folders, the Spotlight index for files, the `shortcuts` tool,
/// and Islet's own list of System Settings pages.
@MainActor
final class SearchIndex {
    private(set) var apps: [SearchItem] = []
    /// Contacts or Shortcuts finished loading (in the background): results typed before then are run again.
    var onLoad: (() -> Void)?
    private(set) var shortcuts: [SearchItem] = []
    private var appsLoaded: Date?
    private var shortcutsLoaded: Date?
    private var shortcutsRunning = false
    private var iconCache: [String: NSImage] = [:]
    private var noPhoto: Set<String> = []

    // MARK: Apps

    /// Lists the app folders (1 ms) and reads when each was last opened. Cheap enough to do on every opening, at most
    /// once a minute.
    func refreshApps() {
        if let l = appsLoaded, Date().timeIntervalSince(l) < 60 { return }
        appsLoaded = Date()
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var dirs = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", home + "/Applications"]
        // Apps one folder down (a suite installed in its own folder).
        for d in ["/Applications", home + "/Applications"] {
            for sub in (try? fm.contentsOfDirectory(atPath: d)) ?? [] where !sub.hasSuffix(".app") && !sub.hasPrefix(".") && sub != "Utilities" {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: d + "/" + sub, isDirectory: &isDir), isDir.boolValue { dirs.append(d + "/" + sub) }
            }
        }
        var seen = Set<String>()
        var found: [URL] = [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]
        for d in dirs {
            for name in (try? fm.contentsOfDirectory(atPath: d)) ?? [] where name.hasSuffix(".app") {
                found.append(URL(fileURLWithPath: d + "/" + name))
            }
        }
        let me = Bundle.main.bundleURL.standardizedFileURL
        apps = found.compactMap { url in
            guard url.standardizedFileURL != me else { return nil }
            var name = fm.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            guard seen.insert(name.lowercased()).inserted else { return nil }
            let used = MDItemCreateWithURL(nil, url as CFURL).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) as? Date }
            return SearchItem(id: "app:" + url.path, kind: .app, name: name, url: url, lastUsed: used)
        }
    }

    /// The empty field's row: the 7 most recently opened apps.
    func recentApps(remembered: [String: Date]) -> [SearchItem] {
        apps.sorted { last($0, remembered) > last($1, remembered) }.prefix(7).map { $0 }
    }

    private func last(_ item: SearchItem, _ remembered: [String: Date]) -> Date {
        max(item.lastUsed ?? .distantPast, remembered[item.id] ?? .distantPast)
    }

    // MARK: Shortcuts

    /// `shortcuts list --show-identifiers` (about 60 ms), off the main thread, at most once a minute.
    func refreshShortcuts() {
        if let l = shortcutsLoaded, Date().timeIntervalSince(l) < 60 { return }
        guard !shortcutsRunning else { return }
        shortcutsRunning = true
        shortcutsLoaded = Date()
        Task.detached(priority: .userInitiated) {
            // A hung Shortcuts helper is stopped after 5 s instead of holding a thread for good.
            let lines = Self.run("/usr/bin/shortcuts", ["list", "--show-identifiers"], timeout: 5)
            let items: [SearchItem] = lines.split(separator: "\n").compactMap { line in
                // "Name (8C1D…-UUID)"
                guard line.hasSuffix(")"), let open = line.range(of: " (", options: .backwards) else { return nil }
                let name = String(line[..<open.lowerBound])
                let id = String(line[open.upperBound..<line.index(before: line.endIndex)])
                return SearchItem(id: "shortcut:" + id, kind: .shortcut, name: name, detail: id)
            }
            await MainActor.run { [weak self] in self?.shortcutsRunning = false; self?.shortcuts = items; self?.onLoad?() }
        }
    }

    nonisolated static func run(_ path: String, _ args: [String], timeout: TimeInterval? = nil) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return "" }
        if let timeout { DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Contacts

    private(set) var contacts: [SearchItem] = []
    private var contactsLoaded: Date?

    /// Your contacts (Islet already has Contacts access for Messages' names), off the main thread, at most once a minute.
    /// Nothing without that permission. Return opens the person in Contacts (`addressbook://<id>`).
    func refreshContacts() {
        guard ContactNames.allowed() else { contacts = []; return }
        if let l = contactsLoaded, Date().timeIntervalSince(l) < 60 { return }
        contactsLoaded = Date()
        Task.detached(priority: .userInitiated) {
            let items = Self.loadContacts()
            await MainActor.run { [weak self] in self?.contacts = items; self?.onLoad?() }
        }
    }

    nonisolated private static func loadContacts() -> [SearchItem] {
        let keys: [CNKeyDescriptor] = [CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                                       CNContactNicknameKey as CNKeyDescriptor, CNContactOrganizationNameKey as CNKeyDescriptor,
                                       CNContactIdentifierKey as CNKeyDescriptor,
                                       CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor]
        let preferred = [CNLabelPhoneNumberiPhone, CNLabelPhoneNumberMobile, CNLabelPhoneNumberMain]
        var out: [SearchItem] = []
        try? CNContactStore().enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in
            let full = CNContactFormatter.string(from: c, style: .fullName) ?? ""
            let name = full.isEmpty ? c.organizationName : full
            guard !name.isEmpty else { return }
            let company = full.isEmpty ? "" : c.organizationName
            let phones = c.phoneNumbers
            let phone = (preferred.lazy.compactMap { label in phones.first { $0.label == label } }.first ?? phones.first)?.value.stringValue
            let emails = c.emailAddresses.map { $0.value as String }
            out.append(SearchItem(id: "contact:" + c.identifier, kind: .contact, name: name, detail: company,
                                  url: URL(string: "addressbook://" + c.identifier),
                                  aliases: [c.nickname, company].filter { !$0.isEmpty },
                                  phone: phone, email: emails.first, handles: phones.map { $0.value.stringValue } + emails))
        }
        return out
    }

    // MARK: System Settings pages

    struct SettingsPage { let name: String; let pane: String; let symbol: String; let color: UInt32 }

    /// System Settings pages by name. Several names can open the same page.
    static let settingsPages: [SettingsPage] = [
        .init(name: "Wi-Fi", pane: "com.apple.wifi-settings-extension", symbol: "wifi", color: 0x0A84FF),
        .init(name: "Bluetooth", pane: "com.apple.BluetoothSettings", symbol: "dot.radiowaves.left.and.right", color: 0x0A84FF),
        .init(name: "Network", pane: "com.apple.Network-Settings.extension", symbol: "network", color: 0x0A84FF),
        .init(name: "VPN", pane: "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension", symbol: "network.badge.shield.half.filled", color: 0x0A84FF),
        .init(name: "Notifications", pane: "com.apple.Notifications-Settings.extension", symbol: "bell.badge.fill", color: 0xFF453A),
        .init(name: "Sound", pane: "com.apple.Sound-Settings.extension", symbol: "speaker.wave.2.fill", color: 0xFF375F),
        .init(name: "Focus", pane: "com.apple.Focus-Settings.extension", symbol: "moon.fill", color: 0x5E5CE6),
        .init(name: "Screen Time", pane: "com.apple.Screen-Time-Settings.extension", symbol: "hourglass", color: 0x5E5CE6),
        .init(name: "General", pane: "com.apple.systempreferences.GeneralSettings", symbol: "gearshape.fill", color: 0x8E8E93),
        .init(name: "Software Update", pane: "com.apple.Software-Update-Settings.extension", symbol: "arrow.triangle.2.circlepath", color: 0x8E8E93),
        .init(name: "Storage", pane: "com.apple.settings.Storage", symbol: "internaldrive.fill", color: 0x8E8E93),
        .init(name: "Date & Time", pane: "com.apple.Date-Time-Settings.extension", symbol: "clock.fill", color: 0x8E8E93),
        .init(name: "Sharing", pane: "com.apple.Sharing-Settings.extension", symbol: "person.2.fill", color: 0x8E8E93),
        .init(name: "Login Items", pane: "com.apple.LoginItems-Settings.extension", symbol: "list.bullet", color: 0x8E8E93),
        .init(name: "Time Machine", pane: "com.apple.Time-Machine-Settings.extension", symbol: "clock.arrow.circlepath", color: 0x30D158),
        .init(name: "Appearance", pane: "com.apple.Appearance-Settings.extension", symbol: "circle.lefthalf.filled", color: 0x1C1C1E),
        .init(name: "Accessibility", pane: "com.apple.Accessibility-Settings.extension", symbol: "accessibility", color: 0x0A84FF),
        .init(name: "Control Center", pane: "com.apple.ControlCenter-Settings.extension", symbol: "switch.2", color: 0x8E8E93),
        .init(name: "Desktop & Dock", pane: "com.apple.Desktop-Settings.extension", symbol: "dock.rectangle", color: 0x1C1C1E),
        .init(name: "Displays", pane: "com.apple.Displays-Settings.extension", symbol: "sun.max.fill", color: 0x0A84FF),
        .init(name: "Wallpaper", pane: "com.apple.Wallpaper-Settings.extension", symbol: "photo.fill", color: 0x64D2FF),
        .init(name: "Battery", pane: "com.apple.Battery-Settings.extension", symbol: "battery.100percent", color: 0x30D158),
        .init(name: "Lock Screen", pane: "com.apple.Lock-Screen-Settings.extension", symbol: "lock.fill", color: 0x1C1C1E),
        .init(name: "Touch ID & Password", pane: "com.apple.Touch-ID-Settings.extension", symbol: "touchid", color: 0xFF453A),
        .init(name: "Users & Groups", pane: "com.apple.Users-Groups-Settings.extension", symbol: "person.2.fill", color: 0x0A84FF),
        .init(name: "Passwords", pane: "com.apple.Passwords-Settings.extension", symbol: "key.fill", color: 0x8E8E93),
        .init(name: "Internet Accounts", pane: "com.apple.Internet-Accounts-Settings.extension", symbol: "at", color: 0x0A84FF),
        .init(name: "Privacy & Security", pane: "com.apple.settings.PrivacySecurity.extension", symbol: "hand.raised.fill", color: 0x0A84FF),
        .init(name: "Keyboard", pane: "com.apple.Keyboard-Settings.extension", symbol: "keyboard.fill", color: 0x8E8E93),
        .init(name: "Keyboard Shortcuts", pane: "com.apple.Keyboard-Settings.extension", symbol: "command", color: 0x8E8E93),
        .init(name: "Trackpad", pane: "com.apple.Trackpad-Settings.extension", symbol: "rectangle.and.hand.point.up.left.fill", color: 0x8E8E93),
        .init(name: "Mouse", pane: "com.apple.Mouse-Settings.extension", symbol: "computermouse.fill", color: 0x8E8E93),
        .init(name: "Printers & Scanners", pane: "com.apple.Print-Scan-Settings.extension", symbol: "printer.fill", color: 0x8E8E93),
        .init(name: "Spotlight", pane: "com.apple.Spotlight-Settings.extension", symbol: "magnifyingglass", color: 0x8E8E93),
    ]

    static func settingsItems() -> [SearchItem] {
        settingsPages.map { p in
            SearchItem(id: "setting:" + p.name, kind: .setting, name: p.name, url: URL(string: "x-apple.systempreferences:" + p.pane))
        }
    }

    static func page(named name: String) -> SettingsPage? { settingsPages.first { $0.name == name } }

    // MARK: Icons

    func icon(for item: SearchItem) -> NSImage? {
        if item.kind == .contact {
            // Their photo is read from Contacts when first shown, not kept for everyone.
            if let i = iconCache[item.id] { return i }
            if noPhoto.contains(item.id) || !ContactNames.allowed() { return nil }
            let id = String(item.id.dropFirst("contact:".count))
            guard let c = try? CNContactStore().unifiedContact(withIdentifier: id, keysToFetch: [CNContactThumbnailImageDataKey as CNKeyDescriptor]),
                  let d = c.thumbnailImageData, let i = NSImage(data: d) else { noPhoto.insert(item.id); return nil }
            if iconCache.count > 400 { iconCache.removeAll() }
            iconCache[item.id] = i
            return i
        }
        guard let url = item.url, item.kind == .app || item.kind == .file || item.kind == .project else { return nil }
        if let i = iconCache[url.path] { return i }
        let i = NSWorkspace.shared.icon(forFile: url.path)
        if iconCache.count > 400 { iconCache.removeAll() }
        iconCache[url.path] = i
        return i
    }

    static let calculatorURL = URL(fileURLWithPath: "/System/Applications/Calculator.app")

    /// "~/Documents/GitHub/islet/docs", cut in the middle when long.
    nonisolated static func shortPath(_ folder: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var p = folder.hasPrefix(home) ? "~" + folder.dropFirst(home.count) : folder
        if p.count > 34 { p = String(p.prefix(13)) + "…" + String(p.suffix(20)) }
        return p
    }
}

/// Files from the Spotlight index (RESEARCH.md Q40, Q41): one query per change of the text, the previous one stopped.
/// Two letters or more; `~/Library`, hidden folders and the insides of bundles are left out.
@MainActor
final class SearchFiles {
    private var query: NSMetadataQuery?
    private var observer: NSObjectProtocol?
    /// Called with the files found for `text` (already filtered), newest first.
    var onResults: ((String, [SearchItem]) -> Void)?

    func search(_ text: String) {
        stop()
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { onResults?(t, []); return }
        let q = NSMetadataQuery()
        let escaped = t.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "*", with: "\\*").replacingOccurrences(of: "?", with: "\\?")
        q.predicate = NSPredicate(format: "kMDItemFSName LIKE[cd] %@ AND kMDItemContentType != 'com.apple.application-bundle'", "*\(escaped)*")
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        q.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        generation += 1
        let gen = generation
        observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finished(gen, t) }
        }
        query = q
        q.start()
    }

    private var generation = 0

    private func finished(_ gen: Int, _ text: String) {
        guard gen == generation, let q = query else { return }
        q.disableUpdates()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let library = home + "/Library/"
        var items: [SearchItem] = []
        // The filters below drop a lot (Library, build folders): look through up to 4000 until 200 are kept.
        for i in 0..<min(q.resultCount, 4000) {
            guard let m = q.result(at: i) as? NSMetadataItem, let path = m.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            if path.hasPrefix(library) || path.contains("/.") || Self.skipped.contains(where: path.contains) { continue }
            let url = URL(fileURLWithPath: path)
            let used = m.value(forAttribute: "kMDItemLastUsedDate") as? Date
            var item = SearchItem(id: "file:" + path, kind: .file, name: url.lastPathComponent,
                                  detail: url.deletingLastPathComponent().path, url: url, lastUsed: used)
            // Deep in a folder tree (a project's sources) counts for less than near the top of home.
            let depth = path.dropFirst(home.count).filter { $0 == "/" }.count
            item.score = -Double(max(0, depth - 3)) * 1.5
            if let project = SearchProjects.kind(of: url) {
                // An Xcode project is its own kind, named without ".xcodeproj", and opens in Xcode.
                item.kind = .project
                item.id = "project:" + path
                item.name = url.deletingPathExtension().lastPathComponent
                item.projectKind = project
                item.score = 0
            }
            items.append(item)
            if items.count >= 200 { break }
        }
        stop()
        onResults?(text, items)
    }

    /// Inside bundles, and the build and dependency folders of code projects: never what someone searches for.
    static let skipped = [".app/", ".bundle/", ".framework/", ".photoslibrary/", ".xcodeproj/", ".xcworkspace/",
                                  "/node_modules/", "/Pods/", "/DerivedData/", "/site-packages/", "/__pycache__/",
                                  "/venv/", "/vendor/", "/dist/", "/build/", "/target/", "/.build/"]

    func stop() {
        query?.stop()
        query = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}

/// Code projects (DESIGN.md "Search", "Projects"): Xcode projects and workspaces come with the file results; Swift
/// packages are the folders holding a Package.swift, listed once per opening (at most every 5 minutes) since their
/// name is the folder's. Both open in Xcode.
@MainActor
final class SearchProjects {
    private(set) var packages: [SearchItem] = []
    /// The packages finished loading: results typed before then are run again.
    var onLoad: (() -> Void)?
    private var loaded: Date?
    private var query: NSMetadataQuery?
    private var observer: NSObjectProtocol?

    nonisolated static func kind(of url: URL) -> String? {
        switch url.pathExtension {
        case "xcodeproj": "Xcode project"
        case "xcworkspace": "Xcode workspace"
        default: nil
        }
    }

    func refresh() {
        if let l = loaded, Date().timeIntervalSince(l) < 300 { return }
        guard query == nil else { return }
        let q = NSMetadataQuery()
        q.predicate = NSPredicate(format: "kMDItemFSName == 'Package.swift'")
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finished() }
        }
        query = q
        q.start()
    }

    private func finished() {
        guard let q = query else { return }
        q.disableUpdates()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var items: [SearchItem] = []
        for i in 0..<min(q.resultCount, 2000) {
            guard let m = q.result(at: i) as? NSMetadataItem, let path = m.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            // Dependencies checked out by SwiftPM or Xcode aren't yours.
            if path.hasPrefix(home + "/Library/") || path.contains("/.") || SearchFiles.skipped.contains(where: path.contains)
                || path.contains("/checkouts/") || path.contains("/SourcePackages/") { continue }
            let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
            var it = SearchItem(id: "project:" + folder.path, kind: .project, name: folder.lastPathComponent,
                                detail: folder.deletingLastPathComponent().path, url: folder,
                                lastUsed: m.value(forAttribute: "kMDItemLastUsedDate") as? Date)
            it.projectKind = "Swift package"
            items.append(it)
        }
        stop()
        loaded = Date()
        packages = items
        onLoad?()
    }

    func stop() {
        query?.stop()
        query = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// Opens a project, workspace or package folder in Xcode (or whatever opens it, without Xcode).
    static func open(_ url: URL) {
        let ws = NSWorkspace.shared
        guard let xcode = ws.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") else { ws.open(url); return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        ws.open([url], withApplicationAt: xcode, configuration: config)
    }

    /// One row per folder: a workspace over its project (CocoaPods and the like), a project over a package beside it.
    static func dedupe(_ items: [SearchItem]) -> [SearchItem] {
        func rank(_ it: SearchItem) -> Int { it.projectKind == "Xcode workspace" ? 0 : it.projectKind == "Xcode project" ? 1 : 2 }
        var best: [String: SearchItem] = [:]
        var order: [String] = []
        for it in items where it.kind == .project {
            // A package's folder is the project; a project's is the folder it's in.
            let key = it.projectKind == "Swift package" ? (it.url?.path ?? it.id) : it.detail
            if let b = best[key] { if rank(it) < rank(b) { best[key] = it } } else { best[key] = it; order.append(key) }
        }
        let kept = Set(best.values.map(\.id))
        return items.filter { $0.kind != .project || kept.contains($0.id) }
    }
}

/// The empty field's files (DESIGN.md "Search", "Empty"): the last few opened, from Spotlight's record of the past two
/// weeks and what was opened from search. Asked once per opening.
@MainActor
final class SearchRecentFiles {
    private(set) var items: [SearchItem] = []
    var onLoad: (() -> Void)?
    private var query: NSMetadataQuery?
    private var observer: NSObjectProtocol?

    func refresh() {
        stop()
        let q = NSMetadataQuery()
        let since = Date().addingTimeInterval(-14 * 86_400) as NSDate
        q.predicate = NSPredicate(format: "kMDItemLastUsedDate >= %@ AND kMDItemContentType != 'com.apple.application-bundle' AND kMDItemContentType != 'public.folder'", since)
        q.searchScopes = [NSMetadataQueryUserHomeScope]
        q.sortDescriptors = [NSSortDescriptor(key: "kMDItemLastUsedDate", ascending: false)]
        observer = NotificationCenter.default.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: q, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finished() }
        }
        query = q
        q.start()
    }

    private func finished() {
        guard let q = query else { return }
        q.disableUpdates()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var out: [SearchItem] = []
        for i in 0..<min(q.resultCount, 300) {
            guard let m = q.result(at: i) as? NSMetadataItem, let path = m.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            if path.hasPrefix(home + "/Library/") || path.contains("/.") || SearchFiles.skipped.contains(where: path.contains) { continue }
            out.append(Self.item(path, used: m.value(forAttribute: "kMDItemLastUsedDate") as? Date))
            if out.count >= 8 { break }
        }
        stop()
        items = out
        onLoad?()
    }

    /// A file, or an Xcode project as its own kind.
    static func item(_ path: String, used: Date?) -> SearchItem {
        let url = URL(fileURLWithPath: path)
        var it = SearchItem(id: "file:" + path, kind: .file, name: url.lastPathComponent,
                            detail: url.deletingLastPathComponent().path, url: url, lastUsed: used)
        if let k = SearchProjects.kind(of: url) {
            it.kind = .project; it.id = "project:" + path; it.projectKind = k
            it.name = url.deletingPathExtension().lastPathComponent
        }
        return it
    }

    /// The `count` most recent: Spotlight's and those opened from search, newest first, still on disk.
    func recent(_ count: Int, remembered: [String: Date]) -> [SearchItem] {
        var all = items
        for (id, date) in remembered {
            for prefix in ["file:", "project:"] where id.hasPrefix(prefix) {
                let path = String(id.dropFirst(prefix.count))
                if let i = all.firstIndex(where: { $0.id == id }) {
                    all[i].lastUsed = max(all[i].lastUsed ?? .distantPast, date)
                } else if FileManager.default.fileExists(atPath: path) {
                    var it = Self.item(path, used: date)
                    if prefix == "project:", it.kind != .project {
                        // A Swift package's folder.
                        it.kind = .project; it.id = id; it.projectKind = "Swift package"
                        it.detail = URL(fileURLWithPath: path).deletingLastPathComponent().path
                    }
                    all.append(it)
                }
            }
        }
        return Array(all.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }.prefix(count))
    }

    func stop() {
        query?.stop()
        query = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }
}
