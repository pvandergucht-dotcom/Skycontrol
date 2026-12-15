import Foundation
import SkyCore

/// The E6B flight computer: pure, documented functions for the classic whiz-wheel
/// problems. Canonical SkyCore units throughout (NM, kt, ft, ft/min, hPa, °C, litres,
/// degrees TRUE unless a parameter is named magnetic). Time is `TimeInterval` seconds.
///
/// Functions that cannot produce a meaningful answer (zero speed, wind stronger than
/// the aircraft, …) return nil instead of a misleading number.
public enum E6B {
    /// Standard gravity, m/s².
    public static let standardGravity = 9.80665
    /// Feet per nautical mile (1852 m / 0.3048 m).
    public static let feetPerNauticalMile = UnitConversion.metersPerNM / UnitConversion.metersPerFoot

    // MARK: - Wind triangle

    /// Solution of the wind triangle for a desired true course.
    public struct WindTriangle: Hashable, Sendable {
        public var trueCourse: Double
        public var trueAirspeedKt: Double
        public var wind: Wind
        /// Wind correction angle, degrees: positive = heading to the RIGHT of the course.
        public var windCorrectionAngle: Double
        /// True heading to fly, [0, 360).
        public var trueHeading: Double
        public var groundSpeedKt: Double
        /// Wind component along the course: positive = headwind.
        public var headwindKt: Double
        /// Wind component across the course: positive = from the right.
        public var crosswindKt: Double

        /// Heading to steer with a given variation (east positive): magnetic = true − variation.
        public func magneticHeading(variation: Double) -> Double { Geodesy.normalize(trueHeading - variation) }

        /// Time to fly `distanceNM` at this ground speed, seconds.
        public func time(forDistanceNM distanceNM: Double) -> TimeInterval? {
            E6B.time(distanceNM: distanceNM, speedKt: groundSpeedKt)
        }
    }

    /// Forward wind triangle: from true course, TAS and wind → WCA, true heading, ground speed.
    ///
    /// sin(WCA) = W·sin(wind − TC) / TAS; GS = TAS·cos(WCA) − W·cos(wind − TC).
    /// Returns nil when TAS ≤ 0, the crosswind component exceeds the TAS, or the ground
    /// speed would be zero or negative.
    public static func windTriangle(trueCourse: Double, trueAirspeedKt: Double, wind: Wind) -> WindTriangle? {
        guard trueCourse.isFinite, trueAirspeedKt.isFinite, trueAirspeedKt > 0,
              wind.speedKt.isFinite, wind.directionTrue.isFinite else { return nil }
        let delta = Geodesy.rad(wind.directionTrue - trueCourse)
        let cross = wind.speedKt * sin(delta)
        let head = wind.speedKt * cos(delta)
        let ratio = cross / trueAirspeedKt
        guard abs(ratio) <= 1 else { return nil }
        let wca = asin(ratio)
        let gs = trueAirspeedKt * cos(wca) - head
        guard gs > 1e-9 else { return nil }
        return WindTriangle(trueCourse: Geodesy.normalize(trueCourse), trueAirspeedKt: trueAirspeedKt, wind: wind,
                            windCorrectionAngle: Geodesy.deg(wca),
                            trueHeading: Geodesy.normalize(trueCourse + Geodesy.deg(wca)),
                            groundSpeedKt: gs, headwindKt: head, crosswindKt: cross)
    }

    /// Track and ground speed actually achieved when flying a heading.
    public struct GroundVector: Hashable, Sendable {
        /// Track over the ground, degrees true.
        public var trackTrue: Double
        public var groundSpeedKt: Double
        /// Drift angle: track − heading, positive = drifting RIGHT.
        public var driftAngle: Double
    }

    /// Dead reckoning: heading + TAS + wind → track and ground speed (vector sum).
    public static func groundVector(trueHeading: Double, trueAirspeedKt: Double, wind: Wind) -> GroundVector? {
        guard trueHeading.isFinite, trueAirspeedKt.isFinite, trueAirspeedKt >= 0 else { return nil }
        let h = Geodesy.rad(trueHeading)
        let w = wind.vector
        let east = trueAirspeedKt * sin(h) + w.east
        let north = trueAirspeedKt * cos(h) + w.north
        let gs = (east * east + north * north).squareRoot()
        let track = gs > 1e-9 ? Geodesy.normalize(Geodesy.deg(atan2(east, north))) : Geodesy.normalize(trueHeading)
        return GroundVector(trackTrue: track, groundSpeedKt: gs, driftAngle: Geodesy.angleDifference(trueHeading, track))
    }

    /// Inverse wind triangle ("find the wind"): from the heading flown, TAS, and the
    /// track and ground speed observed (e.g. GPS) → the wind. Wind = ground vector − air vector.
    public static func wind(trueHeading: Double, trueAirspeedKt: Double, trackTrue: Double,
                            groundSpeedKt: Double) -> Wind? {
        guard trueHeading.isFinite, trueAirspeedKt.isFinite, trackTrue.isFinite, groundSpeedKt.isFinite,
              trueAirspeedKt >= 0, groundSpeedKt >= 0 else { return nil }
        let h = Geodesy.rad(trueHeading), t = Geodesy.rad(trackTrue)
        let east = groundSpeedKt * sin(t) - trueAirspeedKt * sin(h)
        let north = groundSpeedKt * cos(t) - trueAirspeedKt * cos(h)
        if (east * east + north * north).squareRoot() < 1e-9 { return .calm }
        return Wind(east: east, north: north)
    }

    // MARK: - Wind components

    /// Head/tail and cross components of a wind relative to a runway or course.
    public struct WindComponents: Hashable, Sendable {
        public enum Side: String, Codable, Sendable { case left, right, noCrosswind }

        /// Runway or course direction the components refer to (same reference as the wind).
        public var referenceDirection: Double
        public var wind: Wind
        /// Steady component along the reference: positive = headwind, negative = tailwind.
        public var headwindKt: Double
        /// Steady component across: positive = from the RIGHT.
        public var crosswindKt: Double
        /// Gust components (nil when no gust is reported).
        public var gustHeadwindKt: Double?
        public var gustCrosswindKt: Double?

        /// Steady tailwind (≥ 0).
        public var tailwindKt: Double { max(0, -headwindKt) }
        /// Worst tailwind including the gust (≥ 0).
        public var maxTailwindKt: Double { max(tailwindKt, max(0, -(gustHeadwindKt ?? 0))) }
        /// Worst crosswind magnitude including the gust.
        public var maxCrosswindKt: Double { max(abs(crosswindKt), abs(gustCrosswindKt ?? 0)) }
        /// Side the crosswind comes from.
        public var crosswindSide: Side {
            abs(crosswindKt) < 0.5 ? .noCrosswind : (crosswindKt > 0 ? .right : .left)
        }

        /// "H 12 · X 7R" / "T 3 · X 10L (G 15L)" — head (H) or tail (T) component, then the
        /// crosswind (X) and its side; the gust crosswind in brackets when it matters.
        public var summary: String {
            let along = headwindKt >= 0 ? "H \(Int(headwindKt.rounded()))" : "T \(Int((-headwindKt).rounded()))"
            let side = crosswindSide == .left ? "L" : crosswindSide == .right ? "R" : ""
            var s = "\(along) · X \(Int(abs(crosswindKt).rounded()))\(side)"
            if let g = gustCrosswindKt, abs(g) >= 0.5 { s += " (G \(Int(abs(g).rounded()))\(side))" }
            return s
        }
    }

    /// Wind components relative to `referenceDirection` (use TRUE wind with a true runway
    /// heading — e.g. METAR — or magnetic wind with a magnetic heading — e.g. ATIS/tower).
    public static func windComponents(wind: Wind, referenceDirection: Double) -> WindComponents {
        let c = wind.components(relativeTo: referenceDirection)
        var gh: Double?, gc: Double?
        if let g = wind.gustKt, g.isFinite, g > 0, wind.speedKt > 0 {
            gh = c.headwind * g / wind.speedKt
            gc = c.crosswind * g / wind.speedKt
        } else if let g = wind.gustKt, g.isFinite, g > 0 {
            // Calm steady wind with a gust value: direction still applies.
            let angle = Geodesy.rad(Geodesy.angleDifference(referenceDirection, wind.directionTrue))
            gh = g * cos(angle)
            gc = g * sin(angle)
        }
        return WindComponents(referenceDirection: referenceDirection, wind: wind, headwindKt: c.headwind,
                              crosswindKt: c.crosswind, gustHeadwindKt: gh, gustCrosswindKt: gc)
    }

    // MARK: - Airspeeds and altitudes

    /// TAS from calibrated airspeed (SkyCore `Atmosphere`, incompressible approximation —
    /// within a fraction of a knot below ~200 kt).
    public static func trueAirspeed(calibratedKt: Double, pressureAltitudeFt: Double, oatC: Double) -> Double {
        Atmosphere.trueAirspeedKt(calibratedKt: calibratedKt, pressureAltitudeFt: pressureAltitudeFt, oatC: oatC)
    }

    /// TAS from indicated airspeed. `instrumentCorrectionKt` is the POH airspeed-calibration
    /// correction (CAS = IAS + correction); 0 assumes IAS ≈ CAS, adequate at cruise.
    public static func trueAirspeed(indicatedKt: Double, instrumentCorrectionKt: Double = 0,
                                    pressureAltitudeFt: Double, oatC: Double) -> Double {
        trueAirspeed(calibratedKt: indicatedKt + instrumentCorrectionKt, pressureAltitudeFt: pressureAltitudeFt, oatC: oatC)
    }

    /// CAS from TAS (reverse of `trueAirspeed`).
    public static func calibratedAirspeed(trueKt: Double, pressureAltitudeFt: Double, oatC: Double) -> Double {
        Atmosphere.calibratedAirspeedKt(trueKt: trueKt, pressureAltitudeFt: pressureAltitudeFt, oatC: oatC)
    }

    /// Exact (ISA) pressure altitude of a point at `elevationFt` with `qnhHPa`.
    public static func pressureAltitude(elevationFt: Double, qnhHPa: Double) -> Double {
        Atmosphere.pressureAltitudeFt(elevationFt: elevationFt, qnhHPa: qnhHPa)
    }

    /// Rule-of-thumb pressure altitude: elevation + (1013.25 − QNH) × `feetPerHPa`
    /// (the classic "30 ft per hPa"; the exact value near sea level is ≈ 27 ft/hPa, see
    /// `feetPerHectopascal(atPressureAltitudeFt:)`).
    public static func pressureAltitudeRuleOfThumb(elevationFt: Double, qnhHPa: Double, feetPerHPa: Double = 30) -> Double {
        elevationFt + (Atmosphere.seaLevelPressureHPa - qnhHPa) * feetPerHPa
    }

    /// Exact ISA pressure lapse at a pressure altitude, ft per hPa (≈ 27.3 at sea level,
    /// ≈ 31.7 at 5000 ft, ≈ 37.0 at 10 000 ft). The "30 ft per hPa" rule is a mid-range
    /// approximation.
    public static func feetPerHectopascal(atPressureAltitudeFt pa: Double) -> Double {
        let p = Atmosphere.isaPressureHPa(pressureAltitudeFt: pa)
        guard p > 0 else { return .nan }
        let p0 = Atmosphere.seaLevelPressureHPa
        return 145_366.45 * 0.190284 * pow(p / p0, 0.190284 - 1) / p0
    }

    /// Density altitude, rule of thumb (SkyCore: PA + 118.8 ft per °C above ISA).
    public static func densityAltitude(pressureAltitudeFt: Double, oatC: Double) -> Double {
        Atmosphere.densityAltitudeFt(pressureAltitudeFt: pressureAltitudeFt, oatC: oatC)
    }

    /// Density altitude from the actual density ratio σ (ISA troposphere:
    /// DA = 145 442.16 × (1 − σ^0.234969) ft). Agrees with the rule of thumb at ISA; on warm
    /// days the rule reads slightly high (conservative): about 100 ft (≈ 2–3 %) at ISA + 20 °C
    /// and 2 000 ft pressure altitude.
    public static func densityAltitudeExact(pressureAltitudeFt: Double, oatC: Double) -> Double {
        let sigma = Atmosphere.densityRatio(pressureAltitudeFt: pressureAltitudeFt, oatC: oatC)
        guard sigma > 0, sigma.isFinite else { return .nan }
        return 145_442.16 * (1 - pow(sigma, 0.234969))
    }

    // MARK: - Time, speed, distance

    /// The three quantities of a time/speed/distance problem.
    public struct TimeSpeedDistance: Hashable, Sendable {
        public var distanceNM: Double
        public var speedKt: Double
        public var timeSeconds: TimeInterval
        /// "1:05" style hours:minutes.
        public var timeText: String { UnitFormatter().duration(seconds: timeSeconds) }
    }

    /// Give any two of distance, speed and time; the third is computed. When all three
    /// are given, distance & speed win (time is recomputed). nil when fewer than two are
    /// given, or the answer would divide by zero / be negative.
    public static func solveTimeSpeedDistance(distanceNM: Double? = nil, speedKt: Double? = nil,
                                              timeSeconds: TimeInterval? = nil) -> TimeSpeedDistance? {
        let d = SkyAircraftSupport.finite(distanceNM), s = SkyAircraftSupport.finite(speedKt)
        let t = SkyAircraftSupport.finite(timeSeconds)
        if let d, let s {
            guard let time = time(distanceNM: d, speedKt: s) else { return nil }
            return TimeSpeedDistance(distanceNM: d, speedKt: s, timeSeconds: time)
        }
        if let d, let t {
            guard t > 0, d >= 0 else { return nil }
            return TimeSpeedDistance(distanceNM: d, speedKt: d / (t / 3600), timeSeconds: t)
        }
        if let s, let t {
            guard s >= 0, t >= 0 else { return nil }
            return TimeSpeedDistance(distanceNM: s * t / 3600, speedKt: s, timeSeconds: t)
        }
        return nil
    }

    /// Time to cover a distance, seconds. nil when the speed is not positive.
    public static func time(distanceNM: Double, speedKt: Double) -> TimeInterval? {
        guard distanceNM.isFinite, speedKt.isFinite, speedKt > 0, distanceNM >= 0 else { return nil }
        return distanceNM / speedKt * 3600
    }

    // MARK: - Fuel

    /// Fuel burnt in `timeSeconds` at `flowLph`, litres.
    public static func fuelBurn(flowLph: Double, timeSeconds: TimeInterval) -> Double {
        SkyAircraftSupport.nonNegative(flowLph) * SkyAircraftSupport.nonNegative(timeSeconds) / 3600
    }

    /// Endurance on `fuelL` at `flowLph` (after keeping `reserveL` aside), seconds.
    public static func endurance(fuelL: Double, flowLph: Double, reserveL: Double = 0) -> TimeInterval? {
        guard flowLph.isFinite, flowLph > 0, fuelL.isFinite else { return nil }
        return max(0, fuelL - SkyAircraftSupport.nonNegative(reserveL)) / flowLph * 3600
    }

    /// Still-air or wind-corrected range: endurance × ground speed, NM.
    public static func range(fuelL: Double, flowLph: Double, groundSpeedKt: Double, reserveL: Double = 0) -> Double? {
        guard let e = endurance(fuelL: fuelL, flowLph: flowLph, reserveL: reserveL),
              groundSpeedKt.isFinite, groundSpeedKt >= 0 else { return nil }
        return e / 3600 * groundSpeedKt
    }

    /// Fuel needed to fly `distanceNM` at `groundSpeedKt` and `flowLph`, litres.
    public static func fuelRequired(distanceNM: Double, groundSpeedKt: Double, flowLph: Double) -> Double? {
        guard let t = time(distanceNM: distanceNM, speedKt: groundSpeedKt) else { return nil }
        return fuelBurn(flowLph: flowLph, timeSeconds: t)
    }

    /// The three quantities of a fuel problem.
    public struct FuelFlowSolution: Hashable, Sendable {
        public var fuelL: Double
        public var flowLph: Double
        public var timeSeconds: TimeInterval
    }

    /// Give any two of fuel, flow and time; the third is computed (fuel & flow win when
    /// all three are given).
    public static func solveFuel(fuelL: Double? = nil, flowLph: Double? = nil,
                                 timeSeconds: TimeInterval? = nil) -> FuelFlowSolution? {
        let f = SkyAircraftSupport.finite(fuelL), r = SkyAircraftSupport.finite(flowLph)
        let t = SkyAircraftSupport.finite(timeSeconds)
        if let f, let r {
            guard r > 0, f >= 0 else { return nil }
            return FuelFlowSolution(fuelL: f, flowLph: r, timeSeconds: f / r * 3600)
        }
        if let f, let t {
            guard t > 0, f >= 0 else { return nil }
            return FuelFlowSolution(fuelL: f, flowLph: f / (t / 3600), timeSeconds: t)
        }
        if let r, let t {
            guard r >= 0, t >= 0 else { return nil }
            return FuelFlowSolution(fuelL: r * t / 3600, flowLph: r, timeSeconds: t)
        }
        return nil
    }

    /// Fuel mass (kg) of `liters` at a density (default: the fuel type's typical density).
    public static func fuelMassKg(liters: Double, fuelType: FuelType = .avgas100LL, densityKgPerL: Double? = nil) -> Double {
        liters * (densityKgPerL ?? fuelType.defaultDensityKgPerL)
    }

    /// Fuel volume (litres) of `massKg` at a density (default: the fuel type's typical density).
    public static func fuelLiters(massKg: Double, fuelType: FuelType = .avgas100LL, densityKgPerL: Double? = nil) -> Double? {
        let d = densityKgPerL ?? fuelType.defaultDensityKgPerL
        guard d > 0 else { return nil }
        return massKg / d
    }

    // MARK: - Cloud base

    /// Estimated cumulus cloud base.
    public struct CloudBaseEstimate: Hashable, Sendable {
        /// Height above the station, ft.
        public var heightAGLFt: Double
        /// Altitude AMSL (station elevation + height), ft.
        public var altitudeAMSLFt: Double
    }

    /// Convective cloud base from the temperature/dew-point spread: ≈ 400 ft per °C
    /// (SkyCore `Atmosphere`). Only meaningful for convective (cumulus) cloud in a well
    /// mixed layer; it says nothing about stratus, fog or frontal cloud.
    public static func cloudBase(temperatureC: Double, dewPointC: Double, stationElevationFt: Double = 0) -> CloudBaseEstimate {
        let agl = Atmosphere.estimatedCloudBaseFtAGL(temperatureC: temperatureC, dewPointC: dewPointC)
        return CloudBaseEstimate(heightAGLFt: agl, altitudeAMSLFt: agl + stationElevationFt)
    }

    // MARK: - 1-in-60 rule

    /// Result of the 1-in-60 rule.
    public struct OneInSixtyCorrection: Hashable, Sendable {
        public enum TurnDirection: String, Codable, Sendable { case left, right, onTrack }
        /// Track error, degrees (1-in-60 approximation: off-track × 60 / distance flown).
        public var trackErrorDeg: Double
        /// Exact track error: atan(off-track / distance flown).
        public var exactTrackErrorDeg: Double
        /// Closing angle to reach the destination (nil when the remaining distance is unknown).
        public var closingAngleDeg: Double?
        /// Heading change to fly directly to the destination = track error + closing angle.
        public var headingChangeToDestinationDeg: Double?
        /// Heading change to regain the planned track in the same distance again = 2 × track error
        /// (then turn back by the track error once on track).
        public var headingChangeToRegainTrackDeg: Double
        /// Which way to turn (off to the right → turn left).
        public var turnDirection: TurnDirection
    }

    /// 1-in-60 rule. `offTrackNM` positive when RIGHT of the planned track.
    /// Valid for small angles (it overestimates by ≈ 1 % at 10°, ≈ 5 % at 20°).
    public static func oneInSixty(offTrackNM: Double, distanceFlownNM: Double,
                                  distanceRemainingNM: Double? = nil) -> OneInSixtyCorrection? {
        guard offTrackNM.isFinite, distanceFlownNM.isFinite, distanceFlownNM > 0 else { return nil }
        let off = abs(offTrackNM)
        let te = off * 60 / distanceFlownNM
        let exact = Geodesy.deg(atan(off / distanceFlownNM))
        var ca: Double?
        if let r = SkyAircraftSupport.finite(distanceRemainingNM), r > 0 { ca = off * 60 / r }
        let dir: OneInSixtyCorrection.TurnDirection = off < 1e-9 ? .onTrack : (offTrackNM > 0 ? .left : .right)
        return OneInSixtyCorrection(trackErrorDeg: te, exactTrackErrorDeg: exact, closingAngleDeg: ca,
                                    headingChangeToDestinationDeg: ca.map { te + $0 },
                                    headingChangeToRegainTrackDeg: 2 * te, turnDirection: dir)
    }

    // MARK: - Turns

    /// Geometry of a level, coordinated turn.
    public struct TurnPerformance: Hashable, Sendable {
        public var bankAngleDeg: Double
        public var trueAirspeedKt: Double
        /// Turn radius in metres and nautical miles.
        public var radiusM: Double
        public var radiusNM: Double
        /// Rate of turn, degrees per second.
        public var rateDegPerSecond: Double
        /// Time for a full 360° turn, seconds.
        public var timeFor360Seconds: TimeInterval
        /// Load factor n = 1 / cos(bank).
        public var loadFactor: Double
        /// Stall-speed increase factor √n.
        public var stallSpeedFactor: Double { loadFactor.squareRoot() }
    }

    /// Radius r = V² / (g·tan φ); rate ω = g·tan φ / V. Bank must be in (0°, 90°).
    public static func turn(trueAirspeedKt: Double, bankAngleDeg: Double) -> TurnPerformance? {
        guard trueAirspeedKt.isFinite, trueAirspeedKt > 0, bankAngleDeg.isFinite, bankAngleDeg > 0,
              bankAngleDeg < 90 else { return nil }
        let v = UnitConversion.ktToMps(trueAirspeedKt)
        let tanPhi = tan(Geodesy.rad(bankAngleDeg))
        let r = v * v / (standardGravity * tanPhi)
        let omega = standardGravity * tanPhi / v
        let rate = Geodesy.deg(omega)
        return TurnPerformance(bankAngleDeg: bankAngleDeg, trueAirspeedKt: trueAirspeedKt, radiusM: r,
                               radiusNM: r / UnitConversion.metersPerNM, rateDegPerSecond: rate,
                               timeFor360Seconds: 360 / rate, loadFactor: 1 / cos(Geodesy.rad(bankAngleDeg)))
    }

    /// Bank angle for a given rate of turn: φ = atan(V·ω / g), degrees.
    public static func bankAngle(forTurnRateDegPerSecond rate: Double, trueAirspeedKt: Double) -> Double? {
        guard rate.isFinite, rate > 0, trueAirspeedKt.isFinite, trueAirspeedKt > 0 else { return nil }
        let v = UnitConversion.ktToMps(trueAirspeedKt)
        return Geodesy.deg(atan(v * Geodesy.rad(rate) / standardGravity))
    }

    /// Bank angle for a rate-one turn (3°/s, 2 minutes for 360°), degrees — exact.
    public static func bankAngleForRateOneTurn(trueAirspeedKt: Double) -> Double? {
        bankAngle(forTurnRateDegPerSecond: 3, trueAirspeedKt: trueAirspeedKt)
    }

    /// Rule of thumb for a rate-one turn: TAS / 10 + 7 degrees (good to ~2° from 80 to 150 kt).
    public static func bankAngleForRateOneTurnRuleOfThumb(trueAirspeedKt: Double) -> Double {
        trueAirspeedKt / 10 + 7
    }

    // MARK: - Descent and climb

    /// A descent plan.
    public struct DescentPlan: Hashable, Sendable {
        public var altitudeToLoseFt: Double
        public var groundSpeedKt: Double
        /// Rate of descent, ft/min.
        public var descentRateFpm: Double
        /// Flight-path angle, degrees below the horizon.
        public var pathAngleDeg: Double
        /// Distance before the target at which to start the descent (top of descent), NM.
        public var distanceNM: Double
        public var timeSeconds: TimeInterval
        /// Descent gradient in ft per NM.
        public var feetPerNM: Double { distanceNM > 0 ? altitudeToLoseFt / distanceNM : 0 }
    }

    /// Top of descent for a chosen rate of descent: time = Δh / ROD, distance = GS × time.
    public static func descent(altitudeToLoseFt: Double, groundSpeedKt: Double, descentRateFpm: Double) -> DescentPlan? {
        guard altitudeToLoseFt.isFinite, altitudeToLoseFt >= 0, groundSpeedKt.isFinite, groundSpeedKt > 0,
              descentRateFpm.isFinite, descentRateFpm > 0 else { return nil }
        let minutes = altitudeToLoseFt / descentRateFpm
        let distance = groundSpeedKt * minutes / 60
        let horizontalFtPerMin = groundSpeedKt * feetPerNauticalMile / 60
        return DescentPlan(altitudeToLoseFt: altitudeToLoseFt, groundSpeedKt: groundSpeedKt, descentRateFpm: descentRateFpm,
                           pathAngleDeg: Geodesy.deg(atan(descentRateFpm / horizontalFtPerMin)), distanceNM: distance,
                           timeSeconds: minutes * 60)
    }

    /// Top of descent for a fixed path angle (default 3°: ≈ 318 ft/NM, ROD ≈ 5.3 × GS).
    /// The rules of thumb "300 ft per NM" and "ROD = 5 × GS" are slightly shallower.
    public static func descentOnPath(altitudeToLoseFt: Double, groundSpeedKt: Double,
                                     pathAngleDeg: Double = 3) -> DescentPlan? {
        guard pathAngleDeg.isFinite, pathAngleDeg > 0, pathAngleDeg < 90, groundSpeedKt.isFinite,
              groundSpeedKt > 0 else { return nil }
        let rod = groundSpeedKt * feetPerNauticalMile / 60 * tan(Geodesy.rad(pathAngleDeg))
        return descent(altitudeToLoseFt: altitudeToLoseFt, groundSpeedKt: groundSpeedKt, descentRateFpm: rod)
    }

    /// Rate of climb (ft/min) needed to achieve a climb gradient (ft per NM) at a ground speed.
    public static func climbRateRequired(gradientFtPerNM: Double, groundSpeedKt: Double) -> Double {
        gradientFtPerNM * groundSpeedKt / 60
    }

    /// Climb gradient (ft per NM) achieved with a rate of climb at a ground speed.
    public static func climbGradient(rateFpm: Double, groundSpeedKt: Double) -> Double? {
        guard groundSpeedKt.isFinite, groundSpeedKt > 0 else { return nil }
        return rateFpm * 60 / groundSpeedKt
    }

    /// Converts a gradient in ft/NM to percent.
    public static func gradientPercent(feetPerNM: Double) -> Double { feetPerNM / feetPerNauticalMile * 100 }

    // MARK: - Glide

    /// Still-air glide distance, NM: height × glide ratio.
    public static func glideDistanceNM(heightFt: Double, glideRatio: Double) -> Double {
        SkyAircraftSupport.nonNegative(heightFt) * SkyAircraftSupport.nonNegative(glideRatio) / feetPerNauticalMile
    }

    /// Glide distance with a wind component: still-air distance × (TAS − headwind) / TAS
    /// (negative headwind = tailwind extends the glide). Never negative.
    public static func glideDistanceNM(heightFt: Double, glideRatio: Double, glideTrueAirspeedKt: Double,
                                       headwindKt: Double) -> Double? {
        guard glideTrueAirspeedKt.isFinite, glideTrueAirspeedKt > 0, headwindKt.isFinite else { return nil }
        let still = glideDistanceNM(heightFt: heightFt, glideRatio: glideRatio)
        return max(0, still * (glideTrueAirspeedKt - headwindKt) / glideTrueAirspeedKt)
    }
}
