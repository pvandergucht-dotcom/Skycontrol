import Foundation
import SkyCore

/// An aerodrome in the "nearest" list with everything needed for a one-tap diversion.
public struct NearestAirportCandidate: Identifiable, Hashable, Sendable {
    public var airport: Airport
    public var distanceNM: Double
    public var bearingTrue: Double
    public var bearingMagnetic: Double
    /// Direct ETE at `speedUsedKt`.
    public var eteSeconds: TimeInterval?
    /// Ground speed used for the ETE (current GS, wind-corrected TAS or the default speed).
    public var speedUsedKt: Double
    /// True when the default speed was used because the aircraft was (nearly) stationary.
    public var usesDefaultSpeed: Bool
    /// The longest runway (by declared length).
    public var longestRunway: Runway?
    /// Glide reachability (when a glide calculator and an altitude were available).
    public var glideReach: GlideReach?
    /// Runway end with the most headwind (when a surface wind was given).
    public var suggestedRunwayEnd: RunwayEnd?
    public var headwindKt: Double?
    /// Crosswind on the suggested runway end, positive from the right.
    public var crosswindKt: Double?

    public var id: String { airport.id }

    public var longestRunwayLengthM: Double? { longestRunway?.lengthM }
    public var longestRunwaySurface: RunwaySurface? { longestRunway?.surface }
    public var primaryFrequency: Frequency? { airport.primaryFrequency }
    /// nil when glide reachability was not evaluated.
    public var isWithinGlide: Bool? { glideReach?.isReachable }

    /// "EBGB".
    public var ident: String { airport.displayIdent }
    /// "123°M".
    public var bearingText: String { NavText.heading(bearingMagnetic) + "M" }
    /// "4.2 NM".
    public var distanceText: String { NavText.nm(distanceNM) }
    /// "2:31" / "1h05".
    public var eteText: String { eteSeconds.map(NavText.ete) ?? "–" }
    /// "1510 m asphalt".
    public var runwayText: String {
        guard let r = longestRunway else { return "–" }
        let length = r.lengthM.map { "\(NavText.fixed($0, 0)) m" } ?? r.designator
        return r.surface == .unknown ? length : "\(length) \(r.surface.rawValue)"
    }
    /// "Antwerpen Tower 119.705".
    public var frequencyText: String {
        guard let f = primaryFrequency else { return "–" }
        return [f.name, f.formatted].compactMap { $0 }.joined(separator: " ")
    }
}

/// Finds the nearest aerodromes with bearing, distance, ETE, runway, frequency and glide reach.
public struct NearestAirportFinder: Sendable {
    /// Which aerodromes to list. Codable; decoding is lenient.
    public struct Filter: Codable, Hashable, Sendable {
        /// Require a runway at least this long (metres).
        public var minimumRunwayLengthM: Double?
        /// Require a paved (asphalt/concrete) runway — combined with the length if both are set.
        public var pavedOnly: Bool = false
        public var includeClosed: Bool = false
        public var includeHeliports: Bool = false
        public var includeMilitary: Bool = false
        /// Water aerodromes are excluded by default (landplanes).
        public var includeWaterAerodromes: Bool = false
        /// With a minimum length: keep aerodromes whose runway lengths are unknown.
        public var includeUnknownRunwayLength: Bool = false
        public var maximumDistanceNM: Double?
        public var maximumCount: Int = 25

        public init(minimumRunwayLengthM: Double? = nil, pavedOnly: Bool = false, includeClosed: Bool = false,
                    includeHeliports: Bool = false, includeMilitary: Bool = false, includeWaterAerodromes: Bool = false,
                    includeUnknownRunwayLength: Bool = false, maximumDistanceNM: Double? = nil, maximumCount: Int = 25) {
            self.minimumRunwayLengthM = minimumRunwayLengthM
            self.pavedOnly = pavedOnly
            self.includeClosed = includeClosed
            self.includeHeliports = includeHeliports
            self.includeMilitary = includeMilitary
            self.includeWaterAerodromes = includeWaterAerodromes
            self.includeUnknownRunwayLength = includeUnknownRunwayLength
            self.maximumDistanceNM = maximumDistanceNM
            self.maximumCount = maximumCount
        }

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Filter()
            minimumRunwayLengthM = c.navValue(.minimumRunwayLengthM, default: d.minimumRunwayLengthM)
            pavedOnly = c.navValue(.pavedOnly, default: d.pavedOnly)
            includeClosed = c.navValue(.includeClosed, default: d.includeClosed)
            includeHeliports = c.navValue(.includeHeliports, default: d.includeHeliports)
            includeMilitary = c.navValue(.includeMilitary, default: d.includeMilitary)
            includeWaterAerodromes = c.navValue(.includeWaterAerodromes, default: d.includeWaterAerodromes)
            includeUnknownRunwayLength = c.navValue(.includeUnknownRunwayLength, default: d.includeUnknownRunwayLength)
            maximumDistanceNM = c.navValue(.maximumDistanceNM, default: d.maximumDistanceNM)
            maximumCount = c.navValue(.maximumCount, default: d.maximumCount)
        }

        /// Type and runway criteria (distance is checked by the finder).
        public func accepts(_ airport: Airport) -> Bool {
            switch airport.type {
            case .closed: if !includeClosed { return false }
            case .heliport: if !includeHeliports { return false }
            case .military: if !includeMilitary { return false }
            case .water: if !includeWaterAerodromes { return false }
            default: break
            }
            let minimum = NavMath.finite(minimumRunwayLengthM).flatMap { $0 > 0 ? $0 : nil }
            guard minimum != nil || pavedOnly else { return true }
            let runways = airport.runways.filter { !pavedOnly || $0.surface.isPaved }
            guard let minimum else { return !runways.isEmpty }
            if runways.contains(where: { ($0.lengthM ?? -1) >= minimum }) { return true }
            return includeUnknownRunwayLength && !runways.isEmpty && runways.allSatisfy { $0.lengthM == nil }
        }
    }

    /// Glide evaluation input.
    public struct GlideInput: Sendable {
        public var calculator: GlideRangeCalculator
        /// Wind at the aircraft's altitude.
        public var wind: Wind
        /// Height above the aerodrome required on arrival (default: the calculator's safety height).
        public var requiredArrivalHeightFt: Double?
        public init(calculator: GlideRangeCalculator, wind: Wind = .calm, requiredArrivalHeightFt: Double? = nil) {
            self.calculator = calculator
            self.wind = wind
            self.requiredArrivalHeightFt = requiredArrivalHeightFt
        }
    }

    public var magneticModel: any MagneticModel
    /// Speed for the ETE when the aircraft is slower than `minimumGroundSpeedKt` (on the ground).
    public var defaultSpeedKt: Double
    public var minimumGroundSpeedKt: Double

    public init(magneticModel: any MagneticModel = MagneticVariation.defaultModel, defaultSpeedKt: Double = 90,
                minimumGroundSpeedKt: Double = 30) {
        self.magneticModel = magneticModel
        self.defaultSpeedKt = defaultSpeedKt
        self.minimumGroundSpeedKt = minimumGroundSpeedKt
    }

    /// Aerodromes sorted by distance from `state.position`.
    /// - Parameters:
    ///   - trueAirspeedKt: with `windAloft`, the ETE uses the wind-corrected ground speed
    ///     towards each aerodrome instead of the current ground speed.
    ///   - surfaceWind: picks the runway end with the most headwind.
    ///   - glide: evaluates glide reachability (needs `state.altitudeFt`).
    public func nearest(to state: NavAircraftState, airports: [Airport], filter: Filter = .init(),
                        trueAirspeedKt: Double? = nil, windAloft: Wind? = nil, surfaceWind: Wind? = nil,
                        glide: GlideInput? = nil) -> [NearestAirportCandidate] {
        let p = state.position
        guard p.isValid else { return [] }
        let variation = magneticModel.variation(at: p, date: state.timestamp)
        let currentGS = state.groundSpeedKt.flatMap { $0 >= minimumGroundSpeedKt ? $0 : nil }
        var list: [NearestAirportCandidate] = []
        for airport in airports where airport.coordinate.isValid && filter.accepts(airport) {
            let distance = Geodesy.distanceNM(p, airport.coordinate)
            if let maximum = filter.maximumDistanceNM, distance > maximum { continue }
            let bearing = distance > 1e-6 ? Geodesy.initialBearing(p, airport.coordinate) : 0
            var speed = currentGS ?? defaultSpeedKt
            var usesDefault = currentGS == nil
            if let tas = NavMath.finite(trueAirspeedKt), tas > 0, let wind = windAloft {
                let gs = NavMath.groundSpeed(trackTrue: bearing, trueAirspeedKt: tas, wind: wind)
                if gs > 0 { speed = gs; usesDefault = false }
            }
            let longest = airport.runways.filter { $0.lengthM != nil }.max { ($0.lengthM ?? 0) < ($1.lengthM ?? 0) }
                ?? airport.runways.first
            list.append(NearestAirportCandidate(
                airport: airport, distanceNM: distance, bearingTrue: bearing,
                bearingMagnetic: Geodesy.normalize(bearing - variation),
                eteSeconds: speed > 0 ? distance / speed * 3600 : nil, speedUsedKt: speed, usesDefaultSpeed: usesDefault,
                longestRunway: longest))
        }
        list.sort { $0.distanceNM != $1.distanceNM ? $0.distanceNM < $1.distanceNM : $0.airport.id < $1.airport.id }
        list = Array(list.prefix(max(0, filter.maximumCount)))
        // The (possibly terrain-sampling) glide and runway evaluation only for the listed aerodromes.
        for i in list.indices {
            let airport = list[i].airport
            if let glide, let altitude = state.altitudeFt {
                list[i].glideReach = glide.calculator.reach(airport: airport, from: p, altitudeFt: altitude, wind: glide.wind,
                                                            requiredArrivalHeightFt: glide.requiredArrivalHeightFt)
            }
            if let wind = surfaceWind {
                let best = Self.bestRunwayEnd(airport, wind: wind, model: magneticModel, date: state.timestamp)
                list[i].suggestedRunwayEnd = best?.end
                list[i].headwindKt = best?.headwind
                list[i].crosswindKt = best?.crosswind
            }
        }
        return list
    }

    /// The runway end with the largest headwind component (true heading from the data, or
    /// derived from the designator — approximate, ±5°).
    static func bestRunwayEnd(_ airport: Airport, wind: Wind, model: any MagneticModel,
                              date: Date) -> (end: RunwayEnd, headwind: Double, crosswind: Double)? {
        var best: (end: RunwayEnd, headwind: Double, crosswind: Double)?
        for end in airport.runwayEnds {
            let heading: Double
            if let h = NavMath.finite(end.trueHeading) { heading = h }
            else if let m = end.nominalMagneticHeading {
                heading = MagneticVariation.trueDirection(fromMagnetic: m, at: airport.coordinate, date: date, model: model)
            } else { continue }
            let c = wind.components(relativeTo: heading)
            if best.map({ c.headwind > $0.headwind + 1e-9 }) ?? true { best = (end, c.headwind, c.crosswind) }
        }
        return best
    }
}
