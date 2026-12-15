import ActivityKit
import Foundation

// Compiled into BOTH the app and the widget extension — Foundation + ActivityKit only.

/// Live Activity of a flight in progress: Lock Screen and Dynamic Island show the next
/// waypoint, distance, ETE/ETA, ground speed and altitude, plus the current alert.
nonisolated struct FlightActivityAttributes: ActivityAttributes {
    /// Values that change during the flight.
    nonisolated struct ContentState: Codable, Hashable, Sendable {
        /// Name or identifier of the next waypoint ("EBKT", "VRP N").
        var nextWaypoint: String
        /// Distance to the next waypoint, NM.
        var distanceNM: Double
        /// Magnetic bearing to the next waypoint, degrees.
        var bearingMagnetic: Double
        /// Estimated time en route to the next waypoint, seconds.
        var eteSeconds: Double
        /// Estimated time of arrival at the next waypoint.
        var eta: Date
        /// Ground speed, knots.
        var groundSpeedKt: Double
        /// Altitude, feet AMSL.
        var altitudeFt: Double
        /// Current alert ("Airspace ahead: EBBR CTR"), if any.
        var alertText: String?
        /// Fuel remaining, litres, if tracked.
        var fuelRemainingL: Double?

        init(nextWaypoint: String, distanceNM: Double, bearingMagnetic: Double, eteSeconds: Double, eta: Date,
             groundSpeedKt: Double, altitudeFt: Double, alertText: String? = nil, fuelRemainingL: Double? = nil) {
            self.nextWaypoint = nextWaypoint
            self.distanceNM = distanceNM
            self.bearingMagnetic = bearingMagnetic
            self.eteSeconds = eteSeconds
            self.eta = eta
            self.groundSpeedKt = groundSpeedKt
            self.altitudeFt = altitudeFt
            self.alertText = alertText
            self.fuelRemainingL = fuelRemainingL
        }

        /// "045°".
        var bearingText: String {
            var d = Int(bearingMagnetic.rounded()) % 360
            if d <= 0 { d += 360 }
            return String(format: "%03d°", d)
        }

        /// "12.4" / "125".
        var distanceText: String {
            distanceNM < 10 ? String(format: "%.1f", distanceNM) : String(format: "%.0f", distanceNM)
        }

        /// "14:05Z".
        var etaUTCText: String {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC") ?? TimeZone(secondsFromGMT: 0) ?? .current
            let c = calendar.dateComponents([.hour, .minute], from: eta)
            return String(format: "%02d:%02dZ", c.hour ?? 0, c.minute ?? 0)
        }

        /// "12 min" / "1:05".
        var eteText: String {
            let minutes = Int((max(0, eteSeconds) / 60).rounded())
            return minutes < 60 ? "\(minutes) min" : String(format: "%d:%02d", minutes / 60, minutes % 60)
        }

        /// Sample state for previews.
        static let preview = ContentState(nextWaypoint: "EBKT", distanceNM: 12.4, bearingMagnetic: 254,
                                          eteSeconds: 7 * 60, eta: Date().addingTimeInterval(7 * 60),
                                          groundSpeedKt: 106, altitudeFt: 2500,
                                          alertText: "Airspace ahead: EBBR CTR", fuelRemainingL: 72)
    }

    /// "EBAW – EBKT".
    var routeTitle: String
    /// "OO-ABC".
    var aircraftRegistration: String

    init(routeTitle: String, aircraftRegistration: String) {
        self.routeTitle = routeTitle
        self.aircraftRegistration = aircraftRegistration
    }

    /// Sample attributes for previews.
    static let preview = FlightActivityAttributes(routeTitle: "EBAW – EBKT", aircraftRegistration: "OO-SKY")
}
