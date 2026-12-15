import Foundation
import SkyCore

/// Options for `NavLogCalculator`.
public struct NavLogOptions: Codable, Hashable, Sendable {
    /// Model the climb from the departure and the descent to the destination (and
    /// mid-route altitude changes) with the aircraft's climb/descent performance.
    /// When false every leg is flown level at its planned altitude.
    public var modelClimbAndDescent: Bool
    /// Height above the destination elevation at which the descent ends (circuit
    /// height). Belgian VACs commonly publish ~1000 ft AAL; check the chart.
    public var patternAltitudeAboveDestinationFt: Double
    /// Overrides the departure elevation (otherwise `RouteWaypoint.elevationFt`;
    /// 0 ft when unknown, which is conservative for the climb distance).
    public var departureElevationFt: Double?
    /// Overrides the destination elevation (otherwise `RouteWaypoint.elevationFt`; 0 ft when unknown).
    public var destinationElevationFt: Double?
    /// Usable fuel on board at take-off (after taxi), litres. When set, every leg
    /// reports the remaining fuel.
    public var fuelAtTakeoffL: Double?

    public init(modelClimbAndDescent: Bool = true, patternAltitudeAboveDestinationFt: Double = 1000,
                departureElevationFt: Double? = nil, destinationElevationFt: Double? = nil,
                fuelAtTakeoffL: Double? = nil) {
        self.modelClimbAndDescent = modelClimbAndDescent
        self.patternAltitudeAboveDestinationFt = patternAltitudeAboveDestinationFt
        self.departureElevationFt = departureElevationFt
        self.destinationElevationFt = destinationElevationFt
        self.fuelAtTakeoffL = fuelAtTakeoffL
    }
}

/// Flight phase of a nav-log segment.
public enum NavLogPhase: String, Codable, CaseIterable, Sendable {
    case climb, cruise, descent

    public var displayName: String {
        switch self { case .climb: "Climb"; case .cruise: "Cruise"; case .descent: "Descent" }
    }
}

/// A part of a leg flown in one phase (climb, cruise or descent).
public struct NavLogSegment: Codable, Hashable, Sendable {
    public var legIndex: Int
    public var phase: NavLogPhase
    /// Distance from departure where the segment starts / ends.
    public var startDistanceNM: Double
    public var endDistanceNM: Double
    public var startAltitudeFt: Double
    public var endAltitudeFt: Double
    public var trueAirspeedKt: Double
    /// Ground speed used for the time computation (see `NavLogWindSolution.effectiveGroundSpeedKt`).
    public var groundSpeedKt: Double
    public var timeSeconds: Double
    public var fuelL: Double
    /// Time from take-off at the start of the segment.
    public var startTimeOffsetSeconds: Double
    /// Fuel used since take-off at the start of the segment.
    public var startFuelUsedL: Double

    public init(legIndex: Int, phase: NavLogPhase, startDistanceNM: Double, endDistanceNM: Double,
                startAltitudeFt: Double, endAltitudeFt: Double, trueAirspeedKt: Double, groundSpeedKt: Double,
                timeSeconds: Double, fuelL: Double, startTimeOffsetSeconds: Double = 0, startFuelUsedL: Double = 0) {
        self.legIndex = legIndex
        self.phase = phase
        self.startDistanceNM = startDistanceNM
        self.endDistanceNM = endDistanceNM
        self.startAltitudeFt = startAltitudeFt
        self.endAltitudeFt = endAltitudeFt
        self.trueAirspeedKt = trueAirspeedKt
        self.groundSpeedKt = groundSpeedKt
        self.timeSeconds = timeSeconds
        self.fuelL = fuelL
        self.startTimeOffsetSeconds = startTimeOffsetSeconds
        self.startFuelUsedL = startFuelUsedL
    }

    public var distanceNM: Double { endDistanceNM - startDistanceNM }
}

/// A computed top of climb (TOC) or top of descent (TOD).
public struct NavLogVerticalPoint: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case topOfClimb, topOfDescent

        /// "TOC" / "TOD".
        public var abbreviation: String { self == .topOfClimb ? "TOC" : "TOD" }
    }

    public var id: String { "\(kind.rawValue)-\(PlanningFormat.fixed(distanceFromDepartureNM, 4))" }
    public var kind: Kind
    public var distanceFromDepartureNM: Double
    /// Leg on which the point lies.
    public var legIndex: Int
    /// Distance from the start of `legIndex`.
    public var distanceIntoLegNM: Double
    public var coordinate: Coordinate
    public var altitudeFt: Double
    /// False when the climb meets the descent before the planned altitude is reached (short legs).
    public var reachesPlannedAltitude: Bool
    public var timeFromDepartureSeconds: Double
    public var eta: Date
    /// Fuel used since take-off.
    public var fuelUsedL: Double

    public init(kind: Kind, distanceFromDepartureNM: Double, legIndex: Int, distanceIntoLegNM: Double,
                coordinate: Coordinate, altitudeFt: Double, reachesPlannedAltitude: Bool,
                timeFromDepartureSeconds: Double, eta: Date, fuelUsedL: Double) {
        self.kind = kind
        self.distanceFromDepartureNM = distanceFromDepartureNM
        self.legIndex = legIndex
        self.distanceIntoLegNM = distanceIntoLegNM
        self.coordinate = coordinate
        self.altitudeFt = altitudeFt
        self.reachesPlannedAltitude = reachesPlannedAltitude
        self.timeFromDepartureSeconds = timeFromDepartureSeconds
        self.eta = eta
        self.fuelUsedL = fuelUsedL
    }

    /// "TOC" / "TOD".
    public var label: String { kind.abbreviation }
}

/// One line of the navigation log (PLOG).
public struct NavLogLeg: Codable, Hashable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var from: RouteWaypoint
    public var to: RouteWaypoint
    public var fromLabel: String { from.label }
    public var toLabel: String { to.label }

    /// Initial great-circle true course.
    public var trueCourse: Double
    /// Magnetic variation at the leg midpoint (east positive).
    public var magneticVariation: Double
    public var magneticCourse: Double
    /// Planned (cruise) altitude of the leg, ft AMSL.
    public var altitudeFt: Double
    /// Wind at the leg midpoint, at the planned altitude, at the estimated time over the midpoint.
    public var wind: Wind
    /// Cruise TAS.
    public var trueAirspeedKt: Double
    /// Wind correction angle for the cruise portion (positive = right).
    public var windCorrectionAngle: Double
    public var trueHeading: Double
    public var magneticHeading: Double
    /// Cruise ground speed (wind triangle at cruise TAS).
    public var groundSpeedKt: Double
    public var headwindKt: Double
    public var crosswindKt: Double

    public var distanceNM: Double
    /// Total leg time including any climb/descent portions.
    public var timeSeconds: Double
    public var fuelL: Double
    /// Distance from departure at the start of the leg.
    public var startDistanceNM: Double
    public var cumulativeDistanceNM: Double
    public var cumulativeTimeSeconds: Double
    public var cumulativeFuelL: Double
    /// Estimated time over the `to` waypoint.
    public var eta: Date
    /// Fuel remaining over the `to` waypoint, if a take-off fuel was given.
    public var remainingFuelL: Double?

    /// Profile altitude at the start and end of the leg.
    public var startAltitudeFt: Double
    public var endAltitudeFt: Double
    public var climbDistanceNM: Double
    public var cruiseDistanceNM: Double
    public var descentDistanceNM: Double
    /// False when wind makes the leg (or its climb/descent portion) impossible to fly.
    public var isFlyable: Bool
    public var segments: [NavLogSegment]
    /// Minimum safe altitude of the leg, filled from a `VerticalProfile` with
    /// `NavLog.applyMinimumSafeAltitudes(from:)`.
    public var minimumSafeAltitudeFt: Double?

    public init(index: Int, from: RouteWaypoint, to: RouteWaypoint, trueCourse: Double, magneticVariation: Double,
                magneticCourse: Double, altitudeFt: Double, wind: Wind, trueAirspeedKt: Double,
                windCorrectionAngle: Double, trueHeading: Double, magneticHeading: Double, groundSpeedKt: Double,
                headwindKt: Double, crosswindKt: Double, distanceNM: Double, timeSeconds: Double, fuelL: Double,
                startDistanceNM: Double, cumulativeDistanceNM: Double, cumulativeTimeSeconds: Double,
                cumulativeFuelL: Double, eta: Date, remainingFuelL: Double?, startAltitudeFt: Double,
                endAltitudeFt: Double, climbDistanceNM: Double, cruiseDistanceNM: Double, descentDistanceNM: Double,
                isFlyable: Bool, segments: [NavLogSegment], minimumSafeAltitudeFt: Double? = nil) {
        self.index = index
        self.from = from
        self.to = to
        self.trueCourse = trueCourse
        self.magneticVariation = magneticVariation
        self.magneticCourse = magneticCourse
        self.altitudeFt = altitudeFt
        self.wind = wind
        self.trueAirspeedKt = trueAirspeedKt
        self.windCorrectionAngle = windCorrectionAngle
        self.trueHeading = trueHeading
        self.magneticHeading = magneticHeading
        self.groundSpeedKt = groundSpeedKt
        self.headwindKt = headwindKt
        self.crosswindKt = crosswindKt
        self.distanceNM = distanceNM
        self.timeSeconds = timeSeconds
        self.fuelL = fuelL
        self.startDistanceNM = startDistanceNM
        self.cumulativeDistanceNM = cumulativeDistanceNM
        self.cumulativeTimeSeconds = cumulativeTimeSeconds
        self.cumulativeFuelL = cumulativeFuelL
        self.eta = eta
        self.remainingFuelL = remainingFuelL
        self.startAltitudeFt = startAltitudeFt
        self.endAltitudeFt = endAltitudeFt
        self.climbDistanceNM = climbDistanceNM
        self.cruiseDistanceNM = cruiseDistanceNM
        self.descentDistanceNM = descentDistanceNM
        self.isFlyable = isFlyable
        self.segments = segments
        self.minimumSafeAltitudeFt = minimumSafeAltitudeFt
    }

    /// Distance / time over the whole leg (climb and descent included).
    public var averageGroundSpeedKt: Double {
        timeSeconds > 0 ? distanceNM / (timeSeconds / 3600) : groundSpeedKt
    }

    /// "EBAW → VRP N".
    public var title: String { "\(fromLabel) → \(toLabel)" }

    /// Leg time as "0:12".
    public var timeText: String { PlanningFormat.hmm(timeSeconds) }
}

/// A complete navigation log: one `NavLogLeg` per route leg, TOC/TOD points,
/// the planned altitude profile and totals.
public struct NavLog: Codable, Hashable, Sendable {
    public var routeID: UUID
    public var routeTitle: String
    /// Take-off time the log was computed for.
    public var departureTime: Date
    public var legs: [NavLogLeg]
    /// TOC/TOD points in route order.
    public var verticalPoints: [NavLogVerticalPoint]
    public var altitudeProfile: NavLogAltitudeProfile
    public var departureElevationFt: Double
    public var destinationElevationFt: Double
    /// Altitude at which the final descent ends (destination elevation + pattern height).
    public var descentTargetAltitudeFt: Double
    public var fuelAtTakeoffL: Double?
    public var totalDistanceNM: Double
    public var totalTimeSeconds: Double
    public var totalFuelL: Double
    public var arrivalTime: Date

    public init(routeID: UUID, routeTitle: String, departureTime: Date, legs: [NavLogLeg],
                verticalPoints: [NavLogVerticalPoint], altitudeProfile: NavLogAltitudeProfile,
                departureElevationFt: Double, destinationElevationFt: Double, descentTargetAltitudeFt: Double,
                fuelAtTakeoffL: Double?, totalDistanceNM: Double, totalTimeSeconds: Double, totalFuelL: Double,
                arrivalTime: Date) {
        self.routeID = routeID
        self.routeTitle = routeTitle
        self.departureTime = departureTime
        self.legs = legs
        self.verticalPoints = verticalPoints
        self.altitudeProfile = altitudeProfile
        self.departureElevationFt = departureElevationFt
        self.destinationElevationFt = destinationElevationFt
        self.descentTargetAltitudeFt = descentTargetAltitudeFt
        self.fuelAtTakeoffL = fuelAtTakeoffL
        self.totalDistanceNM = totalDistanceNM
        self.totalTimeSeconds = totalTimeSeconds
        self.totalFuelL = totalFuelL
        self.arrivalTime = arrivalTime
    }

    /// All segments in route order.
    public var segments: [NavLogSegment] { legs.flatMap(\.segments) }

    public var hasUnflyableLegs: Bool { legs.contains { !$0.isFlyable } }

    /// Fuel remaining at the destination, if a take-off fuel was given.
    public var landingFuelL: Double? { fuelAtTakeoffL.map { $0 - totalFuelL } }

    /// Total flight time as "1:05".
    public var totalTimeText: String { PlanningFormat.hmm(totalTimeSeconds) }

    /// Time from take-off to the point `distanceNM` along the route.
    public func timeFromDeparture(atDistanceNM distanceNM: Double) -> TimeInterval {
        interpolate(distanceNM, value: { $0.timeSeconds }, start: { $0.startTimeOffsetSeconds }) ?? 0
    }

    /// Fuel used from take-off to the point `distanceNM` along the route.
    public func fuelUsed(atDistanceNM distanceNM: Double) -> Double {
        interpolate(distanceNM, value: { $0.fuelL }, start: { $0.startFuelUsedL }) ?? 0
    }

    /// Estimated time over the point `distanceNM` along the route.
    public func eta(atDistanceNM distanceNM: Double) -> Date {
        departureTime.addingTimeInterval(timeFromDeparture(atDistanceNM: distanceNM))
    }

    /// Copies the per-leg minimum safe altitudes of a vertical profile into the legs.
    public mutating func applyMinimumSafeAltitudes(from profile: VerticalProfile) {
        for msa in profile.legMSAs where legs.indices.contains(msa.legIndex) {
            legs[msa.legIndex].minimumSafeAltitudeFt = msa.msaFt
        }
    }

    private func interpolate(_ s: Double, value: (NavLogSegment) -> Double, start: (NavLogSegment) -> Double) -> Double? {
        let segs = segments
        guard let first = segs.first, let last = segs.last else { return nil }
        guard s.isFinite else { return nil }
        if s <= first.startDistanceNM { return start(first) }
        if s >= last.endDistanceNM { return start(last) + value(last) }
        var previous = first
        for seg in segs {
            if s >= seg.startDistanceNM && s <= seg.endDistanceNM {
                let d = seg.distanceNM
                let f = d > 1e-12 ? (s - seg.startDistanceNM) / d : 1
                return start(seg) + value(seg) * f
            }
            if seg.endDistanceNM <= s { previous = seg }
        }
        return start(previous) + value(previous)
    }
}
