import Foundation
import SkyCore

/// The solved wind triangle for one course: heading to steer and resulting ground speed.
///
/// Sign conventions: `windCorrectionAngle` is positive when the heading is to the
/// RIGHT of the course (wind from the right); `headwindKt` is positive for a
/// headwind and negative for a tailwind; `crosswindKt` is positive from the right.
public struct NavLogWindSolution: Hashable, Sendable {
    /// Desired track over the ground, degrees true.
    public var trueCourse: Double
    public var trueAirspeedKt: Double
    public var wind: Wind
    /// Heading minus course, degrees (−90…90).
    public var windCorrectionAngle: Double
    /// Heading to steer, degrees true.
    public var trueHeading: Double
    /// Ground speed along the course. May be zero or negative when the leg cannot be flown.
    public var groundSpeedKt: Double
    public var headwindKt: Double
    public var crosswindKt: Double
    /// False when the crosswind exceeds the TAS (the track cannot be held) or the
    /// resulting ground speed is below `NavLogWindTriangle.minimumGroundSpeedKt`.
    public var isFlyable: Bool

    public init(trueCourse: Double, trueAirspeedKt: Double, wind: Wind, windCorrectionAngle: Double,
                trueHeading: Double, groundSpeedKt: Double, headwindKt: Double, crosswindKt: Double, isFlyable: Bool) {
        self.trueCourse = trueCourse
        self.trueAirspeedKt = trueAirspeedKt
        self.wind = wind
        self.windCorrectionAngle = windCorrectionAngle
        self.trueHeading = trueHeading
        self.groundSpeedKt = groundSpeedKt
        self.headwindKt = headwindKt
        self.crosswindKt = crosswindKt
        self.isFlyable = isFlyable
    }

    /// Ground speed used for time/fuel arithmetic: never below
    /// `NavLogWindTriangle.minimumGroundSpeedKt`, so unflyable legs produce very long
    /// (but finite) times instead of infinities. Always check `isFlyable`.
    public var effectiveGroundSpeedKt: Double {
        guard groundSpeedKt.isFinite else { return NavLogWindTriangle.minimumGroundSpeedKt }
        return max(groundSpeedKt, NavLogWindTriangle.minimumGroundSpeedKt)
    }

    /// Magnetic heading for a given variation (east positive).
    public func magneticHeading(variation: Double) -> Double {
        Geodesy.normalize(trueHeading - variation)
    }
}

/// Exact flat-earth wind triangle used by the nav log, fuel and diversion planners.
///
///     WCA = asin( W · sin(WD − TC) / TAS )
///     GS  = TAS · cos(WCA) − W · cos(WD − TC)
///
/// where WD is the direction the wind blows FROM (true) and TC the true course.
public enum NavLogWindTriangle {
    /// Ground speeds below this are treated as "cannot make progress" (unflyable).
    public static let minimumGroundSpeedKt = 1.0

    /// Solves for heading and ground speed on `trueCourse` at `trueAirspeedKt` in `wind`.
    public static func solve(trueCourse: Double, trueAirspeedKt: Double, wind: Wind) -> NavLogWindSolution {
        let tc = trueCourse.isFinite ? Geodesy.normalize(trueCourse) : 0
        let tas = trueAirspeedKt.isFinite ? trueAirspeedKt : 0
        let w = wind.speedKt.isFinite ? max(0, wind.speedKt) : 0
        let wd = wind.directionTrue.isFinite ? wind.directionTrue : 0
        let relative = Geodesy.rad(wd - tc)
        let headwind = w * cos(relative)
        let crosswind = w * sin(relative)

        guard tas > 0 else {
            return NavLogWindSolution(trueCourse: tc, trueAirspeedKt: max(0, tas), wind: wind, windCorrectionAngle: 0,
                                      trueHeading: tc, groundSpeedKt: -headwind, headwindKt: headwind,
                                      crosswindKt: crosswind, isFlyable: false)
        }
        let ratio = crosswind / tas
        if abs(ratio) > 1 {
            // The crosswind is stronger than the TAS: no heading holds the course.
            let wca = ratio > 0 ? 90.0 : -90.0
            return NavLogWindSolution(trueCourse: tc, trueAirspeedKt: tas, wind: wind, windCorrectionAngle: wca,
                                      trueHeading: Geodesy.normalize(tc + wca), groundSpeedKt: -headwind,
                                      headwindKt: headwind, crosswindKt: crosswind, isFlyable: false)
        }
        let wcaRad = asin(ratio)
        let gs = tas * cos(wcaRad) - headwind
        let wca = Geodesy.deg(wcaRad)
        return NavLogWindSolution(trueCourse: tc, trueAirspeedKt: tas, wind: wind, windCorrectionAngle: wca,
                                  trueHeading: Geodesy.normalize(tc + wca), groundSpeedKt: gs,
                                  headwindKt: headwind, crosswindKt: crosswind,
                                  isFlyable: gs >= minimumGroundSpeedKt)
    }

    /// The inverse problem: track and ground speed obtained when steering
    /// `trueHeading` at `trueAirspeedKt` in `wind` (vector sum of air and wind velocity).
    public static func track(trueHeading: Double, trueAirspeedKt: Double, wind: Wind) -> (trackTrue: Double, groundSpeedKt: Double) {
        let h = Geodesy.rad(trueHeading.isFinite ? trueHeading : 0)
        let tas = trueAirspeedKt.isFinite ? max(0, trueAirspeedKt) : 0
        let v = wind.vector
        let east = tas * sin(h) + v.east
        let north = tas * cos(h) + v.north
        let gs = (east * east + north * north).squareRoot()
        let track = gs > 1e-9 ? Geodesy.normalize(Geodesy.deg(atan2(east, north))) : Geodesy.normalize(trueHeading.isFinite ? trueHeading : 0)
        return (track, gs)
    }
}
