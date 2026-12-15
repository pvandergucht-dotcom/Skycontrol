import Foundation

/// Wind as reported in aviation: the TRUE direction it blows FROM and its speed in knots.
public struct Wind: Codable, Hashable, Sendable, CustomStringConvertible {
    public var directionTrue: Double
    public var speedKt: Double
    public var gustKt: Double?

    public init(directionTrue: Double, speedKt: Double, gustKt: Double? = nil) {
        self.directionTrue = Geodesy.normalize(directionTrue)
        self.speedKt = max(0, speedKt)
        self.gustKt = gustKt
    }

    public static let calm = Wind(directionTrue: 0, speedKt: 0)

    /// Components relative to a course or runway heading (both true).
    /// headwind > 0 is a headwind (< 0 tailwind); crosswind > 0 is from the RIGHT.
    public func components(relativeTo headingTrue: Double) -> (headwind: Double, crosswind: Double) {
        let angle = Geodesy.rad(Geodesy.angleDifference(headingTrue, directionTrue))
        return (speedKt * cos(angle), speedKt * sin(angle))
    }

    /// Vector the air mass moves TOWARDS, in knots (x east, y north).
    public var vector: (east: Double, north: Double) {
        let toward = Geodesy.rad(directionTrue + 180)
        return (speedKt * sin(toward), speedKt * cos(toward))
    }

    /// Builds a wind from the velocity of the air mass (where it blows TO).
    public init(east: Double, north: Double) {
        let speed = (east * east + north * north).squareRoot()
        let toward = Geodesy.deg(atan2(east, north))
        self.init(directionTrue: toward + 180, speedKt: speed)
    }

    /// "240/15G25".
    public var description: String {
        let d = Int(directionTrue.rounded()) % 360
        var s = String(format: "%03d/%02d", d == 0 && speedKt > 0 ? 360 : d, Int(speedKt.rounded()))
        if let g = gustKt { s += String(format: "G%02d", Int(g.rounded())) }
        return s
    }
}

/// Anything that can provide the wind at a position, altitude and time —
/// a forecast grid, a constant pilot entry, a live estimate.
public protocol WindProvider: Sendable {
    func wind(at coordinate: Coordinate, altitudeFt: Double, time: Date) -> Wind?
}

/// The same wind everywhere.
public struct ConstantWindProvider: WindProvider {
    public var wind: Wind
    public init(_ wind: Wind) { self.wind = wind }
    public func wind(at coordinate: Coordinate, altitudeFt: Double, time: Date) -> Wind? { wind }
}

/// Wind and temperature at one altitude.
public struct WindLevel: Codable, Hashable, Sendable {
    public var altitudeFt: Double
    public var wind: Wind
    public var temperatureC: Double?
    public init(altitudeFt: Double, wind: Wind, temperatureC: Double? = nil) {
        self.altitudeFt = altitudeFt
        self.wind = wind
        self.temperatureC = temperatureC
    }
}
