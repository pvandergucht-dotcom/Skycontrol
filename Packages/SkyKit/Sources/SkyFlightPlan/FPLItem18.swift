import Foundation

/// An item 18 ("other information") indicator such as `DOF`, `REG` or `RMK`.
///
/// The standard ICAO 2012 indicators are provided as constants and sorted in
/// the Doc 4444 order. Regional indicators used in the EUR region (e.g. `RVR`,
/// `RFP`) are recognised too; any other indicator is kept verbatim and placed
/// just before `RMK` when the item is formatted.
public struct FPLItem18Indicator: RawRepresentable, Codable, Hashable, Sendable, Comparable, CustomStringConvertible {
    public var rawValue: String

    /// Upper-cases and strips anything that is not a letter or digit.
    public init(rawValue: String) { self.rawValue = FPLText.code(rawValue) }
    public init(_ code: String) { self.init(rawValue: code) }

    /// Special handling (`STS/HOSP`, `STS/SAR` …).
    public static let sts = FPLItem18Indicator("STS")
    /// RNAV/RNP capabilities; requires `R` in item 10a.
    public static let pbn = FPLItem18Indicator("PBN")
    /// Navigation equipment not covered by 10a (with `Z`), e.g. `NAV/SBAS`.
    public static let nav = FPLItem18Indicator("NAV")
    /// Communication equipment not covered by 10a (with `Z`).
    public static let com = FPLItem18Indicator("COM")
    /// Data link capabilities not covered by 10a (with `Z`).
    public static let dat = FPLItem18Indicator("DAT")
    /// Surveillance capabilities not covered by 10b.
    public static let sur = FPLItem18Indicator("SUR")
    /// Name and location of the departure aerodrome when item 13 is `ZZZZ` (or ATS unit for `AFIL`).
    public static let dep = FPLItem18Indicator("DEP")
    /// Name and location of the destination when item 16 is `ZZZZ`.
    public static let dest = FPLItem18Indicator("DEST")
    /// Date of flight, `YYMMDD`.
    public static let dof = FPLItem18Indicator("DOF")
    /// Registration markings, when different from item 7 (SkyControl always includes it by default).
    public static let reg = FPLItem18Indicator("REG")
    /// Accumulated estimated elapsed times to FIR boundaries or significant points.
    public static let eet = FPLItem18Indicator("EET")
    /// SELCAL code.
    public static let sel = FPLItem18Indicator("SEL")
    /// Aircraft type(s) when item 9 is `ZZZZ`.
    public static let typ = FPLItem18Indicator("TYP")
    /// 24-bit aircraft address in hexadecimal (`CODE/F00001`).
    public static let code = FPLItem18Indicator("CODE")
    /// En-route delay or holding: significant point followed by `HHMM`.
    public static let dle = FPLItem18Indicator("DLE")
    /// Operator, when not obvious from item 7.
    public static let opr = FPLItem18Indicator("OPR")
    /// Originator's address when the plan is filed through a third party.
    public static let orgn = FPLItem18Indicator("ORGN")
    /// Aircraft approach performance category (A–E, H) — IFR approaches.
    public static let per = FPLItem18Indicator("PER")
    /// Names of destination alternates entered as `ZZZZ` in item 16.
    public static let altn = FPLItem18Indicator("ALTN")
    /// En-route alternate(s) — IFR.
    public static let ralt = FPLItem18Indicator("RALT")
    /// Take-off alternate(s) — IFR.
    public static let talt = FPLItem18Indicator("TALT")
    /// Route to a revised destination aerodrome (re-clearance in flight) — IFR.
    public static let rif = FPLItem18Indicator("RIF")
    /// Plain-language remarks.
    public static let rmk = FPLItem18Indicator("RMK")

    /// Doc 4444 (2012) order of the standard indicators.
    public static let standardOrder: [FPLItem18Indicator] = [
        .sts, .pbn, .nav, .com, .dat, .sur, .dep, .dest, .dof, .reg, .eet, .sel, .typ, .code,
        .dle, .opr, .orgn, .per, .altn, .ralt, .talt, .rif, .rmk,
    ]

    /// Regional indicators in use in the EUR region (Eurocontrol IFPS). They are
    /// recognised when parsing; their exact semantics are defined by the regional
    /// documentation, not by Doc 4444.
    public static let regionalIndicators: [FPLItem18Indicator] = [
        FPLItem18Indicator("RVR"), FPLItem18Indicator("RFP"), FPLItem18Indicator("IFP"),
        FPLItem18Indicator("AWR"), FPLItem18Indicator("EUR"), FPLItem18Indicator("SRC"),
    ]

    /// Indicators that only make sense for IFR flights.
    public static let ifrOnlyIndicators: Set<FPLItem18Indicator> = [.per, .ralt, .talt, .rif]

    public var isStandard: Bool { Self.standardOrder.contains(self) }
    /// Standard or regional.
    public var isRecognised: Bool { isStandard || Self.regionalIndicators.contains(self) }

    /// Sorting rank: Doc 4444 order, unknown indicators just before `RMK`.
    public var sortRank: Double {
        if let i = Self.standardOrder.firstIndex(of: self) { return Double(i) }
        let rmk = Double(Self.standardOrder.count - 1)
        return rmk - 0.5
    }

    /// Short human-readable title for form labels.
    public var title: String {
        switch rawValue {
        case "STS": return "Special handling"
        case "PBN": return "PBN capabilities"
        case "NAV": return "Navigation equipment"
        case "COM": return "Communication equipment"
        case "DAT": return "Data link"
        case "SUR": return "Surveillance"
        case "DEP": return "Departure aerodrome name/location"
        case "DEST": return "Destination name/location"
        case "DOF": return "Date of flight"
        case "REG": return "Registration"
        case "EET": return "FIR boundary estimates"
        case "SEL": return "SELCAL"
        case "TYP": return "Aircraft type"
        case "CODE": return "Aircraft address (hex)"
        case "DLE": return "En-route delay"
        case "OPR": return "Operator"
        case "ORGN": return "Originator"
        case "PER": return "Performance category"
        case "ALTN": return "Alternate name/location"
        case "RALT": return "En-route alternates"
        case "TALT": return "Take-off alternate"
        case "RIF": return "Revised destination route"
        case "RMK": return "Remarks"
        default: return rawValue
        }
    }

    public var description: String { rawValue }

    public static func < (lhs: FPLItem18Indicator, rhs: FPLItem18Indicator) -> Bool {
        lhs.sortRank != rhs.sortRank ? lhs.sortRank < rhs.sortRank : lhs.rawValue < rhs.rawValue
    }
}

/// One `INDICATOR/text` element of item 18.
public struct FPLItem18Entry: Codable, Hashable, Sendable {
    public var indicator: FPLItem18Indicator
    /// The text after the oblique stroke, e.g. `261215` for DOF/.
    public var text: String

    public init(_ indicator: FPLItem18Indicator, _ text: String) {
        self.indicator = indicator
        self.text = text
    }

    /// `DOF/261215`, with the text made safe for transmission.
    public var formatted: String { indicator.rawValue + "/" + FPLText.freeText(text) }

    /// Entries sorted in Doc 4444 order. Entries with the same indicator keep
    /// their relative order.
    public static func sorted(_ entries: [FPLItem18Entry]) -> [FPLItem18Entry] {
        entries.enumerated()
            .sorted { a, b in
                a.element.indicator.sortRank != b.element.indicator.sortRank
                    ? a.element.indicator.sortRank < b.element.indicator.sortRank
                    : a.offset < b.offset
            }
            .map(\.element)
    }

    /// The complete item 18 text: sorted entries, or `0` when there are none.
    public static func formatted(_ entries: [FPLItem18Entry]) -> String {
        let parts = sorted(entries).compactMap { e -> String? in
            let t = FPLText.freeText(e.text)
            return t.isEmpty || e.indicator.rawValue.isEmpty ? nil : e.indicator.rawValue + "/" + t
        }
        return parts.isEmpty ? "0" : parts.joined(separator: " ")
    }

    /// Merges entries that use the same indicator into one (texts joined by a
    /// space), in Doc 4444 order. Many systems keep only one occurrence of an
    /// indicator, so duplicates should be merged before filing.
    public static func merged(_ entries: [FPLItem18Entry]) -> [FPLItem18Entry] {
        var order: [FPLItem18Indicator] = []
        var texts: [FPLItem18Indicator: [String]] = [:]
        for e in sorted(entries) {
            let t = FPLText.collapse(e.text)
            guard !t.isEmpty else { continue }
            if texts[e.indicator] == nil { order.append(e.indicator) }
            texts[e.indicator, default: []].append(t)
        }
        return order.map { FPLItem18Entry($0, (texts[$0] ?? []).joined(separator: " ")) }
    }

    /// Parses item 18 text (`DOF/261215 REG/OOABC RMK/...`). `0` gives an empty
    /// list. A new entry starts at every token beginning with a recognised
    /// indicator followed by `/`; other tokens continue the previous entry's
    /// text. Text before the first indicator is kept as a remark.
    public static func parse(_ text: String) -> [FPLItem18Entry] {
        let tokens = FPLText.tokens(text.uppercased())
        if tokens.isEmpty || tokens == ["0"] { return [] }
        var entries: [FPLItem18Entry] = []
        var orphan: [String] = []
        for token in tokens {
            if let slash = token.firstIndex(of: "/") {
                let ind = FPLItem18Indicator(String(token[..<slash]))
                if ind.isRecognised, String(token[..<slash]) == ind.rawValue {
                    entries.append(FPLItem18Entry(ind, String(token[token.index(after: slash)...])))
                    continue
                }
            }
            if entries.isEmpty {
                orphan.append(token)
            } else {
                let last = entries.count - 1
                entries[last].text = entries[last].text.isEmpty ? token : entries[last].text + " " + token
            }
        }
        if !orphan.isEmpty, orphan != ["0"] {
            entries.insert(FPLItem18Entry(.rmk, orphan.joined(separator: " ")), at: 0)
        }
        return entries
    }
}

/// One element of item 18 `EET/`: a FIR boundary designator or significant
/// point followed by the accumulated elapsed time from take-off, e.g.
/// `EHAA0035`.
public struct FPLEstimatedElapsedTime: Codable, Hashable, Sendable {
    /// FIR identifier (`EHAA`), significant point (`KOK`) or coordinate (`5130N00400E`).
    public var location: String
    public var elapsed: FPLDuration

    public init(location: String, elapsed: FPLDuration) {
        self.location = location
        self.elapsed = elapsed
    }

    /// Parses `EHAA0035`, `KOK0012`, `5130N00400E0020`. The location must be a
    /// valid designator (2–5 letters) or ICAO coordinate.
    public init?(text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard s.count >= 6 else { return nil }
        let loc = String(s.dropLast(4))
        guard let d = FPLDuration(hhmm: String(s.suffix(4))), FPLSignificantPoint(text: loc) != nil else { return nil }
        if case .bearingDistance? = FPLSignificantPoint(text: loc) { return nil }
        self.init(location: loc, elapsed: d)
    }

    /// `EHAA0035`.
    public var text: String { FPLText.code(location) + elapsed.hhmm }

    /// Parses the whole EET/ value; nil when any element is malformed.
    public static func parseList(_ text: String) -> [FPLEstimatedElapsedTime]? {
        let tokens = FPLText.tokens(text)
        var out: [FPLEstimatedElapsedTime] = []
        for t in tokens {
            guard let e = FPLEstimatedElapsedTime(text: t) else { return nil }
            out.append(e)
        }
        return out
    }

    /// `EHAA0035 LFFF0050`.
    public static func listText(_ items: [FPLEstimatedElapsedTime]) -> String {
        items.map(\.text).joined(separator: " ")
    }
}
