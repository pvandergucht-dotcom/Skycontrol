import Foundation

/// One cloud group — `FEW012`, `BKN008CB`, `SCT030TCU`, `OVC///`, `//////CB` — or a vertical
/// visibility group `VV002` / `VV///` (sky obscured).
///
/// Heights are in feet above aerodrome level (the coded value is in hundreds of feet).
public struct MetarCloudLayer: Codable, Hashable, Sendable, CustomStringConvertible {
    /// Amount of cloud.
    public enum Cover: String, Codable, Hashable, Sendable, CaseIterable {
        case few = "FEW", scattered = "SCT", broken = "BKN", overcast = "OVC"
        /// Sky obscured; the height is the vertical visibility.
        case verticalVisibility = "VV"
        /// Cloud detected but amount not observable (automatic station, `///`).
        case notObserved = "///"

        /// Oktas range of the cover.
        public var oktas: ClosedRange<Int>? {
            switch self {
            case .few: 1...2
            case .scattered: 3...4
            case .broken: 5...7
            case .overcast: 8...8
            case .verticalVisibility: 8...8
            case .notObserved: nil
            }
        }

        /// BKN, OVC and VV form a ceiling (ICAO / FAA convention).
        public var formsCeiling: Bool { self == .broken || self == .overcast || self == .verticalVisibility }

        /// "few", "scattered", "broken", "overcast".
        public var name: String {
            switch self {
            case .few: "few"
            case .scattered: "scattered"
            case .broken: "broken"
            case .overcast: "overcast"
            case .verticalVisibility: "sky obscured"
            case .notObserved: "cloud (amount not observed)"
            }
        }
    }

    /// Significant convective cloud type.
    public enum CloudType: String, Codable, Hashable, Sendable, CaseIterable {
        case cumulonimbus = "CB", toweringCumulus = "TCU"
        /// Automatic station could not determine the cloud type (`///`).
        case notObserved = "///"

        public var name: String {
            switch self {
            case .cumulonimbus: "cumulonimbus"
            case .toweringCumulus: "towering cumulus"
            case .notObserved: "type not observed"
            }
        }
    }

    /// Amount of cloud (or vertical visibility).
    public var cover: Cover
    /// Base in ft above aerodrome level (vertical visibility for `VV`); nil when not observed.
    public var heightFt: Double?
    /// CB / TCU when reported.
    public var type: CloudType?
    /// The group as it appeared in the report.
    public var code: String

    /// Creates a value from already-decoded components.
    public init(cover: Cover, heightFt: Double?, type: CloudType? = nil, code: String = "") {
        self.cover = cover
        self.heightFt = heightFt
        self.type = type
        self.code = code
    }

    /// Parses a cloud or vertical-visibility group. Returns nil for anything else.
    public init?(code: String) {
        let s = code.uppercased()
        if s.hasPrefix("VV") {
            let h = s.dropFirst(2)
            guard h.count == 3 else { return nil }
            if h.wxIsSlashes { self.init(cover: .verticalVisibility, heightFt: nil, code: s); return }
            guard h.wxIsDigits, let v = Int(h) else { return nil }
            self.init(cover: .verticalVisibility, heightFt: Double(v) * 100, code: s)
            return
        }
        guard s.count >= 6, let cover = Cover(rawValue: String(s.prefix(3))), cover != .verticalVisibility else { return nil }
        let heightPart = s.dropFirst(3).prefix(3)
        let typePart = String(s.dropFirst(6))
        var height: Double?
        if heightPart.wxIsSlashes {
            height = nil
        } else if heightPart.wxIsDigits, let v = Int(heightPart) {
            height = Double(v) * 100
        } else {
            return nil
        }
        var type: CloudType?
        if !typePart.isEmpty {
            guard let t = CloudType(rawValue: typePart) else { return nil }
            type = t
        }
        // "//////" with neither height nor type is still a valid "nothing observed" group.
        self.init(cover: cover, heightFt: height, type: type, code: s)
    }

    /// True for CB or TCU.
    public var isConvective: Bool { type == .cumulonimbus || type == .toweringCumulus }

    /// "BKN 2500 ft CB".
    public var description: String {
        let h = heightFt.map { "\(wxRoundedInt($0)) ft" } ?? "height unknown"
        let t = type.flatMap { $0 == .notObserved ? nil : " \($0.rawValue)" } ?? ""
        return "\(cover.rawValue) \(h)\(t)"
    }

    /// Plain English, e.g. "broken at 2500 ft (cumulonimbus)", "sky obscured, vertical visibility 200 ft".
    public var plainLanguage: String {
        if cover == .verticalVisibility {
            if let h = heightFt { return "sky obscured, vertical visibility \(wxRoundedInt(h)) ft" }
            return "sky obscured, vertical visibility not available"
        }
        var s = cover.name
        if let h = heightFt { s += " at \(wxRoundedInt(h)) ft" } else { s += ", height not observed" }
        if let t = type, t != .notObserved { s += " (\(t.name))" }
        return s
    }
}

/// Codes for "no cloud" in METAR/TAF.
public enum MetarSkyClearCode: String, Codable, Hashable, Sendable, CaseIterable {
    /// No cloud below 5000 ft (or MSA), no CB/TCU — ICAO.
    case noSignificantCloud = "NSC"
    /// No cloud detected by the automatic system.
    case noCloudDetected = "NCD"
    /// Sky clear (manual, mainly US).
    case skyClear = "SKC"
    /// No cloud below 12 000 ft detected by the automatic system (US).
    case clear = "CLR"

    public var plainLanguage: String {
        switch self {
        case .noSignificantCloud: "No significant cloud"
        case .noCloudDetected: "No cloud detected (automatic station)"
        case .skyClear: "Sky clear"
        case .clear: "No cloud below 12 000 ft (automatic station)"
        }
    }
}
