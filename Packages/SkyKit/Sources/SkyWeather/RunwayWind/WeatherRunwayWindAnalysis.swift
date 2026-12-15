import Foundation
import SkyCore

/// Wind components for one runway end (the direction of take-off or landing).
public struct WeatherRunwayWindComponents: Hashable, Sendable, Identifiable {
    /// Side the crosswind blows from, seen from the aircraft lined up on the runway.
    public enum CrosswindSide: String, Hashable, Sendable, CaseIterable {
        case left, right, none
    }

    /// Unique within one analysis even when two runway ends share a designator
    /// (e.g. a paved and a grass "07"): "25L#3".
    public var id: String { "\(runwayIdent)#\(inputIndex)" }
    /// Runway end designator, e.g. "25L".
    public var runwayIdent: String
    /// Position of the runway end in the list given to the analysis.
    public var inputIndex: Int
    /// True heading used for the computation.
    public var runwayHeadingTrue: Double
    /// True when the heading came from the designator (×10, magnetic) rather than the true heading.
    public var headingFromDesignator: Bool
    /// Steady headwind component in kt; negative is a tailwind. 0 when the wind direction is variable.
    public var headwindKt: Double
    /// Steady crosswind component in kt (absolute value). For variable wind this is the full
    /// speed (worst case).
    public var crosswindKt: Double
    /// Side the steady crosswind comes from.
    public var crosswindSide: CrosswindSide
    /// Headwind component of the gust (negative = tailwind).
    public var gustHeadwindKt: Double?
    /// Crosswind component of the gust (absolute value).
    public var gustCrosswindKt: Double?
    /// Worst crosswind over the variable sector (if any), including gusts.
    public var maximumCrosswindKt: Double
    /// Worst tailwind (≥ 0) over the variable sector (if any), including gusts.
    public var maximumTailwindKt: Double
    /// True when the wind direction is variable (VRB): only worst-case values are meaningful.
    public var isDirectionVariable: Bool

    /// Creates a value from already-decoded components.
    public init(runwayIdent: String, inputIndex: Int = 0, runwayHeadingTrue: Double, headingFromDesignator: Bool = false,
                headwindKt: Double, crosswindKt: Double, crosswindSide: CrosswindSide,
                gustHeadwindKt: Double? = nil, gustCrosswindKt: Double? = nil,
                maximumCrosswindKt: Double, maximumTailwindKt: Double, isDirectionVariable: Bool = false) {
        self.runwayIdent = runwayIdent
        self.inputIndex = inputIndex
        self.runwayHeadingTrue = runwayHeadingTrue
        self.headingFromDesignator = headingFromDesignator
        self.headwindKt = headwindKt
        self.crosswindKt = crosswindKt
        self.crosswindSide = crosswindSide
        self.gustHeadwindKt = gustHeadwindKt
        self.gustCrosswindKt = gustCrosswindKt
        self.maximumCrosswindKt = maximumCrosswindKt
        self.maximumTailwindKt = maximumTailwindKt
        self.isDirectionVariable = isDirectionVariable
    }

    /// Steady tailwind (≥ 0).
    public var tailwindKt: Double { max(0, -headwindKt) }
    /// True when the steady wind gives a tailwind of at least 0.5 kt.
    public var isTailwind: Bool { headwindKt <= -0.5 }

    /// "RWY 25: headwind 14 kt, crosswind 5 kt from the left (gusts: headwind 23 kt, crosswind 8 kt)".
    public var summary: String {
        if isDirectionVariable {
            return "RWY \(runwayIdent): variable wind — up to \(wxRoundedInt(maximumCrosswindKt)) kt crosswind or tailwind possible"
        }
        let hw = wxRoundedInt(abs(headwindKt))
        var s = "RWY \(runwayIdent): " + (isTailwind ? "tailwind \(hw) kt" : "headwind \(hw) kt")
        let xw = wxRoundedInt(crosswindKt)
        if xw > 0, crosswindSide != .none {
            s += ", crosswind \(xw) kt from the \(crosswindSide.rawValue)"
        } else {
            s += ", no crosswind"
        }
        if let gh = gustHeadwindKt, let gx = gustCrosswindKt {
            let ghText = gh <= -0.5 ? "tailwind \(wxRoundedInt(abs(gh))) kt" : "headwind \(wxRoundedInt(abs(gh))) kt"
            s += " (gusts: \(ghText), crosswind \(wxRoundedInt(gx)) kt)"
        }
        return s
    }
}

/// Headwind/crosswind components of a surface wind on every runway end of an aerodrome,
/// and the best runway (most headwind, then least crosswind).
///
/// METAR/TAF winds are true; runway ends use their `trueHeading` when known, otherwise the
/// designator × 10 (magnetic) converted to true with the supplied variation (east positive).
public struct WeatherRunwayWindAnalysis: Hashable, Sendable {
    /// Wind direction, degrees true; nil for variable wind.
    public var windDirectionTrue: Double?
    /// Mean wind speed, kt.
    public var windSpeedKt: Double
    /// Gust speed, kt.
    public var gustKt: Double?
    /// Start (anticlockwise extreme) of the variable sector (`dddVddd`), degrees true.
    public var variableFromTrue: Double?
    /// End (clockwise extreme) of the variable sector, degrees true.
    public var variableToTrue: Double?
    /// Components per runway end, in input order (ends without a usable heading are skipped).
    public var components: [WeatherRunwayWindComponents]

    /// Analyses a wind (true) on the given runway ends.
    ///
    /// Non-finite inputs are treated as unknown: a NaN direction as variable, a NaN/∞ speed
    /// as calm, a NaN/∞ variation as 0°, an incomplete variable sector as none.
    /// - Parameters:
    ///   - magneticVariation: degrees, east positive (used only for ends without `trueHeading`).
    ///   - variableFromTrue/variableToTrue: optional variable sector to compute worst cases.
    public init(wind: Wind, runwayEnds: [RunwayEnd], magneticVariation: Double = 0,
                variableFromTrue: Double? = nil, variableToTrue: Double? = nil) {
        self.init(direction: wind.directionTrue, speed: wind.speedKt, gust: wind.gustKt,
                  sectorFrom: variableFromTrue, sectorTo: variableToTrue,
                  runwayEnds: runwayEnds, magneticVariation: magneticVariation)
    }

    /// Analyses a METAR/TAF wind group (handles VRB, calm and variable sectors).
    public init(metarWind: MetarWind, runwayEnds: [RunwayEnd], magneticVariation: Double = 0) {
        self.init(direction: metarWind.isCalm ? 0 : metarWind.directionTrue, speed: metarWind.isCalm ? 0 : metarWind.speedKt,
                  gust: metarWind.gustKt, sectorFrom: metarWind.variableFromTrue, sectorTo: metarWind.variableToTrue,
                  runwayEnds: runwayEnds, magneticVariation: magneticVariation)
    }

    /// Analyses a METAR/TAF wind for every runway of an airport.
    public init(metarWind: MetarWind, airport: Airport, magneticVariation: Double = 0) {
        self.init(metarWind: metarWind, runwayEnds: airport.runwayEnds, magneticVariation: magneticVariation)
    }

    private init(direction: Double?, speed: Double, gust: Double?, sectorFrom: Double?, sectorTo: Double?,
                 runwayEnds: [RunwayEnd], magneticVariation: Double) {
        // Non-finite values (NaN/∞ from a bad source) are treated as unknown rather than
        // allowed to propagate into the components (or trap in integer conversions).
        let direction = direction.flatMap { $0.isFinite ? Geodesy.normalize($0) : nil }
        let speed = speed.isFinite ? max(0, speed) : 0
        let gust = gust.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        var sectorFrom = sectorFrom.flatMap { $0.isFinite ? Geodesy.normalize($0) : nil }
        var sectorTo = sectorTo.flatMap { $0.isFinite ? Geodesy.normalize($0) : nil }
        if sectorFrom == nil || sectorTo == nil { sectorFrom = nil; sectorTo = nil }
        let variation = magneticVariation.isFinite ? magneticVariation : 0
        windDirectionTrue = direction
        windSpeedKt = speed
        gustKt = gust
        variableFromTrue = sectorFrom
        variableToTrue = sectorTo
        components = runwayEnds.enumerated().compactMap { index, end in
            guard let heading = Self.runwayHeadingTrue(for: end, magneticVariation: variation) else { return nil }
            return Self.components(runway: end.ident, index: index, headingTrue: heading,
                                   fromDesignator: !(end.trueHeading?.isFinite ?? false),
                                   direction: direction, speed: speed, gust: gust,
                                   sectorFrom: sectorFrom, sectorTo: sectorTo)
        }
    }

    /// True heading of a runway end: `trueHeading`, or designator × 10 (magnetic) + variation.
    public static func runwayHeadingTrue(for end: RunwayEnd, magneticVariation: Double) -> Double? {
        if let t = end.trueHeading, t.isFinite { return Geodesy.normalize(t) }
        guard let m = end.nominalMagneticHeading, magneticVariation.isFinite else { return nil }
        return Geodesy.normalize(m + magneticVariation)
    }

    /// Steady headwind (negative = tailwind) and signed crosswind (positive = from the right).
    public static func components(windDirectionTrue: Double, speedKt: Double,
                                  runwayHeadingTrue: Double) -> (headwind: Double, crosswind: Double) {
        Wind(directionTrue: windDirectionTrue, speedKt: speedKt).components(relativeTo: runwayHeadingTrue)
    }

    /// True when the wind gives no runway preference (calm or variable direction).
    public var hasRunwayPreference: Bool { windDirectionTrue != nil && windSpeedKt >= 0.5 }

    /// Runway ends ordered best first: most headwind, then least crosswind, then input order
    /// (deterministic for parallel runways).
    public var ranked: [WeatherRunwayWindComponents] {
        components.sorted {
            if abs($0.headwindKt - $1.headwindKt) > 0.05 { return $0.headwindKt > $1.headwindKt }
            if abs($0.crosswindKt - $1.crosswindKt) > 0.05 { return $0.crosswindKt < $1.crosswindKt }
            return $0.inputIndex < $1.inputIndex
        }
    }

    /// The runway end with the most headwind; nil when the wind is calm or variable
    /// (no preference — use the aerodrome's preferential runway) or no runway is known.
    public var best: WeatherRunwayWindComponents? {
        hasRunwayPreference ? ranked.first : nil
    }

    // MARK: - Internals

    private static func components(runway: String, index: Int, headingTrue: Double, fromDesignator: Bool, direction: Double?,
                                   speed: Double, gust: Double?, sectorFrom: Double?,
                                   sectorTo: Double?) -> WeatherRunwayWindComponents {
        let peak = max(speed, gust ?? 0)
        guard let dir = direction else {
            return WeatherRunwayWindComponents(runwayIdent: runway, inputIndex: index, runwayHeadingTrue: headingTrue,
                                        headingFromDesignator: fromDesignator, headwindKt: 0, crosswindKt: speed,
                                        crosswindSide: .none, gustHeadwindKt: nil, gustCrosswindKt: gust,
                                        maximumCrosswindKt: peak, maximumTailwindKt: peak, isDirectionVariable: true)
        }
        let steady = Self.components(windDirectionTrue: dir, speedKt: speed, runwayHeadingTrue: headingTrue)
        var gustComponents: (headwind: Double, crosswind: Double)?
        if let g = gust { gustComponents = Self.components(windDirectionTrue: dir, speedKt: g, runwayHeadingTrue: headingTrue) }

        // Worst case over the variable sector (sampled every degree, both extremes included).
        var maxCross = abs(gustComponents?.crosswind ?? steady.crosswind)
        var maxTail = max(0, -(gustComponents?.headwind ?? steady.headwind))
        maxCross = max(maxCross, abs(steady.crosswind))
        maxTail = max(maxTail, -steady.headwind)
        if let f = sectorFrom, let t = sectorTo {
            let sweep = Geodesy.normalize(t - f)
            let steps = max(1, Int(sweep.rounded(.up)))
            for k in 0...steps {
                let d = f + sweep * Double(k) / Double(steps)
                let c = Self.components(windDirectionTrue: d, speedKt: peak, runwayHeadingTrue: headingTrue)
                maxCross = max(maxCross, abs(c.crosswind))
                maxTail = max(maxTail, -c.headwind)
            }
        }
        let side: WeatherRunwayWindComponents.CrosswindSide =
            abs(steady.crosswind) < 0.05 ? .none : (steady.crosswind > 0 ? .right : .left)
        return WeatherRunwayWindComponents(runwayIdent: runway, inputIndex: index, runwayHeadingTrue: headingTrue,
                                    headingFromDesignator: fromDesignator, headwindKt: steady.headwind,
                                    crosswindKt: abs(steady.crosswind), crosswindSide: side,
                                    gustHeadwindKt: gustComponents?.headwind,
                                    gustCrosswindKt: gustComponents.map { abs($0.crosswind) },
                                    maximumCrosswindKt: maxCross, maximumTailwindKt: max(0, maxTail),
                                    isDirectionVariable: false)
    }
}
