import Foundation

// Internal helpers shared by the SkyFlightPlan files: ASCII character classes,
// ITA-2 safe text, zero padding, safe numeric conversions and a UTC calendar.

enum FPLText {
    static let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? c.timeZone
        return c
    }()

    static let posix = Locale(identifier: "en_US_POSIX")

    static let monthAbbreviations = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]

    // MARK: Character classes (ASCII only — ATS messages use the ITA-2 alphabet)

    static func isLetter(_ c: Character) -> Bool {
        guard let a = c.asciiValue else { return false }
        return a >= 65 && a <= 90
    }

    static func isDigit(_ c: Character) -> Bool {
        guard let a = c.asciiValue else { return false }
        return a >= 48 && a <= 57
    }

    static func isAlphanumeric(_ c: Character) -> Bool { isLetter(c) || isDigit(c) }

    static func allLetters<S: StringProtocol>(_ s: S) -> Bool { !s.isEmpty && s.allSatisfy(isLetter) }
    static func allDigits<S: StringProtocol>(_ s: S) -> Bool { !s.isEmpty && s.allSatisfy(isDigit) }
    static func allAlphanumeric<S: StringProtocol>(_ s: S) -> Bool { !s.isEmpty && s.allSatisfy(isAlphanumeric) }

    static func isHexDigit(_ c: Character) -> Bool {
        isDigit(c) || "ABCDEF".contains(c)
    }

    // MARK: Tokens and whitespace

    static func tokens<S: StringProtocol>(_ s: S) -> [String] {
        String(s).split(whereSeparator: { (c: Character) -> Bool in c.isWhitespace || c.isNewline }).map(String.init)
    }

    static func collapse<S: StringProtocol>(_ s: S) -> String { tokens(s).joined(separator: " ") }

    // MARK: Normalisation

    private static let ligatures: [(String, String)] = [
        ("Æ", "AE"), ("æ", "ae"), ("Œ", "OE"), ("œ", "oe"), ("Ø", "O"), ("ø", "o"),
        ("ß", "SS"), ("Ł", "L"), ("ł", "l"), ("Đ", "D"), ("đ", "d"), ("Þ", "TH"), ("þ", "th"),
    ]

    /// Upper-case ASCII rendering: diacritics removed ("Liège" → "LIEGE").
    static func ascii(_ s: String) -> String {
        var t = s
        for (k, v) in ligatures where t.contains(k) { t = t.replacingOccurrences(of: k, with: v) }
        return t.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: posix).uppercased()
    }

    /// Letters and digits only, upper case (designators, equipment strings, aerodromes).
    static func code(_ s: String) -> String { String(ascii(s).filter(isAlphanumeric)) }

    /// Punctuation of the ITA-2 alphabet that may appear inside free text. The
    /// hyphen and parentheses delimit ATS message fields and the oblique stroke
    /// introduces indicators, so those four are never allowed in free text.
    static let freeTextPunctuation: Set<Character> = [".", ",", "?", ":", "'", "=", "+"]

    /// Free text made safe for an ATS message: upper case ASCII, structural
    /// characters replaced by spaces, whitespace collapsed.
    static func freeText(_ s: String) -> String {
        let mapped = ascii(s).map { c -> Character in
            (isAlphanumeric(c) || freeTextPunctuation.contains(c)) ? c : " "
        }
        return collapse(String(mapped))
    }

    /// True when `s` would be transmitted unchanged (apart from letter case and spacing).
    static func isCleanFreeText(_ s: String) -> Bool {
        freeText(s) == collapse(s.uppercased())
    }

    // MARK: Numbers

    static func pad(_ n: Int, _ width: Int) -> String {
        let s = String(max(0, n))
        return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
    }

    static func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(hi, max(lo, v)) }

    /// Rounds to the nearest integer; non-finite values become 0 and huge values are clamped.
    static func roundedInt(_ d: Double) -> Int {
        guard d.isFinite else { return 0 }
        return Int(max(-1e12, min(1e12, d)).rounded())
    }

    static func number(_ v: Double, decimals: Int) -> String {
        String(format: "%.\(max(0, decimals))f", v.isFinite ? v : 0)
    }

    // MARK: Aerodromes

    /// A four-letter ICAO location indicator (not checked against Doc 7910).
    static func isLocationIndicator(_ s: String) -> Bool { s.count == 4 && allLetters(s) }
}
