import Foundation

/// One present-weather (or recent-weather) group, e.g. `-RA`, `+TSRA`, `VCSH`, `FZFG`, `BR`.
///
/// Follows ICAO Annex 3 / WMO FM-15 coding: optional intensity (`-` light, `+` heavy) or
/// proximity (`VC`), up to one descriptor (more are accepted leniently), and one or more
/// phenomena.
public struct MetarPresentWeather: Codable, Hashable, Sendable, CustomStringConvertible {
    /// Intensity qualifier. Moderate has no sign.
    public enum Intensity: String, Codable, Hashable, Sendable, CaseIterable {
        case light = "-", moderate = "", heavy = "+"
    }

    /// Descriptors (characteristics) of the weather.
    public enum Descriptor: String, Codable, Hashable, Sendable, CaseIterable {
        case shallow = "MI", patches = "BC", partial = "PR", lowDrifting = "DR"
        case blowing = "BL", showers = "SH", thunderstorm = "TS", freezing = "FZ"
    }

    /// Weather phenomena: precipitation, obscuration and other.
    public enum Phenomenon: String, Codable, Hashable, Sendable, CaseIterable {
        // Precipitation
        case drizzle = "DZ", rain = "RA", snow = "SN", snowGrains = "SG", icePellets = "PL"
        case hail = "GR", smallHail = "GS", unknownPrecipitation = "UP", iceCrystals = "IC"
        // Obscuration
        case mist = "BR", fog = "FG", smoke = "FU", volcanicAsh = "VA", widespreadDust = "DU"
        case sand = "SA", haze = "HZ"
        // Other
        case dustWhirls = "PO", squalls = "SQ", funnelCloud = "FC", sandstorm = "SS", duststorm = "DS"

        /// Precipitation types (intensity applies to these).
        public var isPrecipitation: Bool {
            [.drizzle, .rain, .snow, .snowGrains, .icePellets, .hail, .smallHail, .unknownPrecipitation, .iceCrystals]
                .contains(self)
        }

        /// Obscurations that reduce visibility.
        public var isObscuration: Bool {
            [.mist, .fog, .smoke, .volcanicAsh, .widespreadDust, .sand, .haze].contains(self)
        }

        /// Lower-case English name ("rain", "small hail").
        public var name: String {
            switch self {
            case .drizzle: "drizzle"
            case .rain: "rain"
            case .snow: "snow"
            case .snowGrains: "snow grains"
            case .icePellets: "ice pellets"
            case .hail: "hail"
            case .smallHail: "small hail / snow pellets"
            case .unknownPrecipitation: "unknown precipitation"
            case .iceCrystals: "ice crystals"
            case .mist: "mist"
            case .fog: "fog"
            case .smoke: "smoke"
            case .volcanicAsh: "volcanic ash"
            case .widespreadDust: "widespread dust"
            case .sand: "sand"
            case .haze: "haze"
            case .dustWhirls: "dust/sand whirls"
            case .squalls: "squalls"
            case .funnelCloud: "funnel cloud"
            case .sandstorm: "sandstorm"
            case .duststorm: "duststorm"
            }
        }
    }

    /// Intensity (applies to precipitation, duststorm/sandstorm and funnel cloud).
    public var intensity: Intensity
    /// `VC` — in the vicinity (8–16 km from the aerodrome reference point).
    public var inVicinity: Bool
    /// Descriptors (normally at most one).
    public var descriptors: [Descriptor]
    /// Phenomena, in report order (dominant first).
    public var phenomena: [Phenomenon]
    /// `//` — present weather not observable by the automatic station.
    public var isNotObservable: Bool
    /// The group as it appeared in the report.
    public var code: String

    /// Creates a value from already-decoded components.
    public init(intensity: Intensity = .moderate, inVicinity: Bool = false, descriptors: [Descriptor] = [],
                phenomena: [Phenomenon] = [], isNotObservable: Bool = false, code: String = "") {
        self.intensity = intensity
        self.inVicinity = inVicinity
        self.descriptors = descriptors
        self.phenomena = phenomena
        self.isNotObservable = isNotObservable
        self.code = code
    }

    /// Parses a weather group. Returns nil when the text is not a valid group.
    public init?(code: String) {
        let s = code.uppercased()
        if s == "//" {
            self.init(isNotObservable: true, code: s)
            return
        }
        var rest = Substring(s)
        var intensity = Intensity.moderate
        var vicinity = false
        if rest.hasPrefix("+") { intensity = .heavy; rest = rest.dropFirst() }
        else if rest.hasPrefix("-") { intensity = .light; rest = rest.dropFirst() }
        if rest.hasPrefix("VC") { vicinity = true; rest = rest.dropFirst(2) }
        guard !rest.isEmpty, rest.count % 2 == 0 else { return nil }
        var descriptors: [Descriptor] = []
        var phenomena: [Phenomenon] = []
        while !rest.isEmpty {
            let pair = String(rest.prefix(2))
            rest = rest.dropFirst(2)
            if phenomena.isEmpty, let d = Descriptor(rawValue: pair), !descriptors.contains(d) {
                descriptors.append(d)
            } else if let p = Phenomenon(rawValue: pair), !phenomena.contains(p) {
                phenomena.append(p)
            } else {
                return nil
            }
        }
        // A descriptor on its own is only meaningful for TS (thunderstorm) and SH (VCSH).
        if phenomena.isEmpty {
            guard descriptors.count == 1, descriptors[0] == .thunderstorm || descriptors[0] == .showers else { return nil }
            if descriptors[0] == .showers && !vicinity { return nil }
        }
        self.init(intensity: intensity, inVicinity: vicinity, descriptors: descriptors, phenomena: phenomena, code: s)
    }

    /// Contains falling precipitation of any kind. Snow or sand raised from the ground
    /// (`BLSN`, `DRSN`) is not precipitation.
    public var hasPrecipitation: Bool {
        phenomena.contains { $0.isPrecipitation } && !descriptors.contains(.blowing) && !descriptors.contains(.lowDrifting)
    }
    /// Thunderstorm (`TS`), including in the vicinity.
    public var isThunderstorm: Bool { descriptors.contains(.thunderstorm) }
    /// Freezing precipitation or freezing fog (`FZ`).
    public var isFreezing: Bool { descriptors.contains(.freezing) }
    /// Freezing precipitation (`FZRA`, `FZDZ`, `FZUP`) — serious icing risk.
    public var isFreezingPrecipitation: Bool { isFreezing && hasPrecipitation }
    /// Heavy precipitation (`+RA`, `+SHSN`…).
    public var isHeavyPrecipitation: Bool { intensity == .heavy && hasPrecipitation }
    /// Tornado / waterspout (`+FC`).
    public var isTornado: Bool { intensity == .heavy && phenomena.contains(.funnelCloud) }

    /// Phenomena that are hazardous to light aircraft regardless of visibility:
    /// thunderstorm, hail, freezing precipitation, squalls, funnel cloud, sand/dust storm, volcanic ash.
    public var isHazardous: Bool {
        isThunderstorm || isFreezingPrecipitation
            || phenomena.contains { [.hail, .squalls, .funnelCloud, .sandstorm, .duststorm, .volcanicAsh].contains($0) }
    }

    public var description: String { code.isEmpty ? reconstructedCode : code }

    /// The group rebuilt from its parts.
    public var reconstructedCode: String {
        if isNotObservable { return "//" }
        return intensity.rawValue + (inVicinity ? "VC" : "") + descriptors.map(\.rawValue).joined()
            + phenomena.map(\.rawValue).joined()
    }

    /// Plain English, e.g. "light rain", "thunderstorm with heavy rain", "showers in the vicinity",
    /// "freezing fog", "patches of fog".
    ///
    /// The intensity qualifies the precipitation (WMO No. 306 / ICAO Annex 3): `+TSRA` is a
    /// thunderstorm with heavy rain, not a "heavy thunderstorm".
    public var plainLanguage: String {
        if isNotObservable { return "present weather not observable (automatic station)" }
        if isTornado { return "tornado or waterspout" + (inVicinity ? " in the vicinity" : "") }
        var core = phenomena.map(\.name).joined(separator: " and ")
        if descriptors.contains(.thunderstorm) && !phenomena.isEmpty {
            var precipitation = core
            switch intensity {
            case .light: precipitation = "light \(precipitation)"
            case .heavy: precipitation = "heavy \(precipitation)"
            case .moderate: if hasPrecipitation && !inVicinity { precipitation = "moderate \(precipitation)" }
            }
            for d in descriptors.reversed() where d != .thunderstorm {
                if d == .freezing { precipitation = "freezing \(precipitation)" }
                else if d == .showers { precipitation += " showers" }
            }
            core = "thunderstorm with \(precipitation)"
            if inVicinity { core += " in the vicinity" }
            return core
        }
        for d in descriptors.reversed() {
            switch d {
            case .showers: core = core.isEmpty ? "showers" : "\(core) showers"
            case .thunderstorm: core = core.isEmpty ? "thunderstorm" : "thunderstorm with \(core)"
            case .freezing: core = "freezing \(core)"
            case .shallow: core = "shallow \(core)"
            case .patches: core = "patches of \(core)"
            case .partial: core = "partial \(core)"
            case .lowDrifting: core = "low drifting \(core)"
            case .blowing: core = "blowing \(core)"
            }
        }
        switch intensity {
        case .light: core = "light \(core)"
        case .heavy: core = "heavy \(core)"
        case .moderate: if hasPrecipitation && !inVicinity { core = "moderate \(core)" }
        }
        if inVicinity { core += " in the vicinity" }
        return core.trimmingCharacters(in: .whitespaces)
    }
}
