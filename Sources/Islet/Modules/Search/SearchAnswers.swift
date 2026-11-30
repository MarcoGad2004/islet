import Foundation

/// Answers worked out on this Mac, with no network (DESIGN.md "Search", "Answers"): unit conversions ("10 km in mi",
/// "72 F in C") and dates ("days until Dec 25", "christmas", "march 3"). The calculator is `SearchCalculator`.
struct SearchAnswer: Equatable {
    enum Kind: Equatable { case unit, date }
    var kind: Kind
    /// The big line: "6.21 mi", "25 days from today".
    var value: String
    /// The small line above it: "10 km =", "Friday, December 25, 2026".
    var detail: String
    /// What ⌘C and Return copy: "6.21 mi", "25".
    var copy: String
}

// MARK: - Units

enum SearchUnits {
    /// A unit as it can be typed, the unit it is, how it's written, and what it converts to when no unit is asked for.
    private struct Entry { let unit: Dimension; let symbol: String; let other: String }

    /// Aliases, lower case. "in" is inches only before a number's unit is read; as the joining word it's handled by
    /// the parser.
    nonisolated(unsafe) private static let entries: [String: Entry] = {
        var t: [String: Entry] = [:]
        func add(_ names: [String], _ unit: Dimension, _ symbol: String, _ other: String) {
            for n in names { t[n] = Entry(unit: unit, symbol: symbol, other: other) }
        }
        // Length
        add(["mm", "millimeter", "millimeters", "millimetre", "millimetres"], UnitLength.millimeters, "mm", "in")
        add(["cm", "centimeter", "centimeters", "centimetre", "centimetres"], UnitLength.centimeters, "cm", "in")
        add(["m", "meter", "meters", "metre", "metres"], UnitLength.meters, "m", "ft")
        add(["km", "kilometer", "kilometers", "kilometre", "kilometres"], UnitLength.kilometers, "km", "mi")
        add(["in", "inch", "inches", "\""], UnitLength.inches, "in", "cm")
        add(["ft", "foot", "feet", "'"], UnitLength.feet, "ft", "m")
        add(["yd", "yard", "yards"], UnitLength.yards, "yd", "m")
        add(["mi", "mile", "miles"], UnitLength.miles, "mi", "km")
        // Mass
        add(["g", "gram", "grams"], UnitMass.grams, "g", "oz")
        add(["kg", "kilo", "kilos", "kilogram", "kilograms"], UnitMass.kilograms, "kg", "lb")
        add(["oz", "ounce", "ounces"], UnitMass.ounces, "oz", "g")
        add(["lb", "lbs", "pound", "pounds"], UnitMass.pounds, "lb", "kg")
        add(["st", "stone", "stones"], UnitMass.stones, "st", "kg")
        // Volume
        add(["ml", "milliliter", "milliliters", "millilitre", "millilitres"], UnitVolume.milliliters, "mL", "fl oz")
        add(["l", "liter", "liters", "litre", "litres"], UnitVolume.liters, "L", "gal")
        add(["gal", "gallon", "gallons"], UnitVolume.gallons, "gal", "L")
        add(["fl oz", "floz", "fluid ounce", "fluid ounces"], UnitVolume.fluidOunces, "fl oz", "mL")
        add(["cup", "cups"], UnitVolume.cups, "cups", "mL")
        add(["tbsp", "tablespoon", "tablespoons"], UnitVolume.tablespoons, "tbsp", "mL")
        add(["tsp", "teaspoon", "teaspoons"], UnitVolume.teaspoons, "tsp", "mL")
        // Temperature
        add(["c", "°c", "celsius", "degc"], UnitTemperature.celsius, "°C", "°F")
        add(["f", "°f", "fahrenheit", "degf"], UnitTemperature.fahrenheit, "°F", "°C")
        add(["k", "kelvin"], UnitTemperature.kelvin, "K", "°C")
        // Speed
        add(["km/h", "kmh", "kph"], UnitSpeed.kilometersPerHour, "km/h", "mph")
        add(["mph"], UnitSpeed.milesPerHour, "mph", "km/h")
        add(["m/s"], UnitSpeed.metersPerSecond, "m/s", "km/h")
        add(["kn", "knot", "knots"], UnitSpeed.knots, "kn", "km/h")
        // Data (decimal, as Finder counts)
        add(["kb"], UnitInformationStorage.kilobytes, "KB", "MB")
        add(["mb"], UnitInformationStorage.megabytes, "MB", "GB")
        add(["gb"], UnitInformationStorage.gigabytes, "GB", "MB")
        add(["tb"], UnitInformationStorage.terabytes, "TB", "GB")
        return t
    }()

    private static func entry(_ s: String) -> Entry? {
        let k = s.lowercased().replacingOccurrences(of: "º", with: "°").trimmingCharacters(in: .whitespaces)
        if let e = entries[k] { return e }
        // "° c", "deg c"
        let squeezed = k.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "deg", with: "°")
        return entries[squeezed]
    }

    /// "10 km", "10km in mi", "72 F to C", "5'", "1.5 cups in ml". Nil unless the text is a number with a known unit,
    /// optionally followed by "in", "to" or "as" and a unit of the same kind.
    static func answer(_ raw: String) -> SearchAnswer? {
        let t = raw.trimmingCharacters(in: .whitespaces)
        guard t.count <= 40, let first = t.first, first.isNumber || first == "-" || first == "." else { return nil }
        // The number: digits, one point, grouping commas.
        var i = t.startIndex
        if t[i] == "-" { i = t.index(after: i) }
        while i < t.endIndex, t[i].isNumber || t[i] == "." || t[i] == "," { i = t.index(after: i) }
        let numberText = t[..<i].replacingOccurrences(of: ",", with: "")
        guard let value = Double(numberText), value.isFinite else { return nil }
        let rest = t[i...].trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return nil }

        // Split "km in mi" at the joining word, trying each place it occurs ("10 in in cm" is ten inches).
        var fromText = rest, toText: String?
        let words = rest.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        for (n, w) in words.enumerated() where n > 0 && n < words.count - 1 && ["in", "to", "as", "into"].contains(w.lowercased()) {
            let a = words[..<n].joined(separator: " "), b = words[(n + 1)...].joined(separator: " ")
            if let ea = entry(a), let eb = entry(b), type(of: ea.unit) == type(of: eb.unit) { fromText = a; toText = b; break }
        }
        guard let from = entry(fromText) else { return nil }
        let target: Entry
        if let toText {
            guard let e = entry(toText) else { return nil }
            target = e
        } else {
            guard let e = entry(from.other) else { return nil }
            target = e
        }
        guard type(of: from.unit) == type(of: target.unit), from.unit != target.unit else { return nil }
        let out = Measurement(value: value, unit: from.unit).converted(to: target.unit).value
        guard out.isFinite else { return nil }
        let shown = format(out) + (target.symbol.hasPrefix("°") ? "" : " ") + target.symbol
        let typed = format(value) + (from.symbol.hasPrefix("°") ? "" : " ") + from.symbol
        return SearchAnswer(kind: .unit, value: shown, detail: typed + " =", copy: shown)
    }

    /// Two decimals for everyday sizes, more for small ones, none past ten thousand; grouped.
    static func format(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        let a = abs(v)
        f.maximumFractionDigits = a == 0 ? 0 : a < 0.01 ? 6 : a < 1 ? 4 : a < 10_000 ? 2 : 0
        f.usesGroupingSeparator = true
        let s = f.string(from: NSNumber(value: v)) ?? String(v)
        return s == "-0" ? "0" : s
    }
}

// MARK: - Dates

enum SearchDates {
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august",
                                 "september", "october", "november", "december"]

    /// Named days that come round every year.
    private static let named: [(names: [String], month: Int, day: Int)] = [
        (["christmas", "xmas", "christmas day"], 12, 25),
        (["christmas eve"], 12, 24),
        (["new year", "new years", "new year's", "new year’s", "new years day", "new year's day", "new year’s day"], 1, 1),
        (["new year's eve", "new year’s eve", "new years eve", "nye"], 12, 31),
        (["halloween"], 10, 31),
        (["valentine's", "valentine’s", "valentines", "valentine's day", "valentine’s day", "valentines day"], 2, 14),
    ]

    /// "days until dec 25", "how many days to christmas", "days since jan 1", "dec 25", "25 december 2027".
    /// A month and day on their own need the day's number, so "march" alone stays a search.
    static func answer(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> SearchAnswer? {
        var t = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard t.count <= 40, !t.isEmpty else { return nil }
        var asked = false, since = false
        for p in ["how many days until ", "how many days till ", "how many days to ", "how many days since ",
                  "days until ", "days till ", "days til ", "days to ", "days since ", "days from ", "time until "] where t.hasPrefix(p) {
            asked = true
            since = p.contains("since") || p.contains("from")
            t = String(t.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        if t.hasSuffix("?") { t.removeLast() }
        t = t.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }

        var month: Int?, day: Int?, year: Int?
        if let n = named.first(where: { $0.names.contains(t) }) {
            month = n.month; day = n.day
            // A named day typed alone is a search unless asked ("christmas" could be a playlist): only with "days ...".
            guard asked else { return nil }
        } else {
            let words = t.replacingOccurrences(of: ",", with: " ").split(separator: " ").map(String.init)
            guard (2...3).contains(words.count) else { return nil }
            for w in words {
                let digits = w.trimmingCharacters(in: CharacterSet(charactersIn: "stndrh"))   // 25th, 1st, 2nd, 3rd
                if let n = Int(digits), digits.allSatisfy(\.isNumber) {
                    if n >= 1000 { guard year == nil else { return nil }; year = n }
                    else { guard day == nil, (1...31).contains(n) else { return nil }; day = n }
                } else if w.count >= 3, let m = months.firstIndex(where: { $0.hasPrefix(w) }) {
                    guard month == nil else { return nil }
                    month = m + 1
                } else {
                    return nil
                }
            }
        }
        guard let month, let day else { return nil }
        let today = calendar.startOfDay(for: now)
        let thisYear = calendar.component(.year, from: today)
        func date(_ y: Int) -> Date? {
            let c = DateComponents(year: y, month: month, day: day)
            guard let d = calendar.date(from: c), calendar.component(.day, from: d) == day else { return nil }   // no Feb 30
            return d
        }
        guard var target = date(year ?? thisYear) else { return nil }
        if year == nil {
            // The next one ahead, or the last one gone by for "since".
            if !since, target < today, let next = date(thisYear + 1) { target = next }
            if since, target > today, let last = date(thisYear - 1) { target = last }
        }
        guard let n = calendar.dateComponents([.day], from: today, to: target).day else { return nil }
        let value: String
        switch n {
        case 0: value = "Today"
        case 1: value = "Tomorrow"
        case -1: value = "Yesterday"
        case 2...: value = "\(SearchUnits.format(Double(n))) days from today"
        default: value = "\(SearchUnits.format(Double(-n))) days ago"
        }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEEE, MMMM d, y"
        return SearchAnswer(kind: .date, value: value, detail: f.string(from: target), copy: String(abs(n)))
    }
}
