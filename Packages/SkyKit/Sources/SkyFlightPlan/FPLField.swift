import Foundation

/// A field of the ICAO flight plan form, used to attach validation issues to
/// form rows and to label them.
public enum FPLField: Codable, Hashable, Sendable, CustomStringConvertible {
    case aircraftIdentification
    case flightRules
    case typeOfFlight
    case numberOfAircraft
    case aircraftType
    case wakeTurbulenceCategory
    case comNavEquipment
    case surveillanceEquipment
    case departureAerodrome
    case eobt
    case cruisingSpeed
    case cruisingLevel
    case route
    case destinationAerodrome
    case totalEET
    case alternateAerodromes
    /// An item 18 indicator.
    case otherInformation(FPLItem18Indicator)
    case endurance
    case personsOnBoard
    case emergencyRadio
    case survivalEquipment
    case lifeJackets
    case dinghies
    case aircraftColourAndMarkings
    case supplementaryRemarks
    case pilotInCommand

    /// The ICAO item number (7, 8, 9, 10, 13, 15, 16, 18, 19).
    public var item: Int {
        switch self {
        case .aircraftIdentification: 7
        case .flightRules, .typeOfFlight: 8
        case .numberOfAircraft, .aircraftType, .wakeTurbulenceCategory: 9
        case .comNavEquipment, .surveillanceEquipment: 10
        case .departureAerodrome, .eobt: 13
        case .cruisingSpeed, .cruisingLevel, .route: 15
        case .destinationAerodrome, .totalEET, .alternateAerodromes: 16
        case .otherInformation: 18
        case .endurance, .personsOnBoard, .emergencyRadio, .survivalEquipment, .lifeJackets, .dinghies,
             .aircraftColourAndMarkings, .supplementaryRemarks, .pilotInCommand: 19
        }
    }

    /// Stable string key, e.g. `item7`, `item18.DOF`, `item19.E`.
    public var key: String {
        switch self {
        case .aircraftIdentification: "item7"
        case .flightRules: "item8.rules"
        case .typeOfFlight: "item8.type"
        case .numberOfAircraft: "item9.number"
        case .aircraftType: "item9.type"
        case .wakeTurbulenceCategory: "item9.wake"
        case .comNavEquipment: "item10a"
        case .surveillanceEquipment: "item10b"
        case .departureAerodrome: "item13.aerodrome"
        case .eobt: "item13.eobt"
        case .cruisingSpeed: "item15.speed"
        case .cruisingLevel: "item15.level"
        case .route: "item15.route"
        case .destinationAerodrome: "item16.aerodrome"
        case .totalEET: "item16.eet"
        case .alternateAerodromes: "item16.alternates"
        case .otherInformation(let i): "item18.\(i.rawValue)"
        case .endurance: "item19.E"
        case .personsOnBoard: "item19.P"
        case .emergencyRadio: "item19.R"
        case .survivalEquipment: "item19.S"
        case .lifeJackets: "item19.J"
        case .dinghies: "item19.D"
        case .aircraftColourAndMarkings: "item19.A"
        case .supplementaryRemarks: "item19.N"
        case .pilotInCommand: "item19.C"
        }
    }

    /// Form label.
    public var label: String {
        switch self {
        case .aircraftIdentification: "Aircraft identification"
        case .flightRules: "Flight rules"
        case .typeOfFlight: "Type of flight"
        case .numberOfAircraft: "Number of aircraft"
        case .aircraftType: "Type of aircraft"
        case .wakeTurbulenceCategory: "Wake turbulence category"
        case .comNavEquipment: "COM/NAV equipment (10a)"
        case .surveillanceEquipment: "Surveillance equipment (10b)"
        case .departureAerodrome: "Departure aerodrome"
        case .eobt: "EOBT (UTC)"
        case .cruisingSpeed: "Cruising speed"
        case .cruisingLevel: "Level"
        case .route: "Route"
        case .destinationAerodrome: "Destination aerodrome"
        case .totalEET: "Total EET"
        case .alternateAerodromes: "Alternate aerodromes"
        case .otherInformation(let i): "\(i.rawValue)/ — \(i.title)"
        case .endurance: "Endurance (E/)"
        case .personsOnBoard: "Persons on board (P/)"
        case .emergencyRadio: "Emergency radio (R/)"
        case .survivalEquipment: "Survival equipment (S/)"
        case .lifeJackets: "Life jackets (J/)"
        case .dinghies: "Dinghies (D/)"
        case .aircraftColourAndMarkings: "Aircraft colour and markings (A/)"
        case .supplementaryRemarks: "Remarks (N/)"
        case .pilotInCommand: "Pilot in command (C/)"
        }
    }

    /// One-sentence help for the form.
    public var help: String {
        switch self {
        case .aircraftIdentification: "Max. 7 letters/digits. For a private flight: the registration without the dash (OO-ABC → OOABC)."
        case .flightRules: "V = VFR, I = IFR, Y = IFR then VFR, Z = VFR then IFR (mark the change point in the route)."
        case .typeOfFlight: "G = general aviation for private and club flights."
        case .numberOfAircraft: "Only for formation flights; transmitted when more than 1."
        case .aircraftType: "ICAO Doc 8643 designator (C172, P28A, DR40 …) or ZZZZ with TYP/ in item 18."
        case .wakeTurbulenceCategory: "L light (MTOM ≤ 7 000 kg), M medium, H heavy, J super."
        case .comNavEquipment: "N, or S (VHF RTF, VOR, ILS) plus other designators, e.g. SDFGY. Y = 8.33 kHz radio."
        case .surveillanceEquipment: "N, or the transponder/ADS-B designators, e.g. S (Mode S) or EB1."
        case .departureAerodrome: "ICAO location indicator, or ZZZZ with DEP/ in item 18."
        case .eobt: "Estimated off-block time in UTC (HHMM)."
        case .cruisingSpeed: "True airspeed: N0105 (kt), K0190 (km/h)."
        case .cruisingLevel: "VFR, A025 (2 500 ft altitude) or F055 (flight level)."
        case .route: "DCT and significant points: navaids, coordinates (5054N00429E), POINT/N0105A035 for changes."
        case .destinationAerodrome: "ICAO location indicator, or ZZZZ with DEST/ in item 18."
        case .totalEET: "Estimated elapsed time from take-off to the destination (HHMM)."
        case .alternateAerodromes: "Up to two; ZZZZ with ALTN/ in item 18."
        case .otherInformation(let i): "Item 18 \(i.rawValue)/ — \(i.title)."
        case .endurance: "Fuel endurance in hours and minutes (HHMM)."
        case .personsOnBoard: "Total persons on board, or TBN if not yet known."
        case .emergencyRadio: "U = UHF 243.0 MHz, V = VHF 121.5 MHz, E = ELT."
        case .survivalEquipment: "P polar, D desert, M maritime, J jungle."
        case .lifeJackets: "L lights, F fluorescein, U UHF radio, V VHF radio."
        case .dinghies: "Number, total capacity, covered (C) and colour."
        case .aircraftColourAndMarkings: "Colour and significant markings — used by search and rescue."
        case .supplementaryRemarks: "Other information useful for search and rescue."
        case .pilotInCommand: "Name of the pilot in command."
        }
    }

    public var description: String { key }
}
