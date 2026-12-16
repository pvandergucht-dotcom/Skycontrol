import Foundation
import SkyCore

/// The area reachable in a glide: one range per bearing, joined into a closed ring.
public struct GlideRange: Hashable, Sendable {
    /// Range along one ground track.
    public struct Sample: Hashable, Sendable {
        /// Ground track, degrees true.
        public var bearingTrue: Double
        /// Ground speed along that track at best glide in the wind (0 when it cannot be made good).
        public var groundSpeedKt: Double
        public var distanceNM: Double
        public var endpoint: Coordinate
    }

    public var center: Coordinate
    public var altitudeFt: Double
    /// Ground elevation at the centre + safety height.
    public var floorFt: Double
    public var wind: Wind
    public var trueAirspeedKt: Double
    public var sinkRateFpm: Double
    /// Time aloft down to the floor at the centre.
    public var timeAloftSeconds: TimeInterval
    /// Still-air range down to the floor at the centre.
    public var stillAirRangeNM: Double
    public var samples: [Sample]
    /// Closed ring (first point repeated at the end) — draw as a polygon.
    public var ring: [Coordinate]

    /// No height to glide (below the floor).
    public var isEmpty: Bool { samples.allSatisfy { $0.distanceNM <= 0 } }
    public var maximumRangeNM: Double { samples.map(\.distanceNM).max() ?? 0 }
    public var minimumRangeNM: Double { samples.map(\.distanceNM).min() ?? 0 }

    /// Range towards `bearingTrue`, interpolated linearly between the sampled bearings.
    public func rangeNM(towardBearing bearingTrue: Double) -> Double {
        guard !samples.isEmpty else { return 0 }
        guard samples.count > 1 else { return samples[0].distanceNM }
        let b = Geodesy.normalize(bearingTrue)
        let step = 360 / Double(samples.count)
        let position = b / step
        let i = Int(position.rounded(.down)) % samples.count
        let j = (i + 1) % samples.count
        let f = position - position.rounded(.down)
        return samples[i].distanceNM * (1 - f) + samples[j].distanceNM * f
    }

    /// Whether `coordinate` lies inside the glide range.
    public func contains(_ coordinate: Coordinate) -> Bool {
        let d = Geodesy.distanceNM(center, coordinate)
        if d < 1e-9 { return !isEmpty }
        return d <= rangeNM(towardBearing: Geodesy.initialBearing(center, coordinate))
    }
}

/// Whether a point (usually an aerodrome) can be reached in a glide, and how high you arrive.
public struct GlideReach: Hashable, Sendable {
    public var target: Coordinate
    public var targetElevationFt: Double
    public var distanceNM: Double
    public var bearingTrue: Double
    /// Ground speed towards the target at best glide in the wind (0: cannot make progress).
    public var groundSpeedKt: Double
    public var timeSeconds: TimeInterval?
    /// Altitude AMSL on arrival over the target.
    public var arrivalAltitudeFt: Double?
    /// Height above the target's elevation on arrival.
    public var arrivalHeightFt: Double?
    public var requiredArrivalHeightFt: Double
    /// arrival height − required arrival height.
    public var marginFt: Double?
    /// False when the terrain sampled along the way rises above the glide path minus the
    /// terrain clearance (only evaluated with an elevation provider).
    public var isTerrainClear: Bool
    public var isReachable: Bool

    /// "Arrive 1240 ft AAL" / "Short by 300 ft".
    public var summary: String {
        guard let h = arrivalHeightFt, let m = marginFt else { return "Cannot reach (wind)" }
        if !isTerrainClear { return "Terrain on the glide path" }
        return m >= 0 ? "Arrive \(NavText.ft(h)) AAL" : "Short by \(NavText.ft(-m))"
    }
}

/// Glide range in wind (the "glide ring" on the map) and "can I reach that airport?".
///
/// Model: wings level at best-glide speed, constant still-air glide ratio, straight ground
/// tracks from the present position. For every bearing (every `bearingStepDegrees`):
///
///     time aloft = (altitude − ground elevation − safety height) / sink rate
///     sink rate  = best-glide TAS / glide ratio            (kt → ft/min: × 6076.12 / 60)
///     range      = time aloft × ground speed along the bearing
///
/// The ground speed solves the wind triangle for that ground track; when the crosswind
/// exceeds the TAS or the headwind exceeds the along-track speed the range is 0 there.
/// TAS is derived from the best-glide IAS at the mid-height of the glide in the ISA
/// (+ `isaDeviationC`) unless `bestGlideTASKt` is given.
///
/// With an `ElevationProvider` each bearing is marched outwards in `terrainStepNM` steps and
/// stops where the glide path meets terrain + safety height.
///
/// Not modelled: turns, propeller/configuration changes, wind change with altitude, sink
/// in downdraughts. Real glide performance can be markedly worse than book figures — treat
/// the ring as optimistic and keep the safety height.
public struct GlideRangeCalculator: Sendable {
    public struct Configuration: Codable, Hashable, Sendable {
        /// Best-glide indicated airspeed.
        public var bestGlideKIAS: Double = 65
        /// Overrides the TAS derived from `bestGlideKIAS`.
        public var bestGlideTASKt: Double?
        /// Still-air glide ratio (distance / height).
        public var glideRatio: Double = 9
        /// Height above the ground to keep at the end of the glide (circuit / manoeuvre height).
        public var safetyHeightFt: Double = 1000
        /// Angular resolution of the ring.
        public var bearingStepDegrees: Double = 10
        /// Temperature deviation from ISA for the IAS → TAS conversion.
        public var isaDeviationC: Double = 0
        /// Terrain sampling step with an elevation provider.
        public var terrainStepNM: Double = 0.25
        /// Minimum terrain clearance on the way to a reachable target (with an elevation provider).
        public var enrouteTerrainClearanceFt: Double = 200

        public init(bestGlideKIAS: Double = 65, bestGlideTASKt: Double? = nil, glideRatio: Double = 9,
                    safetyHeightFt: Double = 1000, bearingStepDegrees: Double = 10) {
            self.bestGlideKIAS = bestGlideKIAS
            self.bestGlideTASKt = bestGlideTASKt
            self.glideRatio = glideRatio
            self.safetyHeightFt = safetyHeightFt
            self.bearingStepDegrees = bearingStepDegrees
        }

        /// Best-glide speed and ratio from the aircraft profile.
        public init(performance: AircraftPerformance, safetyHeightFt: Double = 1000) {
            self.init(bestGlideKIAS: performance.bestGlideKIAS, glideRatio: performance.glideRatio,
                      safetyHeightFt: safetyHeightFt)
        }

        /// Lenient decoding: missing or malformed keys fall back to the defaults.
        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Configuration()
            bestGlideKIAS = c.navValue(.bestGlideKIAS, default: d.bestGlideKIAS)
            bestGlideTASKt = c.navValue(.bestGlideTASKt, default: d.bestGlideTASKt)
            glideRatio = c.navValue(.glideRatio, default: d.glideRatio)
            safetyHeightFt = c.navValue(.safetyHeightFt, default: d.safetyHeightFt)
            bearingStepDegrees = c.navValue(.bearingStepDegrees, default: d.bearingStepDegrees)
            isaDeviationC = c.navValue(.isaDeviationC, default: d.isaDeviationC)
            terrainStepNM = c.navValue(.terrainStepNM, default: d.terrainStepNM)
            enrouteTerrainClearanceFt = c.navValue(.enrouteTerrainClearanceFt, default: d.enrouteTerrainClearanceFt)
        }
    }

    public var configuration: Configuration
    /// Terrain for the floor of the glide; nil uses the given ground elevation (or 0).
    public var elevationProvider: (any ElevationProvider)?

    public init(configuration: Configuration = .init(), elevationProvider: (any ElevationProvider)? = nil) {
        self.configuration = configuration
        self.elevationProvider = elevationProvider
    }

    /// Best-glide TAS for a glide from `altitudeFt` down to `floorFt`.
    public func trueAirspeedKt(altitudeFt: Double, floorFt: Double) -> Double {
        if let tas = NavMath.finite(configuration.bestGlideTASKt), tas > 0 { return tas }
        let kias = max(0, NavMath.finite(configuration.bestGlideKIAS) ?? 0)
        let mid = (altitudeFt + min(altitudeFt, floorFt)) / 2
        let oat = Atmosphere.isaTemperatureC(pressureAltitudeFt: mid) + configuration.isaDeviationC
        let tas = Atmosphere.trueAirspeedKt(calibratedKt: kias, pressureAltitudeFt: mid, oatC: oat)
        return tas.isFinite ? tas : kias
    }

    /// Sink rate at best glide, ft/min: TAS (kt × 6076.12 ft/NM ÷ 60) ÷ glide ratio.
    public func sinkRateFpm(trueAirspeedKt tas: Double) -> Double {
        let ratio = configuration.glideRatio
        guard ratio.isFinite, ratio > 0, tas.isFinite, tas > 0 else { return 0 }
        return tas * NavMath.feetPerNM / 60 / ratio
    }

    /// The glide range from `position` at `altitudeFt` (AMSL) in `wind`.
    /// `groundElevationFt` overrides the provider's elevation at the position.
    public func glideRange(from position: Coordinate, altitudeFt: Double, wind: Wind = .calm,
                           groundElevationFt: Double? = nil) -> GlideRange {
        let altitude = NavMath.finite(altitudeFt) ?? 0
        let ground = NavMath.finite(groundElevationFt) ?? NavMath.finite(elevationProvider?.elevationFt(at: position)) ?? 0
        let safety = max(0, configuration.safetyHeightFt)
        let floor = ground + safety
        let usable = max(0, altitude - floor)
        let tas = trueAirspeedKt(altitudeFt: altitude, floorFt: floor)
        let sink = sinkRateFpm(trueAirspeedKt: tas)
        let timeAloftMinutes = sink > 0 ? usable / sink : 0
        let step = NavMath.clamp(NavMath.finite(configuration.bearingStepDegrees) ?? 10, 1, 90)
        let count = max(4, Int((360 / step).rounded()))
        var samples: [GlideRange.Sample] = []
        samples.reserveCapacity(count)
        for i in 0..<count {
            let bearing = Double(i) * 360 / Double(count)
            let gs = NavMath.groundSpeed(trackTrue: bearing, trueAirspeedKt: tas, wind: wind)
            var distance = gs * timeAloftMinutes / 60
            if let provider = elevationProvider, distance > 0, gs > 0 {
                distance = terrainLimitedRange(from: position, bearing: bearing, altitudeFt: altitude, groundSpeedKt: gs,
                                               sinkFpm: sink, fallbackElevationFt: ground, provider: provider)
            }
            samples.append(GlideRange.Sample(bearingTrue: bearing, groundSpeedKt: gs, distanceNM: distance,
                                             endpoint: distance > 0
                                                 ? Geodesy.destination(from: position, bearing: bearing, distanceNM: distance)
                                                 : position))
        }
        var ring = samples.map(\.endpoint)
        if let first = ring.first { ring.append(first) }
        return GlideRange(center: position, altitudeFt: altitude, floorFt: floor, wind: wind, trueAirspeedKt: tas,
                          sinkRateFpm: sink, timeAloftSeconds: timeAloftMinutes * 60,
                          stillAirRangeNM: tas * timeAloftMinutes / 60, samples: samples, ring: ring)
    }

    /// Marches outwards until the glide path meets terrain + safety height.
    private func terrainLimitedRange(from p: Coordinate, bearing: Double, altitudeFt: Double, groundSpeedKt gs: Double,
                                     sinkFpm: Double, fallbackElevationFt: Double, provider: any ElevationProvider) -> Double {
        let safety = max(0, configuration.safetyHeightFt)
        let dropPerNM = sinkFpm * 60 / gs
        guard dropPerNM > 0 else { return 0 }
        func terrain(_ c: Coordinate) -> Double { NavMath.finite(provider.elevationFt(at: c)) ?? fallbackElevationFt }
        var previousS = 0.0
        var previousMargin = altitudeFt - (terrain(p) + safety)
        guard previousMargin > 0 else { return 0 }
        // Upper bound: terrain no lower than 1000 ft below sea level, capped at 300 NM.
        let maxS = min(300, (altitudeFt - safety + 1000) / dropPerNM)
        let step = max(0.02, configuration.terrainStepNM)
        var s = step
        var iterations = 0
        while iterations < 20_000 {
            iterations += 1
            let sc = min(s, maxS)
            let margin = altitudeFt - dropPerNM * sc - (terrain(Geodesy.destination(from: p, bearing: bearing, distanceNM: sc)) + safety)
            if margin <= 0 {
                return previousS + (sc - previousS) * previousMargin / (previousMargin - margin)
            }
            previousS = sc
            previousMargin = margin
            if sc >= maxS { break }
            s += step
        }
        return previousS
    }

    /// Whether `target` (elevation `targetElevationFt`) can be reached from `position` at
    /// `altitudeFt` in `wind`, arriving at least `requiredArrivalHeightFt` (default: the
    /// safety height) above the target.
    public func reach(_ target: Coordinate, targetElevationFt: Double, from position: Coordinate, altitudeFt: Double,
                      wind: Wind = .calm, requiredArrivalHeightFt: Double? = nil) -> GlideReach {
        let altitude = NavMath.finite(altitudeFt) ?? 0
        let elevation = NavMath.finite(targetElevationFt) ?? 0
        let required = NavMath.finite(requiredArrivalHeightFt) ?? max(0, configuration.safetyHeightFt)
        let distance = Geodesy.distanceNM(position, target)
        let bearing = distance > 1e-6 ? Geodesy.initialBearing(position, target) : 0
        let tas = trueAirspeedKt(altitudeFt: altitude, floorFt: elevation + required)
        let sink = sinkRateFpm(trueAirspeedKt: tas)
        let gs = distance > 1e-6 ? NavMath.groundSpeed(trackTrue: bearing, trueAirspeedKt: tas, wind: wind) : tas
        var reach = GlideReach(target: target, targetElevationFt: elevation, distanceNM: distance, bearingTrue: bearing,
                               groundSpeedKt: gs, timeSeconds: nil, arrivalAltitudeFt: nil, arrivalHeightFt: nil,
                               requiredArrivalHeightFt: required, marginFt: nil, isTerrainClear: true, isReachable: false)
        guard distance <= 1e-6 || gs > 0 else { return reach }
        let time = distance > 1e-6 ? distance / gs * 3600 : 0
        let arrival = altitude - sink * time / 60
        reach.timeSeconds = time
        reach.arrivalAltitudeFt = arrival
        reach.arrivalHeightFt = arrival - elevation
        reach.marginFt = arrival - elevation - required
        if let provider = elevationProvider, distance > 1e-6 {
            let step = max(0.02, configuration.terrainStepNM)
            let n = min(5000, max(1, Int((distance / step).rounded(.up))))
            for k in 1..<n {
                let s = distance * Double(k) / Double(n)
                guard let t = NavMath.finite(provider.elevationFt(at: Geodesy.destination(from: position, bearing: bearing,
                                                                                        distanceNM: s))) else { continue }
                let glideAltitude = altitude - sink * (s / gs * 60)
                if glideAltitude - t < configuration.enrouteTerrainClearanceFt {
                    reach.isTerrainClear = false
                    break
                }
            }
        }
        reach.isReachable = (reach.marginFt ?? -1) >= 0 && reach.isTerrainClear
        return reach
    }

    /// `reach(_:)` for an aerodrome (its reference point and elevation).
    public func reach(airport: Airport, from position: Coordinate, altitudeFt: Double, wind: Wind = .calm,
                      requiredArrivalHeightFt: Double? = nil) -> GlideReach {
        reach(airport.coordinate, targetElevationFt: airport.elevationFt, from: position, altitudeFt: altitudeFt, wind: wind,
              requiredArrivalHeightFt: requiredArrivalHeightFt)
    }
}
