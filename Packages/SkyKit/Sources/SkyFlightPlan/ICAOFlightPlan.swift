import Foundation
import SkyCore

/// An ICAO flight plan in the 2012 format (PANS-ATM Doc 4444, Appendices 2
/// and 3), with typed fields for items 7–19.
///
/// The model stores what the pilot entered; it is deliberately permissive so a
/// SwiftUI form can bind to it directly. Use `ICAOFlightPlanValidator` to get
/// explained errors and warnings, `ATSMessage.filedFlightPlan(_:)` (or
/// `message(format:)`) to produce the `(FPL-…)` text and `parse(_:)` to read
/// one back.
public struct ICAOFlightPlan: Codable, Hashable, Sendable {
    /// Item 8a — flight rules.
    public enum FlightRules: String, Codable, CaseIterable, Sendable, Identifiable {
        case ifr = "I"
        case vfr = "V"
        /// IFR first, then one or more changes of flight rules.
        case ifrThenVFR = "Y"
        /// VFR first, then one or more changes of flight rules.
        case vfrThenIFR = "Z"

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .ifr: "IFR"
            case .vfr: "VFR"
            case .ifrThenVFR: "IFR, then VFR"
            case .vfrThenIFR: "VFR, then IFR"
            }
        }

        /// True when at least part of the flight is VFR.
        public var includesVFR: Bool { self != .ifr }
        /// True when at least part of the flight is IFR.
        public var includesIFR: Bool { self != .vfr }
    }

    /// Item 8b — type of flight.
    public enum FlightType: String, Codable, CaseIterable, Sendable, Identifiable {
        case scheduled = "S"
        case nonScheduled = "N"
        /// General aviation — the normal choice for private VFR flights.
        case generalAviation = "G"
        case military = "M"
        case other = "X"

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .scheduled: "Scheduled air service"
            case .nonScheduled: "Non-scheduled air transport"
            case .generalAviation: "General aviation"
            case .military: "Military"
            case .other: "Other"
            }
        }
    }

    // MARK: Item 7

    /// Aircraft identification, max. 7 letters/digits — for a private flight
    /// the registration without the dash (`OOABC`).
    public var aircraftIdentification: String

    // MARK: Item 8

    public var flightRules: FlightRules
    public var flightType: FlightType

    // MARK: Item 9

    /// Number of aircraft (only transmitted when more than one).
    public var numberOfAircraft: Int
    /// ICAO Doc 8643 type designator (2–4 characters) or `ZZZZ` (then TYP/ in item 18).
    public var aircraftType: String
    public var wakeTurbulenceCategory: WakeTurbulenceCategory

    // MARK: Item 10

    /// Item 10a — COM/NAV/approach equipment: `N`, or `S` and/or other designators (`SDFGY`).
    public var comNavEquipment: String
    /// Item 10b — surveillance equipment: `N`, or designators (`S`, `EB1`, `C`).
    public var surveillanceEquipment: String

    // MARK: Item 13

    /// ICAO location indicator, `ZZZZ` (then DEP/ in item 18) or `AFIL` (filed in the air).
    public var departureAerodrome: String
    /// Estimated off-block time, UTC.
    public var eobt: FPLTimeOfDay

    // MARK: Item 15

    public var cruisingSpeed: FPLCruisingSpeed
    public var cruisingLevel: FPLCruisingLevel
    /// The route, e.g. `DCT KOK DCT` (tokens separated by spaces).
    public var route: String

    // MARK: Item 16

    /// ICAO location indicator or `ZZZZ` (then DEST/ in item 18).
    public var destinationAerodrome: String
    /// Total estimated elapsed time from take-off to arrival over the destination.
    public var totalEET: FPLDuration
    /// Up to two destination alternates (`ZZZZ` allowed, then ALTN/ in item 18).
    public var alternateAerodromes: [String]

    // MARK: Item 18

    /// Other information. Formatted in Doc 4444 order; empty means `0`.
    public var otherInformation: [FPLItem18Entry]

    // MARK: Item 19

    public var supplementary: FPLSupplementaryInformation

    public init(aircraftIdentification: String = "", flightRules: FlightRules = .vfr,
                flightType: FlightType = .generalAviation, numberOfAircraft: Int = 1, aircraftType: String = "",
                wakeTurbulenceCategory: WakeTurbulenceCategory = .light, comNavEquipment: String = "SY",
                surveillanceEquipment: String = "S", departureAerodrome: String = "", eobt: FPLTimeOfDay = .midnight,
                cruisingSpeed: FPLCruisingSpeed = .knots(100), cruisingLevel: FPLCruisingLevel = .vfr,
                route: String = "DCT", destinationAerodrome: String = "", totalEET: FPLDuration = .zero,
                alternateAerodromes: [String] = [], otherInformation: [FPLItem18Entry] = [],
                supplementary: FPLSupplementaryInformation = .init()) {
        self.aircraftIdentification = aircraftIdentification
        self.flightRules = flightRules
        self.flightType = flightType
        self.numberOfAircraft = numberOfAircraft
        self.aircraftType = aircraftType
        self.wakeTurbulenceCategory = wakeTurbulenceCategory
        self.comNavEquipment = comNavEquipment
        self.surveillanceEquipment = surveillanceEquipment
        self.departureAerodrome = departureAerodrome
        self.eobt = eobt
        self.cruisingSpeed = cruisingSpeed
        self.cruisingLevel = cruisingLevel
        self.route = route
        self.destinationAerodrome = destinationAerodrome
        self.totalEET = totalEET
        self.alternateAerodromes = alternateAerodromes
        self.otherInformation = otherInformation
        self.supplementary = supplementary
    }

    // MARK: - Item 18 access

    /// The text of `indicator` (several occurrences joined by a space), or nil.
    public func otherInformation(_ indicator: FPLItem18Indicator) -> String? {
        let texts = otherInformation.filter { $0.indicator == indicator }.map { FPLText.collapse($0.text) }.filter { !$0.isEmpty }
        return texts.isEmpty ? nil : texts.joined(separator: " ")
    }

    /// Replaces every occurrence of `indicator` with `text`; nil or blank removes it.
    /// Entries are kept in Doc 4444 order.
    public mutating func setOtherInformation(_ indicator: FPLItem18Indicator, _ text: String?) {
        otherInformation.removeAll { $0.indicator == indicator }
        if let t = text.map(FPLText.collapse), !t.isEmpty {
            otherInformation.append(FPLItem18Entry(indicator, t))
        }
        otherInformation = FPLItem18Entry.sorted(otherInformation)
    }

    /// Item 18 `DOF/` as a date.
    public var dateOfFlight: FPLDateOfFlight? {
        get { otherInformation(.dof).flatMap { FPLDateOfFlight(text: $0) } }
        set { setOtherInformation(.dof, newValue?.text) }
    }

    /// Item 18 `REG/`.
    public var registration: String? {
        get { otherInformation(.reg) }
        set { setOtherInformation(.reg, newValue.map(FPLText.code)) }
    }

    /// Item 18 `EET/` estimates (malformed elements are skipped).
    public var estimatedElapsedTimes: [FPLEstimatedElapsedTime] {
        get { FPLText.tokens(otherInformation(.eet) ?? "").compactMap(FPLEstimatedElapsedTime.init(text:)) }
        set { setOtherInformation(.eet, newValue.isEmpty ? nil : FPLEstimatedElapsedTime.listText(newValue)) }
    }

    /// Item 18 `RMK/`.
    public var remarks: String? {
        get { otherInformation(.rmk) }
        set { setOtherInformation(.rmk, newValue) }
    }

    /// The departure instant (DOF + EOBT), when DOF/ is present and valid.
    public var departureDate: Date? {
        guard let d = dateOfFlight else { return nil }
        return eobt.date(on: d)
    }

    /// Classified route elements of item 15.
    public var routeElements: [FPLRouteElement] { FPLRouteElement.parse(route) }

    /// Item 9 type is `ZZZZ`.
    public var hasUnlistedAircraftType: Bool { FPLText.code(aircraftType) == "ZZZZ" }

    // MARK: - ICAO field texts

    /// Item 7: `OOABC`.
    public var item7Text: String { FPLText.code(aircraftIdentification) }

    /// Item 8: `VG`.
    public var item8Text: String { flightRules.rawValue + flightType.rawValue }

    /// Item 9: `C172/L` (`2C172/L` for two aircraft).
    public var item9Text: String {
        (numberOfAircraft > 1 ? String(FPLText.clamp(numberOfAircraft, 2, 99)) : "")
            + FPLText.code(aircraftType) + "/" + wakeTurbulenceCategory.rawValue
    }

    /// Item 10: `SDFGY/S`.
    public var item10Text: String { FPLText.code(comNavEquipment) + "/" + FPLText.code(surveillanceEquipment) }

    /// Item 13: `EBAW1000`.
    public var item13Text: String { FPLText.code(departureAerodrome) + eobt.hhmm }

    /// The route normalised for transmission (upper case, single spaces).
    public var normalizedRoute: String { FPLRouteElement.tokens(of: route).joined(separator: " ") }

    /// Item 15: `N0105VFR DCT KOK DCT`.
    public var item15Text: String {
        let r = normalizedRoute
        return cruisingSpeed.text + cruisingLevel.text + (r.isEmpty ? "" : " " + r)
    }

    /// Item 16: `EBKT0035 EBOS`.
    public var item16Text: String {
        let alternates = alternateAerodromes.map(FPLText.code).filter { !$0.isEmpty }
        return ([FPLText.code(destinationAerodrome) + totalEET.hhmm] + alternates).joined(separator: " ")
    }

    /// Item 18: `DOF/261215 REG/OOABC`, or `0`.
    public var item18Text: String { FPLItem18Entry.formatted(otherInformation) }

    /// Item 19: `E/0430 P/2 R/VE A/WHITE BLUE C/DUPONT` (may be empty).
    public var item19Text: String { supplementary.text }

    /// Item 18 `DOF/…` for associated messages (DLA, CHG, CNL, DEP), or `0`.
    var associatedItem18Text: String {
        guard let d = otherInformation(.dof).map(FPLText.code), !d.isEmpty else { return "0" }
        return "DOF/" + d
    }

    // MARK: - Messages

    /// The `(FPL-…)` message text.
    public func message(format: ATSMessageFormat = .aftn, includeSupplementaryInformation: Bool = true) -> String {
        ATSMessage.filedFlightPlan(self, includeSupplementaryInformation: includeSupplementaryInformation).text(format: format)
    }

    /// Validates the plan with default options.
    public func validate(options: ICAOFlightPlanValidator.Options = .init()) -> FPLValidationReport {
        ICAOFlightPlanValidator(options: options).validate(self)
    }

    /// One-line description: `OOABC EBAW–EBKT 1000Z`.
    public var title: String {
        let id = item7Text.isEmpty ? "FPL" : item7Text
        let dep = FPLText.code(departureAerodrome), dest = FPLText.code(destinationAerodrome)
        return "\(id) \(dep.isEmpty ? "????" : dep)–\(dest.isEmpty ? "????" : dest) \(eobt.hhmm)Z"
    }
}
