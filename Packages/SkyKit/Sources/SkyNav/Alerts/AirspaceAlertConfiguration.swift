import Foundation
import SkyCore

/// Settings of the airspace alert engine. Codable for persistence; decoding is lenient
/// (missing or malformed keys fall back to the defaults).
///
/// Which airspaces alert: an airspace alerts when its CLASS is in `alertClasses` OR its
/// TYPE is in `alertTypes` (FIR/UIR/FIS sectors never alert), unless it is ignored or
/// known to be inactive, and subject to the activation toggles.
public struct AirspaceAlertConfiguration: Codable, Hashable, Sendable {
    /// Predicted entry within this many minutes → warning (restrictive airspace).
    public var warningLookAheadMinutes: Double = 2
    /// Predicted entry within this many minutes → caution (restrictive airspace).
    public var cautionLookAheadMinutes: Double = 5
    /// Passing within this distance of the boundary without entering → proximity alert.
    public var lateralBufferNM: Double = 0.5
    /// Within this many feet below/above the limits while laterally inside → proximity alert.
    public var verticalBufferFt: Double = 200
    /// Classes that alert (any type).
    public var alertClasses: Set<AirspaceClass> = [.a, .b, .c, .d]
    /// Types that alert regardless of class.
    public var alertTypes: Set<AirspaceType> = AirspaceAlertConfiguration.defaultAlertTypes
    /// Special-use types treated as restrictive (full warning levels). CTR/TMA/CTA and other
    /// airspace is restrictive when its class requires a VFR clearance (A–D).
    public var restrictiveTypes: Set<AirspaceType> = [.restricted, .prohibited, .danger, .tra, .tsa, .cba, .notam]
    /// Highest level for informational airspace (RMZ, TMZ, ATZ, gliding, class E/G …).
    public var informationalMaximumLevel: NavAlertLevel = .advisory
    /// Airspaces the pilot is cleared into or has dismissed for this flight.
    public var ignoredAirspaceIDs: Set<String> = []
    /// Airspaces known to be active now (AUP, MIL ON, NOTAM) — always alert, no activation caveat.
    public var activeAirspaceIDs: Set<String> = []
    /// Airspaces known to be inactive now (AUP, MIL OFF) — never alert.
    public var inactiveAirspaceIDs: Set<String> = []
    /// Alert on airspace whose activation is unknown.
    public var alertOnUnknownActivation = true
    /// Alert on AUP/UUP-activated areas (Belgian TRA/TSA/CBA, many EBR/EBD) not known to be active.
    public var alertOnAUPActivation = true
    /// Alert on military CTRs (MIL ON/OFF) not known to be active.
    public var alertOnMilitaryHoursActivation = true
    /// Alert on NOTAM-activated areas not known to be active.
    public var alertOnNOTAMActivation = true
    /// Alert on areas with published hours (the engine does not parse schedules).
    public var alertOnScheduledActivation = true
    /// QNH for converting flight-level limits; nil uses 1013.25 hPa.
    public var qnhHPa: Double?
    /// Below this ground speed (or without a track) no lateral prediction is made.
    public var minimumGroundSpeedForPredictionKt: Double = 5
    /// Vertical speeds smaller than this are ignored for vertical prediction.
    public var minimumVerticalSpeedForPredictionFpm: Double = 100

    public init() {}

    /// Everything except FIR/UIR/FIS sectors, airways and "other".
    public static let defaultAlertTypes: Set<AirspaceType> = [
        .ctr, .militaryCTR, .tma, .cta, .atz, .matz, .rmz, .tmz, .restricted, .danger, .prohibited,
        .tra, .tsa, .cba, .notam, .lowFlyingArea, .glidingSector, .parachuting,
    ]

    /// Types that never alert (they are information regions, not obstacles to VFR flight).
    public static let neverAlertTypes: Set<AirspaceType> = [.fir, .uir, .fisSector]

    /// Whether the airspace should be considered at all (filters, ignore list, activation).
    public func shouldAlert(on airspace: Airspace) -> Bool {
        guard !Self.neverAlertTypes.contains(airspace.type) else { return false }
        guard !ignoredAirspaceIDs.contains(airspace.id), !inactiveAirspaceIDs.contains(airspace.id) else { return false }
        guard alertClasses.contains(airspace.airspaceClass) || alertTypes.contains(airspace.type) else { return false }
        if activeAirspaceIDs.contains(airspace.id) { return true }
        switch airspace.activation.kind {
        case .permanent: return true
        case .scheduled: return alertOnScheduledActivation
        case .notam: return alertOnNOTAMActivation
        case .aup: return alertOnAUPActivation
        case .militaryHours: return alertOnMilitaryHoursActivation
        case .unknown: return alertOnUnknownActivation
        }
    }

    /// Restrictive airspace gets the full caution/warning levels; the rest is capped at
    /// `informationalMaximumLevel`.
    public func isRestrictive(_ airspace: Airspace) -> Bool {
        airspace.airspaceClass.requiresClearanceForVFR || restrictiveTypes.contains(airspace.type)
    }

    /// Whether the alert text should carry an activation caveat.
    public func activationUncertain(_ airspace: Airspace) -> Bool {
        airspace.activation.needsActivationCheck && !activeAirspaceIDs.contains(airspace.id)
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AirspaceAlertConfiguration()
        warningLookAheadMinutes = c.navValue(.warningLookAheadMinutes, default: d.warningLookAheadMinutes)
        cautionLookAheadMinutes = c.navValue(.cautionLookAheadMinutes, default: d.cautionLookAheadMinutes)
        lateralBufferNM = c.navValue(.lateralBufferNM, default: d.lateralBufferNM)
        verticalBufferFt = c.navValue(.verticalBufferFt, default: d.verticalBufferFt)
        alertClasses = c.navValue(.alertClasses, default: d.alertClasses)
        alertTypes = c.navValue(.alertTypes, default: d.alertTypes)
        restrictiveTypes = c.navValue(.restrictiveTypes, default: d.restrictiveTypes)
        informationalMaximumLevel = c.navValue(.informationalMaximumLevel, default: d.informationalMaximumLevel)
        ignoredAirspaceIDs = c.navValue(.ignoredAirspaceIDs, default: d.ignoredAirspaceIDs)
        activeAirspaceIDs = c.navValue(.activeAirspaceIDs, default: d.activeAirspaceIDs)
        inactiveAirspaceIDs = c.navValue(.inactiveAirspaceIDs, default: d.inactiveAirspaceIDs)
        alertOnUnknownActivation = c.navValue(.alertOnUnknownActivation, default: d.alertOnUnknownActivation)
        alertOnAUPActivation = c.navValue(.alertOnAUPActivation, default: d.alertOnAUPActivation)
        alertOnMilitaryHoursActivation = c.navValue(.alertOnMilitaryHoursActivation, default: d.alertOnMilitaryHoursActivation)
        alertOnNOTAMActivation = c.navValue(.alertOnNOTAMActivation, default: d.alertOnNOTAMActivation)
        alertOnScheduledActivation = c.navValue(.alertOnScheduledActivation, default: d.alertOnScheduledActivation)
        qnhHPa = c.navValue(.qnhHPa, default: d.qnhHPa)
        minimumGroundSpeedForPredictionKt = c.navValue(.minimumGroundSpeedForPredictionKt,
                                                       default: d.minimumGroundSpeedForPredictionKt)
        minimumVerticalSpeedForPredictionFpm = c.navValue(.minimumVerticalSpeedForPredictionFpm,
                                                          default: d.minimumVerticalSpeedForPredictionFpm)
    }
}
