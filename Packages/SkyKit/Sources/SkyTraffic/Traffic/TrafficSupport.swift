import Foundation
import SkyCore

/// Emergency / priority status broadcast by a target (GDL 90 "p" nibble, DO-282 codes).
public enum TrafficEmergencyCode: Hashable, Sendable, Codable {
    case none, general, medical, minimumFuel, noCommunication, unlawfulInterference, downedAircraft
    case reserved(UInt8)

    public init(code: UInt8) {
        switch code & 0x0F {
        case 0: self = .none
        case 1: self = .general
        case 2: self = .medical
        case 3: self = .minimumFuel
        case 4: self = .noCommunication
        case 5: self = .unlawfulInterference
        case 6: self = .downedAircraft
        default: self = .reserved(code & 0x0F)
        }
    }

    public var code: UInt8 {
        switch self {
        case .none: 0
        case .general: 1
        case .medical: 2
        case .minimumFuel: 3
        case .noCommunication: 4
        case .unlawfulInterference: 5
        case .downedAircraft: 6
        case .reserved(let c): c & 0x0F
        }
    }

    /// True for any declared emergency (reserved codes are not treated as emergencies).
    public var isEmergency: Bool {
        switch self {
        case .none, .reserved: false
        default: true
        }
    }

    /// Short English label, e.g. "Minimum fuel". Empty for `.none`.
    public var displayName: String {
        switch self {
        case .none: ""
        case .general: "Emergency"
        case .medical: "Medical emergency"
        case .minimumFuel: "Minimum fuel"
        case .noCommunication: "No communication"
        case .unlawfulInterference: "Unlawful interference"
        case .downedAircraft: "Downed aircraft"
        case .reserved(let c): "Status \(c)"
        }
    }
}

/// Small numeric helpers shared by the module (internal).
enum TrafficMath {
    /// Rounds and clamps a Double into `lo...hi` without ever trapping (NaN → `lo`).
    static func clampedInt(_ value: Double, _ lo: Int, _ hi: Int) -> Int {
        guard value.isFinite else { return value.isNaN ? lo : (value > 0 ? hi : lo) }
        let r = value.rounded()
        if r <= Double(lo) { return lo }
        if r >= Double(hi) { return hi }
        return Int(r)
    }

    /// Clock position (1…12) of a relative bearing (degrees clockwise from the nose/track).
    static func clockPosition(relativeBearing: Double) -> Int {
        guard relativeBearing.isFinite else { return 12 }
        let hour = Int((Geodesy.normalize(relativeBearing) / 30).rounded()) % 12
        return hour == 0 ? 12 : hour
    }

    /// 8-point compass name of a true bearing ("north-east").
    static func compassPointName(_ bearing: Double) -> String {
        let names = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]
        guard bearing.isFinite else { return "north" }
        let index = Int((Geodesy.normalize(bearing) / 45).rounded()) % 8
        return names[index]
    }

    static func finiteOrNil(_ v: Double?) -> Double? {
        guard let v, v.isFinite else { return nil }
        return v
    }
}

/// UTC time-of-day helpers for receivers that only send seconds since midnight.
enum TrafficTime {
    static let secondsPerDay: TimeInterval = 86_400
    /// 1024 GPS weeks — the roll-over period of the legacy 10-bit GPS week number.
    static let gpsWeekRolloverSeconds: TimeInterval = 1024 * 7 * 86_400

    /// The instant with the given UTC time of day that lies within 12 h of `reference`.
    static func resolve(timeOfDaySeconds: Double, near reference: Date) -> Date {
        let refSeconds = reference.timeIntervalSince1970
        let midnight = (refSeconds / secondsPerDay).rounded(.down) * secondsPerDay
        var candidate = midnight + timeOfDaySeconds
        if candidate - refSeconds > secondsPerDay / 2 { candidate -= secondsPerDay }
        if refSeconds - candidate > secondsPerDay / 2 { candidate += secondsPerDay }
        return Date(timeIntervalSince1970: candidate)
    }

    /// Corrects a GPS date that was decoded 1024 weeks (or a multiple) too early by
    /// receivers with the GPS week-number roll-over bug. Only dates more than ~9.8 years
    /// before `reference` are moved.
    static func correctingWeekRollover(_ date: Date, reference: Date) -> Date {
        var d = date
        var guardCount = 0
        while reference.timeIntervalSince(d) > gpsWeekRolloverSeconds / 2, guardCount < 8 {
            d = d.addingTimeInterval(gpsWeekRolloverSeconds)
            guardCount += 1
        }
        return d
    }

    static func utcDate(year: Int, month: Int, day: Int, secondsOfDay: Double) -> Date? {
        guard (1...12).contains(month), (1...31).contains(day), secondsOfDay.isFinite,
              secondsOfDay >= 0, secondsOfDay < secondsPerDay + 1 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        guard let utc = TimeZone(identifier: "UTC") else { return nil }
        calendar.timeZone = utc
        guard let midnight = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.day, from: midnight) == day else { return nil }
        return midnight.addingTimeInterval(secondsOfDay)
    }
}
