import Foundation
import SkyCore

/// One abbreviation and its meaning, for a glossary under the NOTAM text.
public struct NotamAbbreviation: Codable, Hashable, Sendable, Identifiable {
    public var id: String { abbreviation }
    /// "CLSD".
    public var abbreviation: String
    /// "closed".
    public var meaning: String

    public init(abbreviation: String, meaning: String) {
        self.abbreviation = abbreviation
        self.meaning = meaning
    }
}

/// Turns NOTAM item E text into readable English while the raw text is kept.
///
/// Common ICAO abbreviations (Doc 8400) are expanded inline ("RWY 11/29 CLSD
/// DUE WIP" → "Runway 11/29 closed due to work in progress"); well-known
/// acronyms pilots use as words (VOR, ILS, CTR, QNH…) are kept and explained in
/// the glossary only. Identifiers and place names are left untouched.
public enum NotamTextDecoder {
    /// Readable version of `text` (sentence case, abbreviations expanded).
    public static func readable(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.map { decodeLine(String($0)) }.joined(separator: "\n")
    }

    /// Abbreviations found in `text`, in order of first appearance, de-duplicated.
    public static func glossary(for text: String) -> [NotamAbbreviation] {
        var seen = Set<String>()
        var out: [NotamAbbreviation] = []
        for token in tokenize(text.uppercased()) where token.isWord {
            for part in candidateParts(token.text) where !seen.contains(part) {
                if let m = meaning(of: part) {
                    seen.insert(part)
                    out.append(NotamAbbreviation(abbreviation: part, meaning: m))
                }
            }
        }
        return out
    }

    /// Meaning of one abbreviation ("CLSD" → "closed"), or nil.
    public static func meaning(of abbreviation: String) -> String? {
        let a = abbreviation.uppercased()
        return inlineExpansions[a] ?? glossaryOnly[a]
    }

    /// Every abbreviation known to the decoder with its meaning.
    public static var allAbbreviations: [NotamAbbreviation] {
        inlineExpansions.merging(glossaryOnly) { a, _ in a }
            .map { NotamAbbreviation(abbreviation: $0.key, meaning: $0.value) }
            .sorted { $0.abbreviation < $1.abbreviation }
    }

    // MARK: - Tables

    /// Abbreviations replaced by their meaning in the readable text.
    static let inlineExpansions: [String: String] = [
        "ABN": "aerodrome beacon", "ABT": "about", "ABV": "above", "ACFT": "aircraft", "ACT": "active",
        "ACTVT": "activate", "AD": "aerodrome", "ADJ": "adjacent", "AGL": "above ground level", "ALT": "altitude",
        "ALTN": "alternate", "AMDT": "amendment", "AMSL": "above mean sea level", "AP": "airport",
        "APCH": "approach", "APN": "apron", "APR": "April", "ARR": "arrival", "ASPH": "asphalt", "AUG": "August",
        "AUTH": "authorized", "AVBL": "available", "AWY": "airway", "BCN": "beacon", "BCST": "broadcast",
        "BDRY": "boundary", "BFR": "before", "BLDG": "building", "BLW": "below", "BRG": "bearing", "BTN": "between",
        "CAT": "category", "CHG": "change", "CL": "centre line", "CLR": "clear", "CLSD": "closed",
        "CNL": "cancel", "CNS": "communications, navigation and surveillance", "COM": "communications",
        "CONC": "concrete", "COND": "condition", "CONS": "continuous", "CONST": "construction", "COORD": "coordinates",
        "COV": "cover", "CTC": "contact", "CTN": "caution", "DEC": "December", "DEG": "degrees",
        "DEP": "departure", "DES": "descend", "DIST": "distance", "DLY": "daily", "DRG": "during",
        "DTHR": "displaced threshold", "DUR": "duration", "ELEV": "elevation", "ENG": "engine", "ENR": "en route",
        "EQPT": "equipment", "EST": "estimated", "EXC": "except", "EXER": "exercise", "EXP": "expect",
        "FEB": "February", "FLD": "field", "FLG": "flashing", "FLT": "flight", "FLW": "following",
        "FM": "from", "FREQ": "frequency", "FRI": "Friday", "GEN": "general", "GLD": "glider", "GND": "ground",
        "HEL": "helicopter", "HGT": "height", "HLDG": "holding", "HR": "hours", "INBD": "inbound",
        "INFO": "information", "INOP": "inoperative", "INSTL": "installation", "INT": "intersection",
        "JAN": "January", "JUL": "July", "JUN": "June", "LDG": "landing", "LGT": "lighting",
        "LGTD": "lighted", "LVL": "level", "MAINT": "maintenance", "MAR": "March",
        "MAX": "maximum", "MIL": "military", "MIN": "minutes", "MNM": "minimum", "MNT": "monitor",
        "MON": "Monday", "NGT": "night", "NML": "normal", "NOV": "November", "NR": "number",
        "OBS": "observe", "OBST": "obstacle", "OCNL": "occasional", "OCT": "October", "OPN": "open",
        "OPR": "operator", "OPS": "operations", "OUBD": "outbound", "PARL": "parallel", "PAX": "passengers",
        "PERM": "permanent", "PJE": "parachute jumping exercise", "PPR": "prior permission required",
        "PRKG": "parking", "PROC": "procedure", "PSN": "position", "RAD": "radius", "RDL": "radial",
        "REF": "reference", "REQ": "request", "RMK": "remark", "RTE": "route", "RWY": "runway", "SAT": "Saturday",
        "SEC": "seconds", "SECT": "sector", "SEP": "September", "SER": "service", "SFC": "surface",
        "SKED": "schedule", "SR": "sunrise", "SS": "sunset", "STN": "station", "SUBJ": "subject to", "SUN": "Sunday",
        "SVCBL": "serviceable", "SWY": "stopway", "TEMPO": "temporarily", "TFC": "traffic", "THR": "threshold",
        "THU": "Thursday", "TIL": "until", "TKOF": "take-off", "TUE": "Tuesday", "TWY": "taxiway",
        "U/S": "unserviceable", "UFN": "until further notice", "UNL": "unlimited", "VCY": "vicinity",
        "VIS": "visibility", "WED": "Wednesday", "WEF": "with effect from", "WI": "within",
        "WIE": "with immediate effect", "WIP": "work in progress", "WKN": "weaken", "WPT": "waypoint",
        "WRNG": "warning", "WX": "weather", "XNG": "crossing", "DCT": "direct"
    ]

    /// Acronyms kept as written in the readable text, explained in the glossary.
    static let glossaryOnly: [String: String] = [
        "ACC": "area control centre", "AFIS": "aerodrome flight information service", "AIP": "aeronautical information publication",
        "AIRAC": "aeronautical information regulation and control", "ARP": "aerodrome reference point",
        "ASDA": "accelerate-stop distance available", "ATC": "air traffic control",
        "ATIS": "automatic terminal information service", "ATS": "air traffic services", "ATZ": "aerodrome traffic zone",
        "AUP": "airspace use plan", "CTA": "control area", "CTR": "control zone", "DME": "distance measuring equipment",
        "FIR": "flight information region", "FIS": "flight information service", "FL": "flight level", "FT": "feet",
        "GNSS": "global navigation satellite system", "GP": "glide path", "H24": "continuous day and night service",
        "HJ": "sunrise to sunset", "HN": "sunset to sunrise", "HX": "no specific working hours",
        "HO": "service available to meet operational requirements", "IFR": "instrument flight rules",
        "ILS": "instrument landing system", "IMC": "instrument meteorological conditions", "KM": "kilometres",
        "LDA": "landing distance available", "LOC": "localizer", "LT": "local time", "MET": "meteorological",
        "MHZ": "megahertz", "KHZ": "kilohertz", "NDB": "non-directional radio beacon", "NM": "nautical miles",
        "NOTAM": "notice to airmen", "PAPI": "precision approach path indicator", "PCN": "pavement classification number",
        "QNH": "altimeter sub-scale setting to obtain elevation when on the ground", "RNAV": "area navigation",
        "RPAS": "remotely piloted aircraft system", "SID": "standard instrument departure", "SSR": "secondary surveillance radar",
        "STAR": "standard instrument arrival", "TA": "transition altitude", "TACAN": "UHF tactical air navigation aid",
        "TDZ": "touchdown zone", "TMA": "terminal control area", "TMZ": "transponder mandatory zone",
        "TODA": "take-off distance available", "TORA": "take-off run available", "TRA": "temporary reserved area",
        "TSA": "temporary segregated area", "TWR": "aerodrome control tower", "UAS": "unmanned aircraft system",
        "UAV": "unmanned aerial vehicle", "UTC": "coordinated universal time", "VASIS": "visual approach slope indicator system",
        "VFR": "visual flight rules", "VMC": "visual meteorological conditions", "VOR": "VHF omnidirectional radio range",
        "VORTAC": "VOR and TACAN combination", "RMZ": "radio mandatory zone", "CBA": "cross-border area",
        "SAR": "search and rescue", "RTF": "radiotelephony", "SFC/GND": "surface/ground",
    ]

    /// Plain English words that are lowercased in the readable text.
    static let plainWords: Set<String> = [
        "ABOUT", "ACTIVE", "AFTER", "ALL", "ALONG", "ALSO", "AN", "AND", "ANY", "ARE", "AREA", "AREAS", "AROUND", "AS",
        "AT", "AVAILABLE", "BE", "BEEN", "BY", "CAN", "CENTRE", "CENTRED", "CENTER", "CENTERED", "CIRCLE", "CLOSED",
        "CLOCKWISE", "CRANE", "CRANES", "DUE", "EACH", "FOR", "FROM", "HAS", "HAVE", "IF", "IN", "INTO", "IS", "IT", "ITS",
        "LIGHTED", "MAST", "MUST", "NO", "NOT", "OF", "OFF", "ON", "ONLY", "OR", "OTHER", "OUT", "OVER", "PART", "PARTS",
        "PERMITTED", "PLEASE", "POINT", "POINTS", "RADIUS", "REQUIRED", "SAME", "SEE", "SHALL", "SHOULD", "SOUTH",
        "NORTH", "EAST", "WEST", "THAT", "THE", "THEN", "THIS", "TO", "TOWER", "UNDER", "UNLESS", "UP", "USE", "USED",
        "VIA", "WHEN", "WHICH", "WILL", "WITH", "WITHOUT", "WORK", "WORKS", "TAKE", "PLACE", "NEW", "TEMPORARY",
        "TEMPORARILY", "ACTIVATED", "DEACTIVATED", "CLOSURE", "LIMITED", "PROHIBITED", "RESTRICTED", "DANGER",
        "PARACHUTE", "JUMPING", "DROPPING", "GLIDING", "GLIDER", "GLIDERS", "WINCH", "LAUNCHING", "FLYING", "FLIGHTS",
        "MILITARY", "EXERCISE", "ACTIVITY", "ACTIVITIES", "BALLOON", "DRONE", "DRONES", "LIGHTS", "LIGHT", "MARKED",
        "UNMARKED", "INSTALLED", "PRIOR", "PERMISSION", "OUTSIDE", "INSIDE", "BETWEEN", "ABOVE", "BELOW", "UNTIL",
        "FIRING", "BLASTING", "SHOW", "DISPLAY", "AEROBATIC", "AEROBATICS", "MODEL", "AIRCRAFT", "HOURS", "DAYS",
        "REPLACED", "CANCELLED", "UNSERVICEABLE", "OPERATIONAL", "CHANGED", "WIDTH", "LENGTH", "HEIGHT", "MAXIMUM",
        "MINIMUM", "EXCEPT", "EXCLUDING", "INCLUDING", "SHUT", "DOWN", "REDUCED", "PORTION", "SECTION",
        "BEACON", "FUEL", "POSSIBLE", "CAUSE", "DELAY", "DELAYS", "EXPECTED", "EXTENDED", "ERECTED", "INTENSIVE", "LAUNCH",
    ]

    // MARK: - Tokenising

    struct Token { var text: String; var isWord: Bool }

    /// Splits into word tokens (letters, digits, `/`, and `.` between digits) and separator runs.
    static func tokenize(_ text: String) -> [Token] {
        let chars = Array(text)
        var out: [Token] = []
        var i = 0
        func isWordChar(_ k: Int) -> Bool {
            let c = chars[k]
            if c.isNotamAlphanumeric || c == "/" { return true }
            if c == "." || c == "," {
                return k > 0 && k + 1 < chars.count && chars[k - 1].isNotamDigit && chars[k + 1].isNotamDigit
            }
            return false
        }
        while i < chars.count {
            let word = isWordChar(i)
            var j = i
            while j < chars.count, isWordChar(j) == word { j += 1 }
            out.append(Token(text: String(chars[i..<j]), isWord: word))
            i = j
        }
        return out
    }

    /// The token itself, plus its slash-separated parts ("RWY/TWY").
    static func candidateParts(_ token: String) -> [String] {
        if inlineExpansions[token] != nil || glossaryOnly[token] != nil { return [token] }
        if let (_, unit) = splitNumberUnit(token) { return [unit] }
        guard token.contains("/") else { return [token] }
        return token.split(separator: "/").map(String.init)
    }

    /// "1500FT" → ("1500", "FT"), "0.5NM" → ("0.5", "NM").
    static func splitNumberUnit(_ token: String) -> (String, String)? {
        let units = ["FT", "NM", "KM", "M", "KT", "MHZ", "KHZ"]
        for u in units where token.hasSuffix(u) {
            let num = String(token.dropLast(u.count))
            if !num.isEmpty, num.first?.isNotamDigit == true, NotamTextUtil.double(num) != nil { return (num, u) }
        }
        return nil
    }

    static func decodeLine(_ line: String) -> String {
        let tokens = tokenize(line.uppercased())
        var out = ""
        for (k, t) in tokens.enumerated() {
            guard t.isWord else { out += t.text; continue }
            out += decodeWord(t.text, previous: k >= 2 ? tokens[k - 2].text : nil, next: k + 2 < tokens.count ? tokens[k + 2].text : nil)
        }
        return sentenceCase(out)
    }

    static func decodeWord(_ w: String, previous: String?, next: String?) -> String {
        // Month "MAY" only next to a day number; otherwise the English word.
        if w == "MAY" {
            let nearNumber = [previous, next].contains { $0?.first?.isNotamDigit == true }
            return nearNumber ? "May" : "may"
        }
        // NOTAM style "DUE WIP" reads "due to work in progress".
        if w == "DUE" { return next == "TO" ? "due" : "due to" }
        // Single-letter tokens are taxiway names, sectors etc. — keep.
        if w.count == 1 { return w }
        if let e = inlineExpansions[w] { return e }
        if glossaryOnly[w] != nil { return w }
        if let (num, unit) = splitNumberUnit(w) {
            let u: String
            switch unit {
            case "FT": u = "ft"
            case "M": u = "m"
            case "KM": u = "km"
            case "KT": u = "kt"
            case "MHZ": u = "MHz"
            case "KHZ": u = "kHz"
            default: u = unit
            }
            return "\(num) \(u)"
        }
        if w.contains("/") {
            let parts = w.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            let allKnown = parts.allSatisfy { $0.isEmpty || inlineExpansions[$0] != nil || glossaryOnly[$0] != nil || plainWords.contains($0) }
            if allKnown {
                return parts.map { inlineExpansions[$0] ?? (plainWords.contains($0) ? $0.lowercased() : $0) }.joined(separator: "/")
            }
            return w
        }
        if plainWords.contains(w) { return w.lowercased() }
        return w
    }

    /// Capitalises the first letter of the line and of each sentence.
    static func sentenceCase(_ s: String) -> String {
        var out = ""
        var capitalizeNext = true
        var previous: Character = " "
        for ch in s {
            if capitalizeNext, ch.isNotamLetter {
                out += String(ch).uppercased()
                capitalizeNext = false
            } else {
                out.append(ch)
                if ch.isNotamAlphanumeric { capitalizeNext = false }
            }
            if ch == " " && (previous == "." || previous == ":" || previous == ";") { capitalizeNext = true }
            previous = ch
        }
        return out
    }
}

extension Notam {
    /// Item E in readable English (abbreviations expanded). The raw text stays in `text`.
    public var readableText: String { NotamTextDecoder.readable(text) }

    /// Abbreviations used in item E with their meaning.
    public var glossary: [NotamAbbreviation] { NotamTextDecoder.glossary(for: text) }
}
