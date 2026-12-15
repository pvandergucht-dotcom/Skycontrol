import Foundation
import SkyCore

/// Runway suitability of a diversion aerodrome.
public struct DiversionRunwaySuitability: Codable, Hashable, Sendable {
    /// The longest runway with an acceptable surface (or the longest overall when none is acceptable).
    public var bestRunway: Runway?
    /// Landing length used for the assessment (LDA when published, else runway length), m.
    public var availableLengthM: Double?
    public var surface: RunwaySurface?
    public var meetsMinimumLength: Bool
    public var surfaceAcceptable: Bool
    /// Best runway end for the surface wind (when a surface wind was supplied).
    public var bestEndIdent: String?
    public var headwindKt: Double?
    /// Crosswind magnitude on the best end, kt.
    public var crosswindKt: Double?

    public init(bestRunway: Runway?, availableLengthM: Double?, surface: RunwaySurface?, meetsMinimumLength: Bool,
                surfaceAcceptable: Bool, bestEndIdent: String? = nil, headwindKt: Double? = nil, crosswindKt: Double? = nil) {
        self.bestRunway = bestRunway
        self.availableLengthM = availableLengthM
        self.surface = surface
        self.meetsMinimumLength = meetsMinimumLength
        self.surfaceAcceptable = surfaceAcceptable
        self.bestEndIdent = bestEndIdent
        self.headwindKt = headwindKt
        self.crosswindKt = crosswindKt
    }

    public var isSuitable: Bool { meetsMinimumLength && surfaceAcceptable }

    /// "07/25 650 m grass".
    public var summary: String {
        guard let r = bestRunway else { return "No runway data" }
        var s = r.designator
        if let l = availableLengthM { s += " \(PlanningFormat.int(l)) m" }
        s += " \(r.surface.rawValue)"
        if let e = bestEndIdent, let h = headwindKt, let x = crosswindKt {
            s += " · RWY \(e) HW \(PlanningFormat.int(h)) XW \(PlanningFormat.int(x)) kt"
        }
        return s
    }
}

/// One candidate aerodrome for a diversion.
public struct DiversionCandidate: Codable, Hashable, Sendable, Identifiable {
    public var id: String { airport.id }
    public var airport: Airport
    public var distanceNM: Double
    public var trueCourse: Double
    public var magneticCourse: Double
    public var magneticHeading: Double
    public var groundSpeedKt: Double
    public var wind: Wind
    /// Estimated time en route.
    public var timeSeconds: Double
    public var eta: Date
    public var fuelRequiredL: Double
    /// Fuel on arrival when the fuel on board was given.
    public var fuelRemainingL: Double?
    /// Arrival fuel covers the final reserve (nil when fuel on board unknown).
    public var reserveCovered: Bool?
    public var isFlyable: Bool
    public var runway: DiversionRunwaySuitability
    public var arrivalIsNight: Bool
    /// Minutes between the ETA and the end of civil twilight (negative = night).
    public var minutesBeforeCivilDusk: Double?
    /// Short remarks: PPR, military, customs, fuel types.
    public var remarks: [String]

    public init(airport: Airport, distanceNM: Double, trueCourse: Double, magneticCourse: Double, magneticHeading: Double,
                groundSpeedKt: Double, wind: Wind, timeSeconds: Double, eta: Date, fuelRequiredL: Double,
                fuelRemainingL: Double?, reserveCovered: Bool?, isFlyable: Bool, runway: DiversionRunwaySuitability,
                arrivalIsNight: Bool, minutesBeforeCivilDusk: Double?, remarks: [String]) {
        self.airport = airport
        self.distanceNM = distanceNM
        self.trueCourse = trueCourse
        self.magneticCourse = magneticCourse
        self.magneticHeading = magneticHeading
        self.groundSpeedKt = groundSpeedKt
        self.wind = wind
        self.timeSeconds = timeSeconds
        self.eta = eta
        self.fuelRequiredL = fuelRequiredL
        self.fuelRemainingL = fuelRemainingL
        self.reserveCovered = reserveCovered
        self.isFlyable = isFlyable
        self.runway = runway
        self.arrivalIsNight = arrivalIsNight
        self.minutesBeforeCivilDusk = minutesBeforeCivilDusk
        self.remarks = remarks
    }

    /// Flyable, suitable runway, reserve covered (when known) and arriving by day.
    public var isRecommended: Bool {
        isFlyable && runway.isSuitable && (reserveCovered ?? true) && !arrivalIsNight && airport.type != .closed
    }

    /// "EBGB 6.2 NM MH 312° 0:04".
    public var summary: String {
        "\(airport.displayIdent) \(PlanningFormat.fixed(distanceNM, distanceNM < 10 ? 1 : 0)) NM MH \(PlanningFormat.direction(magneticHeading)) \(PlanningFormat.hmm(timeSeconds))"
    }
}

/// Finds and ranks diversion aerodromes from a position.
public struct DiversionPlanner: Sendable {
    /// Options for the diversion search.
    public struct Options: Codable, Hashable, Sendable {
        /// Minimum landing length, m (0 = any).
        public var minimumRunwayLengthM: Double
        /// Accept grass/gravel/dirt runways.
        public var allowUnpavedRunways: Bool
        /// Ignore aerodromes farther than this, NM.
        public var maximumDistanceNM: Double
        /// Return at most this many candidates.
        public var maximumCandidates: Int
        /// Final reserve to keep on arrival, minutes at the given burn.
        public var finalReserveMinutes: Double
        public var includeMilitary: Bool
        public var includeClosed: Bool
        /// Also drop heliports, water aerodromes and other aerodromes without a usable runway type.
        public var excludeHeliportsAndWater: Bool

        public init(minimumRunwayLengthM: Double = 0, allowUnpavedRunways: Bool = true, maximumDistanceNM: Double = 50,
                    maximumCandidates: Int = 10, finalReserveMinutes: Double = 30, includeMilitary: Bool = true,
                    includeClosed: Bool = false, excludeHeliportsAndWater: Bool = true) {
            self.minimumRunwayLengthM = minimumRunwayLengthM
            self.allowUnpavedRunways = allowUnpavedRunways
            self.maximumDistanceNM = maximumDistanceNM
            self.maximumCandidates = maximumCandidates
            self.finalReserveMinutes = finalReserveMinutes
            self.includeMilitary = includeMilitary
            self.includeClosed = includeClosed
            self.excludeHeliportsAndWater = excludeHeliportsAndWater
        }
    }

    public var options: Options
    public var magneticModel: any MagneticModel

    public init(options: Options = Options(), magneticModel: any MagneticModel = MagneticVariation.defaultModel) {
        self.options = options
        self.magneticModel = magneticModel
    }

    /// Candidates sorted by time en route (unflyable ones last).
    /// - Parameters:
    ///   - position: current (or hypothetical) position.
    ///   - altitudeFt: altitude used for the wind lookup.
    ///   - trueAirspeedKt: TAS to fly the diversion at.
    ///   - fuelBurnLph: consumption during the diversion.
    ///   - fuelOnBoardL: usable fuel now (optional).
    ///   - surfaceWind: optional surface wind per aerodrome (e.g. from METAR) for the best runway end.
    public func candidates(from position: Coordinate, altitudeFt: Double, time: Date, trueAirspeedKt: Double,
                           fuelBurnLph: Double, fuelOnBoardL: Double? = nil, windProvider: (any WindProvider)? = nil,
                           airports: [Airport], surfaceWind: ((Airport) -> Wind?)? = nil) -> [DiversionCandidate] {
        guard position.isValid else { return [] }
        let tas = trueAirspeedKt.isFinite ? trueAirspeedKt : 0
        let burn = fuelBurnLph.isFinite ? max(0, fuelBurnLph) : 0
        let maxDistance = options.maximumDistanceNM.isFinite ? max(0, options.maximumDistanceNM) : 50
        let variation = { () -> Double in
            let v = magneticModel.variation(at: position, date: time)
            return v.isFinite ? v : 0
        }()
        var result: [DiversionCandidate] = []
        for airport in airports where airport.coordinate.isValid {
            if airport.type == .closed && !options.includeClosed { continue }
            if airport.type == .military && !options.includeMilitary { continue }
            if options.excludeHeliportsAndWater && (airport.type == .heliport || airport.type == .water) { continue }
            let d = Geodesy.distanceNM(position, airport.coordinate)
            guard d <= maxDistance else { continue }
            let tc = d > 1e-6 ? Geodesy.initialBearing(position, airport.coordinate) : 0
            let mid = Geodesy.interpolate(position, airport.coordinate, fraction: 0.5)
            let midTime = time.addingTimeInterval(tas > 0 ? d / 2 / tas * 3600 : 0)
            var wind = Wind.calm
            if let w = windProvider?.wind(at: mid, altitudeFt: altitudeFt, time: midTime), w.speedKt.isFinite, w.directionTrue.isFinite {
                wind = w
            }
            let sol = NavLogWindTriangle.solve(trueCourse: tc, trueAirspeedKt: tas, wind: wind)
            let ete = d > 1e-6 ? d / sol.effectiveGroundSpeedKt * 3600 : 0
            let fuel = burn * ete / 3600
            let remaining = fuelOnBoardL.map { $0 - fuel }
            let reserve = burn * max(0, options.finalReserveMinutes) / 60
            let eta = time.addingTimeInterval(ete)
            let night = SunCalculator.isNight(at: eta, coordinate: airport.coordinate)
            let dusk = SunCalculator.sunTimes(on: eta, at: airport.coordinate).civilDusk.map { $0.timeIntervalSince(eta) / 60 }
            var remarks: [String] = []
            if airport.type == .closed { remarks.append("CLOSED") }
            if airport.ppr { remarks.append("PPR") }
            if airport.type.isMilitary { remarks.append("Military") }
            if airport.customs { remarks.append("Customs") }
            if !airport.fuel.isEmpty { remarks.append("Fuel: " + airport.fuel.map(\.rawValue).joined(separator: ", ")) }
            if let f = airport.primaryFrequency { remarks.append("\(f.type.rawValue) \(f.formatted)") }
            result.append(DiversionCandidate(
                airport: airport, distanceNM: d, trueCourse: tc, magneticCourse: Geodesy.normalize(tc - variation),
                magneticHeading: sol.magneticHeading(variation: variation), groundSpeedKt: sol.groundSpeedKt, wind: wind,
                timeSeconds: ete, eta: eta, fuelRequiredL: fuel, fuelRemainingL: remaining,
                reserveCovered: remaining.map { $0 >= reserve - 1e-9 }, isFlyable: d <= 1e-6 || sol.isFlyable,
                runway: runwaySuitability(airport, surfaceWind: surfaceWind?(airport), variation: variation),
                arrivalIsNight: night, minutesBeforeCivilDusk: dusk, remarks: remarks))
        }
        result.sort { a, b in
            if a.isFlyable != b.isFlyable { return a.isFlyable }
            if a.timeSeconds != b.timeSeconds { return a.timeSeconds < b.timeSeconds }
            return a.airport.id < b.airport.id
        }
        return Array(result.prefix(max(0, options.maximumCandidates)))
    }

    /// Convenience using an aircraft's cruise TAS and consumption.
    public func candidates(from position: Coordinate, altitudeFt: Double, time: Date, aircraft: AircraftProfile,
                           fuelOnBoardL: Double? = nil, windProvider: (any WindProvider)? = nil,
                           airports: [Airport], surfaceWind: ((Airport) -> Wind?)? = nil) -> [DiversionCandidate] {
        candidates(from: position, altitudeFt: altitudeFt, time: time, trueAirspeedKt: aircraft.performance.cruiseTASKt,
                   fuelBurnLph: aircraft.performance.cruiseFuelLph, fuelOnBoardL: fuelOnBoardL,
                   windProvider: windProvider, airports: airports, surfaceWind: surfaceWind)
    }

    /// Assesses the runways of an aerodrome against the options.
    public func runwaySuitability(_ airport: Airport, surfaceWind: Wind? = nil, variation: Double = 0) -> DiversionRunwaySuitability {
        func landingLength(_ r: Runway) -> Double? {
            let ldas = r.ends.compactMap(\.ldaM).filter { $0.isFinite && $0 > 0 }
            if let m = ldas.max() { return m }
            if let l = r.lengthM, l.isFinite, l > 0 { return l }
            return nil
        }
        func surfaceOK(_ s: RunwaySurface) -> Bool {
            if s == .water { return false }
            return options.allowUnpavedRunways || s.isPaved
        }
        let runways = airport.runways
        guard !runways.isEmpty else {
            return DiversionRunwaySuitability(bestRunway: nil, availableLengthM: nil, surface: nil,
                                              meetsMinimumLength: options.minimumRunwayLengthM <= 0, surfaceAcceptable: false)
        }
        let acceptable = runways.filter { surfaceOK($0.surface) }
        let pool = acceptable.isEmpty ? runways : acceptable
        let best = pool.max { (landingLength($0) ?? 0) < (landingLength($1) ?? 0) }
        let length = best.flatMap(landingLength)
        let meets = options.minimumRunwayLengthM <= 0 || (length.map { $0 >= options.minimumRunwayLengthM } ?? false)
        var suitability = DiversionRunwaySuitability(bestRunway: best, availableLengthM: length, surface: best?.surface,
                                                     meetsMinimumLength: meets, surfaceAcceptable: !acceptable.isEmpty)
        if let w = surfaceWind, let r = best {
            var bestEnd: (String, Double, Double)?
            for end in r.ends {
                let heading = end.trueHeading ?? end.nominalMagneticHeading.map { $0 + variation }
                guard let h = heading, h.isFinite else { continue }
                let c = w.components(relativeTo: h)
                if bestEnd == nil || c.headwind > (bestEnd?.1 ?? -.infinity) { bestEnd = (end.ident, c.headwind, abs(c.crosswind)) }
            }
            if let e = bestEnd {
                suitability.bestEndIdent = e.0
                suitability.headwindKt = e.1
                suitability.crosswindKt = e.2
            }
        }
        return suitability
    }
}
