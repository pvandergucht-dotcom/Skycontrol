import Foundation

/// The weather elements shared by a METAR body, a METAR trend and every TAF group:
/// wind, visibility (or CAVOK), RVR, present weather, cloud and NATO colour state.
///
/// In a change group (TAF BECMG/TEMPO/PROB, METAR trend) only the elements that change are
/// present; use `applying(_:)` to overlay a change on the prevailing conditions.
public struct WeatherConditions: Codable, Hashable, Sendable {
    /// Surface wind (true).
    public var wind: MetarWind?
    /// Prevailing visibility (with optional minimum directional visibility).
    public var visibility: MetarVisibility?
    /// `CAVOK`: visibility ≥ 10 km, no cloud below 5000 ft (or MSA if higher), no CB/TCU,
    /// no significant weather.
    public var isCAVOK: Bool
    /// Runway visual range groups.
    public var runwayVisualRanges: [MetarRunwayVisualRange]
    /// Present weather groups, in report order.
    public var weather: [MetarPresentWeather]
    /// `NSW` — no significant weather (end of previously forecast weather; TAF/trend only).
    public var isNoSignificantWeather: Bool
    /// Cloud and vertical-visibility groups, in report order (lowest first).
    public var clouds: [MetarCloudLayer]
    /// `NSC`, `NCD`, `SKC` or `CLR`.
    public var skyClear: MetarSkyClearCode?
    /// Reported NATO colour state (military aerodromes).
    public var natoColour: NATOColourCode?

    /// Creates a value from already-decoded components.
    public init(wind: MetarWind? = nil, visibility: MetarVisibility? = nil, isCAVOK: Bool = false,
                runwayVisualRanges: [MetarRunwayVisualRange] = [], weather: [MetarPresentWeather] = [],
                isNoSignificantWeather: Bool = false, clouds: [MetarCloudLayer] = [],
                skyClear: MetarSkyClearCode? = nil, natoColour: NATOColourCode? = nil) {
        self.wind = wind
        self.visibility = visibility
        self.isCAVOK = isCAVOK
        self.runwayVisualRanges = runwayVisualRanges
        self.weather = weather
        self.isNoSignificantWeather = isNoSignificantWeather
        self.clouds = clouds
        self.skyClear = skyClear
        self.natoColour = natoColour
    }

    /// True when no element at all was given.
    public var isEmpty: Bool {
        wind == nil && visibility == nil && !isCAVOK && runwayVisualRanges.isEmpty && weather.isEmpty
            && !isNoSignificantWeather && clouds.isEmpty && skyClear == nil && natoColour == nil
    }

    // MARK: - Derived values

    /// Prevailing visibility in metres (10 000 for CAVOK); nil when unknown.
    public var prevailingVisibilityMetres: Double? {
        if isCAVOK { return 10_000 }
        return visibility?.metres
    }

    /// The layer that forms the ceiling: the lowest BKN, OVC or VV layer.
    /// A `VV///` (sky obscured, vertical visibility unknown) counts as a ceiling at 0 ft;
    /// BKN/OVC layers with an unknown height are ignored.
    public var ceilingLayer: MetarCloudLayer? {
        clouds.filter { $0.cover.formsCeiling && ($0.heightFt != nil || $0.cover == .verticalVisibility) }
            .min { ($0.heightFt ?? 0) < ($1.heightFt ?? 0) }
    }

    /// Ceiling in ft above aerodrome level (lowest BKN/OVC/VV); nil when there is no ceiling.
    public var ceilingFt: Double? {
        guard let layer = ceilingLayer else { return nil }
        return layer.heightFt ?? 0
    }

    /// Base of the lowest reported cloud layer of any amount (FEW or more).
    public var lowestCloudBaseFt: Double? {
        clouds.compactMap { $0.cover == .verticalVisibility ? ($0.heightFt ?? 0) : $0.heightFt }.min()
    }

    /// Base of the lowest layer of SCT (3/8) or more, as used by the NATO colour states.
    public var significantCloudBaseFt: Double? {
        clouds.filter { [.scattered, .broken, .overcast, .verticalVisibility].contains($0.cover) }
            .compactMap { $0.cover == .verticalVisibility ? ($0.heightFt ?? 0) : $0.heightFt }.min()
    }

    /// FAA flight category; nil when the visibility is unknown. Statute-mile reports are
    /// classified with the mile thresholds, metric reports with the metre thresholds.
    /// When `hasCeilingOfUnknownHeight` is true the category may be too optimistic.
    public var flightCategory: WeatherFlightCategory? {
        guard let vis = prevailingVisibilityMetres else { return nil }
        if !isCAVOK, let v = visibility, v.reportedUnit == .statuteMiles, let sm = v.statuteMiles {
            return .from(ceilingFt: ceilingFt, visibilityStatuteMiles: sm)
        }
        return .from(ceilingFt: ceilingFt, visibilityMetres: vis)
    }

    /// True when a BKN or OVC layer is reported without a height (`BKN///`, automatic
    /// station): a ceiling exists but its height is unknown, so `ceilingFt` may be too high.
    public var hasCeilingOfUnknownHeight: Bool {
        clouds.contains { ($0.cover == .broken || $0.cover == .overcast) && $0.heightFt == nil }
    }

    /// Base of the lowest layer whose amount was not observed (`///015`, automatic station);
    /// such a layer may form a ceiling.
    public var lowestCloudOfUnknownAmountFt: Double? {
        clouds.filter { $0.cover == .notObserved }.compactMap(\.heightFt).min()
    }

    /// True when the report says anything usable about cloud: CAVOK, NSC/NCD/SKC/CLR, or at
    /// least one layer with a known height (or a vertical-visibility group).
    public var hasCloudInformation: Bool {
        isCAVOK || skyClear != nil || clouds.contains { $0.heightFt != nil || $0.cover == .verticalVisibility }
    }

    /// NATO colour state computed from the cloud and visibility (approximate — see
    /// `NATOColourState.computed`); nil when the visibility is unknown.
    public var computedNATOColour: NATOColourState? {
        guard let vis = prevailingVisibilityMetres else { return nil }
        return .computed(cloudBaseFt: significantCloudBaseFt, visibilityMetres: vis)
    }

    /// Thunderstorm in present weather (also in the vicinity).
    public var hasThunderstorm: Bool { weather.contains { $0.isThunderstorm } }
    /// CB or TCU reported in the cloud groups.
    public var hasConvectiveCloud: Bool { clouds.contains { $0.isConvective } }
    /// Freezing rain/drizzle.
    public var hasFreezingPrecipitation: Bool { weather.contains { $0.isFreezingPrecipitation } }
    /// Heavy precipitation.
    public var hasHeavyPrecipitation: Bool { weather.contains { $0.isHeavyPrecipitation } }
    /// Any phenomenon hazardous to light aircraft (see `MetarPresentWeather.isHazardous`).
    public var hasHazardousWeather: Bool { weather.contains { $0.isHazardous } }

    // MARK: - Merging

    /// Overlays a change group (BECMG, TEMPO, PROB, trend) on these conditions: every element
    /// present in `change` replaces the corresponding element here. CAVOK replaces visibility,
    /// weather and cloud; NSW clears the weather; NSC/NCD clear the cloud groups.
    public func applying(_ change: WeatherConditions) -> WeatherConditions {
        var r = self
        if let w = change.wind { r.wind = w }
        if change.isCAVOK {
            r.isCAVOK = true
            r.visibility = nil
            r.clouds = []
            r.skyClear = nil
            r.weather = []
            r.isNoSignificantWeather = false
            r.runwayVisualRanges = []
        } else {
            let touchesSky = change.visibility != nil || !change.clouds.isEmpty || change.skyClear != nil
                || !change.weather.isEmpty || change.isNoSignificantWeather
            if r.isCAVOK && touchesSky {
                // Expand CAVOK into explicit elements before modifying part of it.
                r.isCAVOK = false
                if r.visibility == nil { r.visibility = .tenKilometresOrMore }
                if r.clouds.isEmpty && r.skyClear == nil { r.skyClear = .noSignificantCloud }
            }
            if let v = change.visibility { r.visibility = v }
            if !change.weather.isEmpty {
                r.weather = change.weather
                r.isNoSignificantWeather = false
            }
            if change.isNoSignificantWeather {
                r.weather = []
                r.isNoSignificantWeather = true
            }
            if !change.clouds.isEmpty {
                r.clouds = change.clouds
                r.skyClear = nil
            }
            if let sc = change.skyClear {
                r.skyClear = sc
                r.clouds = []
            }
        }
        if !change.runwayVisualRanges.isEmpty { r.runwayVisualRanges = change.runwayVisualRanges }
        if let c = change.natoColour { r.natoColour = c }
        return r
    }

    /// Replacement for a TAF `FM` group: the new conditions supersede everything. Elements an
    /// `FM` group must contain but omitted (wind, visibility, cloud) are carried over rather
    /// than assumed fine; weather not mentioned is considered ended.
    func replacedByFromGroup(_ new: WeatherConditions) -> WeatherConditions {
        var r = new
        if r.wind == nil { r.wind = wind }
        if !r.isCAVOK {
            if r.visibility == nil {
                if isCAVOK { r.visibility = .tenKilometresOrMore } else { r.visibility = visibility }
            }
            if r.clouds.isEmpty && r.skyClear == nil {
                if isCAVOK { r.skyClear = .noSignificantCloud } else { r.clouds = clouds; r.skyClear = skyClear }
            }
        }
        if r.natoColour == nil { r.natoColour = natoColour }
        return r
    }

    // MARK: - Text

    /// One-line plain-English summary, e.g.
    /// "wind 240° at 15 kt gusting 25 kt, visibility 4000 m, light rain, broken at 1200 ft".
    public var plainLanguageSummary: String {
        var parts: [String] = []
        if let w = wind {
            if w.isCalm { parts.append("calm wind") }
            else if let d = w.directionTrue {
                var s = String(format: "wind %03d° at %d kt", wxRoundedInt(d), wxRoundedInt(w.speedKt))
                if let g = w.gustKt { s += " gusting \(wxRoundedInt(g)) kt" }
                parts.append(s)
            } else {
                var s = "variable wind \(wxRoundedInt(w.speedKt)) kt"
                if let g = w.gustKt { s += " gusting \(wxRoundedInt(g)) kt" }
                parts.append(s)
            }
        }
        if isCAVOK {
            parts.append("CAVOK")
        } else if let v = visibility {
            parts.append("visibility " + (v.metres == nil ? "not observed" : v.description))
        }
        if isNoSignificantWeather { parts.append("no significant weather") }
        parts.append(contentsOf: weather.map(\.plainLanguage))
        if let sc = skyClear { parts.append(sc.plainLanguage.lowercased()) }
        parts.append(contentsOf: clouds.map(\.plainLanguage))
        if let c = natoColour { parts.append("colour \(c.code)") }
        return parts.isEmpty ? "no change" : parts.joined(separator: ", ")
    }

    // MARK: - Parsing

    /// Tries to parse the element at `tokens[index]` (possibly together with the next token,
    /// for `1 1/2SM`), storing it in `conditions`. Advances `index` and returns true when the
    /// token was recognised.
    static func consumeElement(_ tokens: [String], at index: inout Int, into c: inout WeatherConditions) -> Bool {
        guard index < tokens.count else { return false }
        let t = tokens[index]

        if let w = MetarWind(code: t) {
            c.wind = w
            index += 1
            return true
        }
        if isMissingWind(t) {
            index += 1
            return true
        }
        if let sector = MetarWind.parseVariableSector(t) {
            if var w = c.wind {
                w.variableFromTrue = sector.from
                w.variableToTrue = sector.to
                w.code += " " + t
                c.wind = w
            }
            index += 1
            return true
        }
        switch t {
        case "CAVOK":
            c.isCAVOK = true
            index += 1
            return true
        case "NSW":
            c.isNoSignificantWeather = true
            index += 1
            return true
        case "NDV":
            if var v = c.visibility { v.noDirectionalVariation = true; c.visibility = v }
            index += 1
            return true
        default:
            break
        }
        if let sky = MetarSkyClearCode(rawValue: t) {
            c.skyClear = sky
            index += 1
            return true
        }
        if let colour = NATOColourCode(code: t) {
            c.natoColour = colour
            index += 1
            return true
        }
        // Two-part statute miles: "1 1/2SM".
        if t.count <= 2, t.wxIsDigits, index + 1 < tokens.count, tokens[index + 1].hasSuffix("SM"),
           tokens[index + 1].contains("/"), let v = MetarVisibility.parseStatuteMiles(t + " " + tokens[index + 1]) {
            setPrevailingVisibility(v, in: &c)
            index += 2
            return true
        }
        if let v = MetarVisibility.parseMetric(t) ?? MetarVisibility.parseStatuteMiles(t) ?? MetarVisibility.parseKilometres(t) {
            if let existing = c.visibility, existing.metres != nil, v.reportedUnit == .metres, let m = v.metres {
                // A second 4-digit group is a minimum visibility without direction.
                var e = existing
                e.minimum = MetarDirectionalVisibility(metres: m, direction: nil, code: t)
                c.visibility = e
            } else {
                setPrevailingVisibility(v, in: &c)
            }
            index += 1
            return true
        }
        if let d = MetarDirectionalVisibility(code: t) {
            if var v = c.visibility {
                v.minimum = d
                c.visibility = v
            } else {
                c.visibility = MetarVisibility(metres: d.metres, minimum: d, code: t)
            }
            index += 1
            return true
        }
        if t.hasPrefix("R"), let rvr = MetarRunwayVisualRange(code: t) {
            c.runwayVisualRanges.append(rvr)
            index += 1
            return true
        }
        if let wx = MetarPresentWeather(code: t) {
            c.weather.append(wx)
            index += 1
            return true
        }
        if let layer = MetarCloudLayer(code: t) {
            c.clouds.append(layer)
            index += 1
            return true
        }
        return false
    }

    private static func setPrevailingVisibility(_ v: MetarVisibility, in c: inout WeatherConditions) {
        var nv = v
        if let existingMin = c.visibility?.minimum { nv.minimum = existingMin }
        c.visibility = nv
    }

    /// `/////KT`, `/////MPS` — wind not available.
    private static func isMissingWind(_ t: String) -> Bool {
        for suffix in ["KT", "MPS", "KMH"] where t.hasSuffix(suffix) {
            let body = t.dropLast(suffix.count)
            return body.count >= 5 && body.wxIsSlashes
        }
        return false
    }
}
