import Foundation

/// One position report from a GPS (internal, external receiver or the simulator).
public struct PositionFix: Codable, Hashable, Sendable {
    public enum Source: String, Codable, Sendable { case internalGPS, externalGPS, simulator, replay }

    public var timestamp: Date
    public var coordinate: Coordinate
    /// GPS altitude in feet AMSL.
    public var altitudeFt: Double?
    /// Pressure altitude in feet (from an ADS-B receiver/AHRS), if available.
    public var pressureAltitudeFt: Double?
    public var groundSpeedKt: Double?
    /// Track over ground, degrees true.
    public var trackTrue: Double?
    public var verticalSpeedFpm: Double?
    public var horizontalAccuracyM: Double?
    public var verticalAccuracyM: Double?
    public var source: Source

    public init(timestamp: Date, coordinate: Coordinate, altitudeFt: Double? = nil, pressureAltitudeFt: Double? = nil,
                groundSpeedKt: Double? = nil, trackTrue: Double? = nil, verticalSpeedFpm: Double? = nil,
                horizontalAccuracyM: Double? = nil, verticalAccuracyM: Double? = nil, source: Source = .internalGPS) {
        self.timestamp = timestamp
        self.coordinate = coordinate
        self.altitudeFt = altitudeFt
        self.pressureAltitudeFt = pressureAltitudeFt
        self.groundSpeedKt = groundSpeedKt
        self.trackTrue = trackTrue
        self.verticalSpeedFpm = verticalSpeedFpm
        self.horizontalAccuracyM = horizontalAccuracyM
        self.verticalAccuracyM = verticalAccuracyM
        self.source = source
    }
}
