import Foundation
import SkyCore

/// A problem found in a flight plan, with the field it concerns and an
/// explanation the pilot can act on.
public struct FPLValidationIssue: Hashable, Sendable, Identifiable {
    public enum Severity: Int, Codable, Comparable, CaseIterable, Sendable {
        /// Advice; the plan can be filed as is.
        case info = 0
        /// Probably wrong or likely to be queried by the ARO.
        case warning = 1
        /// The message is invalid or incomplete and should not be filed.
        case error = 2

        public var title: String {
            switch self { case .info: "Info"; case .warning: "Warning"; case .error: "Error" }
        }

        public static func < (lhs: Severity, rhs: Severity) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Stable identifiers of the checks (useful for tests and localisation).
    public enum Code: String, Codable, CaseIterable, Sendable {
        // Item 7
        case identificationMissing, identificationTooLong, identificationInvalidCharacters
        // Item 8
        case flightRulesChangeMissing, flightRulesChangeUnexpected
        // Item 9
        case numberOfAircraftInvalid, aircraftTypeMissing, aircraftTypeInvalid, aircraftTypeZZZZWithoutTYP, typWithoutZZZZ
        // Item 10a
        case comNavMissing, comNavInvalidDesignator, comNavNoneCombined, comNavDuplicate, comNavRedundantWithStandard,
             comNavNoVHF, comNavNo833, comNavRWithoutPBN, comNavZWithoutDetails, equipmentDetailsWithoutZ, comNavIFROnly
        // PBN
        case pbnWithoutR, pbnInvalidDescriptor, pbnTooManyDescriptors, pbnSensorMismatch, pbnOnVFR
        // Item 10b
        case surveillanceMissing, surveillanceInvalidDesignator, surveillanceNoneCombined, surveillanceMultipleTransponders,
             surveillanceTooLong, surveillanceDuplicate, surveillanceNone
        // Item 13
        case departureMissing, departureInvalid, departureZZZZWithoutDEP, departureAFILWithoutDEP, depWithoutZZZZ, eobtInvalid
        // Item 15
        case speedInvalid, speedHighForVFR, levelInvalid, levelVFRForIFR, levelAboveVFRLimit, levelVFRNotSemicircular,
             routeMissing, routeInvalidToken, routeConsecutiveDCT, routeATSRouteOnVFR, routeTruncationNotLast,
             routeBearingInvalid, routeCruiseClimbOnVFR
        // Item 16
        case destinationMissing, destinationInvalid, destinationZZZZWithoutDEST, destWithoutZZZZ, totalEETZero,
             totalEETTooLong, tooManyAlternates, alternateInvalid, alternateZZZZWithoutALTN, altnWithoutZZZZ,
             alternateSameAsDestination
        // Item 18
        case item18DuplicateIndicator, item18EmptyValue, item18NonStandardIndicator, item18TextWillChange,
             dofMissing, dofInvalid, dofInPast, dofFarAhead, eetInvalid, eetExceedsTotal, regInvalid, regDiffersFromIdentification,
             selInvalid, aircraftAddressInvalid, stsUnknown, perInvalid, ifrOnlyIndicatorOnVFR, dleInvalid
        // Item 19
        case enduranceMissing, enduranceLessThanEET, enduranceBelowReserve, personsMissing, personsInvalid,
             pilotMissing, colourMissing, dinghiesInvalid, item19TextWillChange
    }

    public var severity: Severity
    public var code: Code
    public var field: FPLField
    /// Short statement of the problem.
    public var message: String
    /// Why it matters and how to fix it.
    public var explanation: String

    public init(severity: Severity, code: Code, field: FPLField, message: String, explanation: String) {
        self.severity = severity
        self.code = code
        self.field = field
        self.message = message
        self.explanation = explanation
    }

    public var id: String { "\(code.rawValue)|\(field.key)|\(message)" }
}

/// The result of validating a flight plan.
public struct FPLValidationReport: Hashable, Sendable {
    /// All issues, most severe first, then by item number.
    public var issues: [FPLValidationIssue]

    public init(issues: [FPLValidationIssue]) { self.issues = issues }

    public var errors: [FPLValidationIssue] { issues.filter { $0.severity == .error } }
    public var warnings: [FPLValidationIssue] { issues.filter { $0.severity == .warning } }
    public var infos: [FPLValidationIssue] { issues.filter { $0.severity == .info } }
    public var hasErrors: Bool { issues.contains { $0.severity == .error } }
    /// No errors (warnings may remain — the pilot should review them).
    public var isFileable: Bool { !hasErrors }

    /// Issues for one form field.
    public func issues(for field: FPLField) -> [FPLValidationIssue] { issues.filter { $0.field == field } }
    /// Issues for one ICAO item number.
    public func issues(forItem item: Int) -> [FPLValidationIssue] { issues.filter { $0.field.item == item } }
    public func contains(_ code: FPLValidationIssue.Code) -> Bool { issues.contains { $0.code == code } }
    public func issue(_ code: FPLValidationIssue.Code) -> FPLValidationIssue? { issues.first { $0.code == code } }
}

/// Checks an `ICAOFlightPlan` against the Doc 4444 (2012) format rules and
/// common-sense VFR planning checks.
///
/// Regulatory checks are deliberately phrased as advice: national rules
/// (published in AIP Belgium ENR 1.10 and the AIPs of other States) take
/// precedence over anything this validator says.
public struct ICAOFlightPlanValidator: Sendable {
    public struct Options: Codable, Hashable, Sendable {
        /// "Now", for the DOF plausibility checks. nil skips them.
        public var referenceDate: Date?
        /// Minimum fuel reserve beyond the total EET before a warning (30 min ≈
        /// the EASA day-VFR final reserve; 45 min is the usual night value).
        public var minimumReserveMinutes: Int
        /// Warn when P/ is missing.
        public var requirePersonsOnBoard: Bool
        /// Warn when DOF is further ahead than this many days.
        public var maximumDaysInAdvance: Int

        public init(referenceDate: Date? = nil, minimumReserveMinutes: Int = 30, requirePersonsOnBoard: Bool = true,
                    maximumDaysInAdvance: Int = 5) {
            self.referenceDate = referenceDate
            self.minimumReserveMinutes = minimumReserveMinutes
            self.requirePersonsOnBoard = requirePersonsOnBoard
            self.maximumDaysInAdvance = maximumDaysInAdvance
        }
    }

    public var options: Options

    public init(options: Options = .init()) { self.options = options }

    /// STS/ values defined in Doc 4444 (2012).
    public static let specialHandlingValues: Set<String> = [
        "ALTRV", "ATFMX", "FFR", "FLTCK", "HAZMAT", "HEAD", "HOSP", "HUM", "MARSA", "MEDEVAC", "NONRVSM", "SAR", "STATE",
    ]

    public func validate(_ plan: ICAOFlightPlan) -> FPLValidationReport {
        var c = Collector()
        checkIdentification(plan, &c)
        checkAircraft(plan, &c)
        checkEquipment(plan, &c)
        checkDeparture(plan, &c)
        checkSpeedLevelRoute(plan, &c)
        checkDestination(plan, &c)
        checkItem18(plan, &c)
        checkItem19(plan, &c)
        let sorted = c.issues.enumerated().sorted { a, b in
            if a.element.severity != b.element.severity { return a.element.severity > b.element.severity }
            if a.element.field.item != b.element.field.item { return a.element.field.item < b.element.field.item }
            return a.offset < b.offset
        }.map(\.element)
        return FPLValidationReport(issues: sorted)
    }

    struct Collector {
        var issues: [FPLValidationIssue] = []
        mutating func add(_ s: FPLValidationIssue.Severity, _ code: FPLValidationIssue.Code, _ field: FPLField,
                          _ message: String, _ explanation: String) {
            issues.append(FPLValidationIssue(severity: s, code: code, field: field, message: message, explanation: explanation))
        }
    }

    // MARK: - Item 7

    private func checkIdentification(_ p: ICAOFlightPlan, _ c: inout Collector) {
        let raw = p.aircraftIdentification.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if raw.isEmpty {
            c.add(.error, .identificationMissing, .aircraftIdentification, "Aircraft identification is missing.",
                  "Item 7 is mandatory. For a private flight use the registration without the dash, e.g. OOABC.")
            return
        }
        if !FPLText.allAlphanumeric(raw) {
            c.add(.error, .identificationInvalidCharacters, .aircraftIdentification,
                  "Aircraft identification \"\(raw)\" contains characters other than letters and digits.",
                  "Item 7 may only contain A–Z and 0–9. Remove dashes and spaces: OO-ABC is filed as OOABC.")
        }
        if raw.count > 7 {
            c.add(.error, .identificationTooLong, .aircraftIdentification,
                  "Aircraft identification has \(raw.count) characters (max. 7).", "Item 7 is limited to 7 characters.")
        }
    }

    // MARK: - Items 8 & 9

    private func checkAircraft(_ p: ICAOFlightPlan, _ c: inout Collector) {
        if !(1...99).contains(p.numberOfAircraft) {
            c.add(.error, .numberOfAircraftInvalid, .numberOfAircraft, "Number of aircraft must be 1–99.",
                  "Item 9 carries the number of aircraft only for formation flights (2–99).")
        }
        let type = FPLText.code(p.aircraftType)
        let rawType = p.aircraftType.trimmingCharacters(in: .whitespaces).uppercased()
        if rawType.isEmpty {
            c.add(.error, .aircraftTypeMissing, .aircraftType, "Aircraft type is missing.",
                  "Enter the ICAO Doc 8643 type designator (e.g. C172, P28A, DR40) or ZZZZ with TYP/ in item 18.")
        } else if type != rawType || !(2...4).contains(type.count) || !(type.first.map(FPLText.isLetter) ?? false) {
            c.add(.error, .aircraftTypeInvalid, .aircraftType, "\"\(rawType)\" is not a valid type designator.",
                  "Type designators have 2–4 characters starting with a letter (C172, P28A, DR40). Use ZZZZ and TYP/ when the type has no designator.")
        }
        let hasTYP = p.otherInformation(.typ) != nil
        if type == "ZZZZ", !hasTYP {
            c.add(.error, .aircraftTypeZZZZWithoutTYP, .otherInformation(.typ), "Type ZZZZ requires TYP/ in item 18.",
                  "When item 9 is ZZZZ, give the aircraft type in item 18 as TYP/ followed by the type, e.g. TYP/SAVANNAH.")
        } else if type != "ZZZZ", hasTYP {
            c.add(.warning, .typWithoutZZZZ, .otherInformation(.typ), "TYP/ is only used when the type is ZZZZ.",
                  "Remove TYP/ or set item 9 to ZZZZ.")
        }
    }

    // MARK: - Item 10

    private static let validComNav: Set<String> = Set(FPLEquipmentCodes.comNavDescriptions.keys)
    private static let validSurveillance: Set<String> = Set(FPLEquipmentCodes.surveillanceDescriptions.keys)
    private static let validPBN: Set<String> = Set(FPLEquipmentCodes.pbnDescriptions.keys)

    private func checkEquipment(_ p: ICAOFlightPlan, _ c: inout Collector) {
        let vfrOnly = p.flightRules == .vfr
        // 10a
        let codes = FPLEquipmentCodes.splitComNav(p.comNavEquipment)
        let rawA = p.comNavEquipment.trimmingCharacters(in: .whitespaces).uppercased()
        if codes.isEmpty {
            c.add(.error, .comNavMissing, .comNavEquipment, "COM/NAV equipment (item 10a) is missing.",
                  "Enter N if no equipment is carried, otherwise S and/or the designators that apply (e.g. SDFGY).")
        } else {
            let invalid = codes.filter { !Self.validComNav.contains($0) }
            if !invalid.isEmpty || FPLText.code(rawA) != rawA.replacingOccurrences(of: " ", with: "") {
                c.add(.error, .comNavInvalidDesignator, .comNavEquipment,
                      "Unknown item 10a designator(s): \(invalid.isEmpty ? rawA : invalid.joined(separator: ", ")).",
                      "Valid designators are N, S, A, B, C, D, E1–E3, F, G, H, I, J1–J7, K, L, M1–M3, O, P1–P9, R, T, U, V, W, X, Y, Z.")
            }
            if codes.contains("N"), codes.count > 1 {
                c.add(.error, .comNavNoneCombined, .comNavEquipment, "N cannot be combined with other designators.",
                      "N means no COM/NAV/approach equipment is carried or it is unserviceable.")
            }
            if Set(codes).count != codes.count {
                c.add(.warning, .comNavDuplicate, .comNavEquipment, "A designator appears more than once in item 10a.",
                      "List each designator once.")
            }
            let set = Set(codes)
            if set.contains("S"), !set.isDisjoint(with: ["V", "O", "L"]) {
                c.add(.info, .comNavRedundantWithStandard, .comNavEquipment, "S already includes V, O and L.",
                      "S stands for standard equipment: VHF RTF (V), VOR (O) and ILS (L). Listing them again is redundant.")
            }
            if !set.contains("N"), !set.contains("S"), !set.contains("V") {
                c.add(.warning, .comNavNoVHF, .comNavEquipment, "No VHF radio (S or V) is declared.",
                      "Most VFR flights need two-way VHF communication (controlled airspace, RMZ, cross-border flights). Add S or V if a VHF radio is carried.")
            }
            if (set.contains("S") || set.contains("V")), !set.contains("Y") {
                c.add(.info, .comNavNo833, .comNavEquipment, "8.33 kHz capability (Y) is not declared.",
                      "8.33 kHz channel spacing radios are required in most European airspace. Add Y if your radio is 8.33 kHz capable.")
            }
            let pbn = p.otherInformation(.pbn)
            if set.contains("R"), pbn == nil {
                c.add(.error, .comNavRWithoutPBN, .otherInformation(.pbn), "R in item 10a requires PBN/ in item 18.",
                      "R means PBN approved; the PBN levels must be specified with PBN/ (e.g. PBN/B2D2). Remove R if not applicable.")
            }
            if set.contains("Z"), p.otherInformation(.com) == nil, p.otherInformation(.nav) == nil, p.otherInformation(.dat) == nil {
                c.add(.error, .comNavZWithoutDetails, .comNavEquipment, "Z requires COM/, NAV/ or DAT/ in item 18.",
                      "Z means other equipment is carried; describe it in item 18 with COM/, NAV/ and/or DAT/.")
            }
            if !set.contains("Z"), [FPLItem18Indicator.com, .nav, .dat].contains(where: { p.otherInformation($0) != nil }) {
                c.add(.warning, .equipmentDetailsWithoutZ, .comNavEquipment, "COM/, NAV/ or DAT/ is given but Z is not in item 10a.",
                      "Add Z to item 10a when describing other equipment in item 18.")
            }
            if vfrOnly, set.contains("W") {
                c.add(.info, .comNavIFROnly, .comNavEquipment, "W (RVSM approval) is irrelevant for a VFR flight.",
                      "RVSM applies between FL290 and FL410 to IFR flights only.")
            }
            checkPBN(p, set, pbn, vfrOnly, &c)
        }

        // 10b
        let rawB = p.surveillanceEquipment.trimmingCharacters(in: .whitespaces).uppercased()
        let sur = FPLEquipmentCodes.splitSurveillance(p.surveillanceEquipment)
        if sur.isEmpty {
            c.add(.error, .surveillanceMissing, .surveillanceEquipment, "Surveillance equipment (item 10b) is missing.",
                  "Enter N if no transponder is carried, otherwise the transponder/ADS-B designators (e.g. S or EB1).")
            return
        }
        let invalidB = sur.filter { !Self.validSurveillance.contains($0) }
        if !invalidB.isEmpty || FPLText.code(rawB) != rawB.replacingOccurrences(of: " ", with: "") {
            c.add(.error, .surveillanceInvalidDesignator, .surveillanceEquipment,
                  "Unknown item 10b designator(s): \(invalidB.isEmpty ? rawB : invalidB.joined(separator: ", ")).",
                  "Valid designators are N, A, C, E, H, I, L, P, S, X, B1, B2, U1, U2, V1, V2, D1, G1.")
        }
        if sur.contains("N"), sur.count > 1 {
            c.add(.error, .surveillanceNoneCombined, .surveillanceEquipment, "N cannot be combined with other designators.",
                  "N means no surveillance equipment is carried or it is unserviceable.")
        }
        if sur == ["N"] {
            c.add(.info, .surveillanceNone, .surveillanceEquipment, "No transponder declared.",
                  "Transponder mandatory zones (TMZ) and most controlled airspace require a transponder.")
        }
        if Set(sur).count != sur.count {
            c.add(.warning, .surveillanceDuplicate, .surveillanceEquipment, "A designator appears more than once in item 10b.",
                  "List each designator once.")
        }
        if sur.filter({ FPLEquipmentCodes.transponderDesignators.contains($0) }).count > 1 {
            c.add(.warning, .surveillanceMultipleTransponders, .surveillanceEquipment,
                  "More than one transponder designator (A, C, E, H, I, L, P, S, X).",
                  "File only the one designator that describes the transponder's highest capability, e.g. S for Mode S with altitude and identification.")
        }
        if FPLText.code(rawB).count > 20 {
            c.add(.error, .surveillanceTooLong, .surveillanceEquipment, "Item 10b exceeds 20 characters.",
                  "Doc 4444 limits item 10b to 20 characters.")
        }
    }

    private func checkPBN(_ p: ICAOFlightPlan, _ comNav: Set<String>, _ pbn: String?, _ vfrOnly: Bool, _ c: inout Collector) {
        guard let pbn else { return }
        if !comNav.contains("R") {
            c.add(.error, .pbnWithoutR, .otherInformation(.pbn), "PBN/ requires R in item 10a.",
                  "Add R (PBN approved) to item 10a, or remove PBN/.")
        }
        if vfrOnly {
            c.add(.info, .pbnOnVFR, .otherInformation(.pbn), "PBN/ is only relevant to IFR flights.",
                  "PBN capabilities are used by ATC for IFR routes and procedures; it does no harm on a VFR plan.")
        }
        let descriptors = FPLEquipmentCodes.splitPBN(pbn)
        let invalid = descriptors.filter { !Self.validPBN.contains($0) }
        if !invalid.isEmpty {
            c.add(.error, .pbnInvalidDescriptor, .otherInformation(.pbn), "Unknown PBN descriptor(s): \(invalid.joined(separator: ", ")).",
                  "Valid descriptors: A1, B1–B6, C1–C4, D1–D4, L1, O1–O4, S1, S2, T1, T2 (written without spaces).")
        }
        if descriptors.count > 8 {
            c.add(.error, .pbnTooManyDescriptors, .otherInformation(.pbn), "PBN/ has \(descriptors.count) descriptors (max. 8).",
                  "Doc 4444 allows at most 8 PBN descriptors (16 characters).")
        }
        // Sensor consistency as applied by Eurocontrol IFPS (warning only).
        let s = comNav.contains("S")
        var missing: [String] = []
        func need(_ letter: String, _ codes: [String]) {
            let present = letter == "O" ? (comNav.contains("O") || s) : comNav.contains(letter)
            if !present, descriptors.contains(where: codes.contains) { missing.append(letter) }
        }
        need("G", ["B2", "C2", "D2", "O2", "S1", "S2"])
        need("D", ["B3", "B4", "C3", "C4", "D3", "D4", "O3", "O4"])
        need("O", ["B4"])
        need("I", ["B5", "C4", "D4", "O4"])
        need("C", ["B6"])
        if !missing.isEmpty {
            c.add(.warning, .pbnSensorMismatch, .otherInformation(.pbn),
                  "PBN/ implies equipment not declared in item 10a: \(missing.joined(separator: ", ")).",
                  "GNSS-based descriptors need G, DME-based need D, VOR/DME needs O (or S), IRU/INS-based need I, LORAN needs C. Eurocontrol IFPS checks this consistency.")
        }
    }

    // MARK: - Item 13

    private func checkDeparture(_ p: ICAOFlightPlan, _ c: inout Collector) {
        let dep = p.departureAerodrome.trimmingCharacters(in: .whitespaces).uppercased()
        let hasDEP = p.otherInformation(.dep) != nil
        if dep.isEmpty {
            c.add(.error, .departureMissing, .departureAerodrome, "Departure aerodrome is missing.",
                  "Enter the ICAO location indicator (e.g. EBAW) or ZZZZ with DEP/ in item 18.")
        } else if !FPLText.isLocationIndicator(dep) {
            c.add(.error, .departureInvalid, .departureAerodrome, "\"\(dep)\" is not a four-letter location indicator.",
                  "Use the ICAO location indicator, or ZZZZ with the name and position in DEP/.")
        } else if dep == "ZZZZ", !hasDEP {
            c.add(.error, .departureZZZZWithoutDEP, .otherInformation(.dep), "ZZZZ departure requires DEP/ in item 18.",
                  "Give the name and position of the departure aerodrome, e.g. DEP/BRASSCHAAT 5119N00431E.")
        } else if dep == "AFIL", !hasDEP {
            c.add(.error, .departureAFILWithoutDEP, .otherInformation(.dep), "AFIL requires DEP/ in item 18.",
                  "AFIL means the plan is filed in the air; DEP/ names the ATS unit from which supplementary data can be obtained.")
        } else if dep != "ZZZZ", dep != "AFIL", hasDEP {
            c.add(.warning, .depWithoutZZZZ, .otherInformation(.dep), "DEP/ is only used with ZZZZ or AFIL in item 13.",
                  "Remove DEP/ or set the departure aerodrome to ZZZZ.")
        }
        if !p.eobt.isValid {
            c.add(.error, .eobtInvalid, .eobt, "EOBT \(p.eobt.hhmm) is not a valid time (0000–2359).",
                  "The estimated off-block time is in UTC, hours 00–23 and minutes 00–59.")
        }
    }

    // MARK: - Item 15

    private func checkSpeedLevelRoute(_ p: ICAOFlightPlan, _ c: inout Collector) {
        if !p.cruisingSpeed.isWithinFieldRange {
            c.add(.error, .speedInvalid, .cruisingSpeed, "Cruising speed \(p.cruisingSpeed.text) is not valid.",
                  "Give the true airspeed as N followed by 4 digits (knots), K + 4 digits (km/h) or M + 3 digits (Mach).")
        } else if p.flightRules == .vfr, let kt = p.cruisingSpeed.knotsEquivalent, kt > 250 {
            c.add(.info, .speedHighForVFR, .cruisingSpeed, "Cruising speed above 250 kt for a VFR flight.",
                  "SERA limits VFR flights to 250 kt IAS below FL100 in most airspace classes. Check the value.")
        }
        checkLevel(p.cruisingLevel, rules: p.flightRules, field: .cruisingLevel, &c)

        let elements = p.routeElements
        if elements.isEmpty {
            c.add(.error, .routeMissing, .route, "The route is empty.",
                  "Item 15 needs at least DCT. For VFR, list the significant points separated by DCT.")
            return
        }
        for e in elements {
            switch e {
            case .unrecognized(let t):
                c.add(.error, .routeInvalidToken, .route, "Route element \"\(t)\" is not valid item 15 syntax.",
                      "Use DCT, navaid or point designators (2–5 letters), coordinates such as 5054N00429E or 50N004E, or POINT/N0105A035 for a change of speed and level.")
            case .pointWithSpeedAndLevel(let pt, let s, let l):
                if !s.isWithinFieldRange {
                    c.add(.error, .speedInvalid, .route, "Speed \(s.text) at \(pt.text) is not valid.", "Check the change of speed/level element.")
                }
                checkLevel(l, rules: p.flightRules, field: .route, &c, context: " at \(pt.text)")
                checkBearing(pt, &c)
            case .point(let pt):
                checkBearing(pt, &c)
            case .atsRoute(let r) where p.flightRules == .vfr:
                c.add(.warning, .routeATSRouteOnVFR, .route, "\"\(r)\" looks like an ATS route, SID or STAR.",
                      "Airways and instrument procedures are IFR. A VFR route is described with DCT and significant points.")
            case .cruiseClimb where p.flightRules == .vfr:
                c.add(.warning, .routeCruiseClimbOnVFR, .route, "Cruise climb is not used for VFR flights.", "Remove the C/ element.")
            default:
                break
            }
        }
        for (a, b) in zip(elements, elements.dropFirst()) where a == .direct && b == .direct {
            c.add(.error, .routeConsecutiveDCT, .route, "DCT appears twice in a row.", "Put a significant point between two DCT elements.")
            break
        }
        if let i = elements.firstIndex(of: .truncation), i != elements.count - 1 {
            c.add(.error, .routeTruncationNotLast, .route, "T (truncation) must be the last route element.", "Remove the elements after T.")
        }
        let hasVFR = elements.contains(.changeToVFR), hasIFR = elements.contains(.changeToIFR)
        switch p.flightRules {
        case .ifrThenVFR where !hasVFR:
            c.add(.error, .flightRulesChangeMissing, .flightRules, "Flight rules Y need a VFR change point in the route.",
                  "Insert VFR after the point where the flight changes from IFR to VFR, e.g. … KOK VFR DCT ….")
        case .vfrThenIFR where !hasIFR:
            c.add(.error, .flightRulesChangeMissing, .flightRules, "Flight rules Z need an IFR change point in the route.",
                  "Insert IFR after the point where the flight changes from VFR to IFR, e.g. … HUL/N0105F070 IFR ….")
        case .vfr where hasIFR:
            c.add(.error, .flightRulesChangeUnexpected, .flightRules, "The route changes to IFR but item 8 is V.",
                  "Use flight rules Z (VFR first, then IFR), or remove IFR from the route.")
        case .ifr where hasVFR:
            c.add(.error, .flightRulesChangeUnexpected, .flightRules, "The route changes to VFR but item 8 is I.",
                  "Use flight rules Y (IFR first, then VFR), or remove VFR from the route.")
        default:
            break
        }
    }

    private func checkBearing(_ pt: FPLSignificantPoint, _ c: inout Collector) {
        if case .bearingDistance(let ref, let b, _) = pt, !(0...360).contains(b) {
            c.add(.error, .routeBearingInvalid, .route, "Bearing \(b) from \(ref) is not 000–360.",
                  "A bearing/distance point is the designator, 3 digits of magnetic bearing and 3 digits of distance in NM (e.g. KOK090020).")
        }
    }

    private func checkLevel(_ level: FPLCruisingLevel, rules: ICAOFlightPlan.FlightRules, field: FPLField,
                            _ c: inout Collector, context: String = "") {
        if !level.isWithinFieldRange {
            c.add(.error, .levelInvalid, field, "Level \(level.text)\(context) is not valid.",
                  "Use VFR, A + 3 digits (hundreds of feet), F + 3 digits (flight level), S + 4 or M + 4 digits (tens of metres).")
            return
        }
        if level == .vfr, rules == .ifr || rules == .ifrThenVFR, field == .cruisingLevel {
            c.add(.error, .levelVFRForIFR, field, "VFR is not a valid initial level for an IFR flight.",
                  "The initial level must be an IFR cruising level when the flight starts under IFR (rules I or Y).")
        }
        guard rules == .vfr, let ft = level.approximateAltitudeFt else { return }
        if ft > 19_500 {
            c.add(.error, .levelAboveVFRLimit, field, "Level \(level.text)\(context) is above FL195.",
                  "SERA generally does not permit VFR flight above FL195 (exceptions require specific authorisation).")
        } else if case .flightLevel(let fl) = level, fl % 10 != 5 {
            c.add(.info, .levelVFRNotSemicircular, field, "FL\(FPLText.pad(fl, 3))\(context) is not a VFR cruising level.",
                  "Above 3 000 ft AGL VFR cruising levels follow the semicircular rule and end in 5 (FL035, FL045, FL055 …). Check the level against your magnetic track.")
        }
    }

    // MARK: - Item 16

    private func checkDestination(_ p: ICAOFlightPlan, _ c: inout Collector) {
        let dest = p.destinationAerodrome.trimmingCharacters(in: .whitespaces).uppercased()
        let hasDEST = p.otherInformation(.dest) != nil
        if dest.isEmpty {
            c.add(.error, .destinationMissing, .destinationAerodrome, "Destination aerodrome is missing.",
                  "Enter the ICAO location indicator (e.g. EBKT) or ZZZZ with DEST/ in item 18.")
        } else if !FPLText.isLocationIndicator(dest) {
            c.add(.error, .destinationInvalid, .destinationAerodrome, "\"\(dest)\" is not a four-letter location indicator.",
                  "Use the ICAO location indicator, or ZZZZ with the name and position in DEST/.")
        } else if dest == "ZZZZ", !hasDEST {
            c.add(.error, .destinationZZZZWithoutDEST, .otherInformation(.dest), "ZZZZ destination requires DEST/ in item 18.",
                  "Give the name and position of the destination, e.g. DEST/MOORSELE 5053N00309E.")
        } else if dest != "ZZZZ", hasDEST {
            c.add(.warning, .destWithoutZZZZ, .otherInformation(.dest), "DEST/ is only used with ZZZZ in item 16.",
                  "Remove DEST/ or set the destination to ZZZZ.")
        }
        if p.totalEET.totalMinutes <= 0 {
            c.add(.warning, .totalEETZero, .totalEET, "Total EET is zero.", "Enter the estimated flight time from take-off to the destination.")
        } else if !p.totalEET.isRepresentable {
            c.add(.error, .totalEETTooLong, .totalEET, "Total EET exceeds 99:59.", "The EET field holds at most 4 digits (HHMM).")
        }
        let alternates = p.alternateAerodromes.map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
        if alternates.count > 2 {
            c.add(.error, .tooManyAlternates, .alternateAerodromes, "\(alternates.count) alternates given (max. 2).",
                  "Item 16 takes at most two alternate aerodromes; further alternates can be given in RMK/.")
        }
        for alt in alternates where !FPLText.isLocationIndicator(alt) {
            c.add(.error, .alternateInvalid, .alternateAerodromes, "Alternate \"\(alt)\" is not a four-letter location indicator.",
                  "Use the ICAO location indicator, or ZZZZ with ALTN/.")
        }
        let hasALTN = p.otherInformation(.altn) != nil
        if alternates.contains("ZZZZ"), !hasALTN {
            c.add(.error, .alternateZZZZWithoutALTN, .otherInformation(.altn), "ZZZZ alternate requires ALTN/ in item 18.",
                  "Give the name and position of the alternate in ALTN/.")
        } else if !alternates.contains("ZZZZ"), hasALTN {
            c.add(.warning, .altnWithoutZZZZ, .otherInformation(.altn), "ALTN/ is only used with a ZZZZ alternate.",
                  "Remove ALTN/ or enter the alternate as ZZZZ.")
        }
        if !dest.isEmpty, dest != "ZZZZ", alternates.contains(dest) {
            c.add(.warning, .alternateSameAsDestination, .alternateAerodromes, "The alternate is the destination itself.",
                  "An alternate should be a different aerodrome you can divert to.")
        }
    }

    // MARK: - Item 18

    private func checkItem18(_ p: ICAOFlightPlan, _ c: inout Collector) {
        var seen: Set<FPLItem18Indicator> = []
        var reported: Set<FPLItem18Indicator> = []
        for e in p.otherInformation {
            let field = FPLField.otherInformation(e.indicator)
            if seen.contains(e.indicator), !reported.contains(e.indicator) {
                reported.insert(e.indicator)
                c.add(.warning, .item18DuplicateIndicator, field, "\(e.indicator.rawValue)/ appears more than once.",
                      "Many systems keep only one occurrence of an indicator. Merge the texts into a single \(e.indicator.rawValue)/.")
            }
            seen.insert(e.indicator)
            if FPLText.collapse(e.text).isEmpty {
                c.add(.error, .item18EmptyValue, field, "\(e.indicator.rawValue)/ has no text.", "Enter a value or remove the indicator.")
            } else if !FPLText.isCleanFreeText(e.text) {
                c.add(.warning, .item18TextWillChange, field, "\(e.indicator.rawValue)/ contains characters that cannot be transmitted.",
                      "Hyphens, parentheses, oblique strokes and accented letters are not allowed in ATS messages. It will be sent as: \(FPLText.freeText(e.text)).")
            }
            if !e.indicator.isRecognised {
                c.add(.info, .item18NonStandardIndicator, field, "\(e.indicator.rawValue)/ is not a standard indicator.",
                      "Doc 4444 indicators are STS, PBN, NAV, COM, DAT, SUR, DEP, DEST, DOF, REG, EET, SEL, TYP, CODE, DLE, OPR, ORGN, PER, ALTN, RALT, TALT, RIF and RMK.")
            }
            if p.flightRules == .vfr, FPLItem18Indicator.ifrOnlyIndicators.contains(e.indicator) {
                c.add(.warning, .ifrOnlyIndicatorOnVFR, field, "\(e.indicator.rawValue)/ is only used for IFR flights.",
                      "PER/, RALT/, TALT/ and RIF/ concern IFR procedures and alternates. Remove it from a VFR plan.")
            }
        }
        checkDOF(p, &c)
        if let eet = p.otherInformation(.eet) {
            if let list = FPLEstimatedElapsedTime.parseList(eet) {
                if p.totalEET.totalMinutes > 0, let late = list.first(where: { $0.elapsed > p.totalEET }) {
                    c.add(.warning, .eetExceedsTotal, .otherInformation(.eet), "EET/ \(late.text) is later than the total EET.",
                          "Accumulated estimates to FIR boundaries cannot exceed the total EET in item 16.")
                }
            } else {
                c.add(.error, .eetInvalid, .otherInformation(.eet), "EET/ is malformed.",
                      "Each element is a FIR identifier or significant point followed by HHMM, e.g. EET/EHAA0035 LFFF0050.")
            }
        }
        if let reg = p.otherInformation(.reg) {
            let compact = reg.replacingOccurrences(of: " ", with: "")
            if !FPLText.allAlphanumeric(compact.uppercased()) {
                c.add(.error, .regInvalid, .otherInformation(.reg), "REG/ contains characters other than letters and digits.",
                      "Give the registration without the dash, e.g. REG/OOABC.")
            } else if FPLText.tokens(reg).count == 1, !p.item7Text.isEmpty, FPLText.code(reg) != p.item7Text, p.numberOfAircraft <= 1 {
                c.add(.info, .regDiffersFromIdentification, .otherInformation(.reg), "REG/ differs from the aircraft identification.",
                      "This is correct when flying under a call sign; otherwise check the registration.")
            }
        }
        if let sel = p.otherInformation(.sel), !(sel.count == 4 && FPLText.allLetters(sel.uppercased())) {
            c.add(.error, .selInvalid, .otherInformation(.sel), "SEL/ must be a four-letter SELCAL code.", "Example: SEL/ABCD.")
        }
        if let code = p.otherInformation(.code), !(code.count == 6 && code.uppercased().allSatisfy(FPLText.isHexDigit)) {
            c.add(.error, .aircraftAddressInvalid, .otherInformation(.code), "CODE/ must be 6 hexadecimal characters.",
                  "The 24-bit aircraft address (Mode S hex code) from the registration documents, e.g. CODE/44A1B2.")
        }
        if let sts = p.otherInformation(.sts) {
            let unknown = FPLText.tokens(sts.uppercased()).filter { !Self.specialHandlingValues.contains($0) }
            if !unknown.isEmpty {
                c.add(.warning, .stsUnknown, .otherInformation(.sts), "Unknown STS/ value(s): \(unknown.joined(separator: ", ")).",
                      "STS/ is reserved for special handling (e.g. HOSP, SAR, FLTCK, STATE). Put other information in RMK/.")
            }
        }
        if let per = p.otherInformation(.per), !(per.count == 1 && "ABCDEH".contains(per.uppercased())) {
            c.add(.error, .perInvalid, .otherInformation(.per), "PER/ must be one of A, B, C, D, E, H.", "Aircraft approach category per PANS-OPS.")
        }
        if let dle = p.otherInformation(.dle) {
            let ok = FPLText.tokens(dle).allSatisfy { t in
                let s = t.uppercased()
                return s.count >= 6 && FPLText.allDigits(s.suffix(4)) && FPLSignificantPoint(text: String(s.dropLast(4))) != nil
            }
            if !ok {
                c.add(.error, .dleInvalid, .otherInformation(.dle), "DLE/ is malformed.",
                      "Each element is a significant point followed by the delay as HHMM, e.g. DLE/KOK0030.")
            }
        }
    }

    private func checkDOF(_ p: ICAOFlightPlan, _ c: inout Collector) {
        guard let text = p.otherInformation(.dof) else {
            c.add(.info, .dofMissing, .otherInformation(.dof), "No date of flight (DOF/).",
                  "DOF/ is required when the plan is filed more than 24 hours before the EOBT and is recommended in every plan.")
            return
        }
        guard let dof = FPLDateOfFlight(text: text), dof.isValid, let dofDate = dof.date else {
            c.add(.error, .dofInvalid, .otherInformation(.dof), "DOF/\(text) is not a valid date (YYMMDD).",
                  "Write the date of flight as six digits YYMMDD, e.g. DOF/261215 for 15 December 2026.")
            return
        }
        guard let now = options.referenceDate else { return }
        let today = FPLDateOfFlight(date: now)
        if dof < today {
            c.add(.error, .dofInPast, .otherInformation(.dof), "The date of flight \(dof.displayText) is in the past.",
                  "Check DOF/ and the EOBT; both are UTC.")
        } else if let todayDate = today.date, dofDate.timeIntervalSince(todayDate) > Double(options.maximumDaysInAdvance) * 86_400 {
            c.add(.warning, .dofFarAhead, .otherInformation(.dof), "The date of flight is more than \(options.maximumDaysInAdvance) days ahead.",
                  "Many systems (e.g. Eurocontrol IFPS, 120 hours) do not accept flight plans that far in advance.")
        }
    }

    // MARK: - Item 19

    private func checkItem19(_ p: ICAOFlightPlan, _ c: inout Collector) {
        let s = p.supplementary
        if let e = s.endurance {
            if p.totalEET.totalMinutes > 0, e < p.totalEET {
                c.add(.error, .enduranceLessThanEET, .endurance, "Endurance \(e.displayText) is less than the total EET \(p.totalEET.displayText).",
                      "The aircraft cannot reach the destination with this fuel. Re-check the fuel on board and the EET.")
            } else if p.totalEET.totalMinutes > 0, e.totalMinutes < p.totalEET.totalMinutes + options.minimumReserveMinutes {
                c.add(.warning, .enduranceBelowReserve, .endurance,
                      "Endurance leaves less than \(options.minimumReserveMinutes) min beyond the total EET.",
                      "EASA Part-NCO generally requires a final reserve of at least 30 min by day VFR (45 min at night), plus fuel for contingencies and any alternate. Check the current rule and your fuel plan.")
            }
        } else {
            c.add(.warning, .enduranceMissing, .endurance, "Fuel endurance (E/) is missing.",
                  "Search and rescue uses the endurance to know how long the aircraft can stay airborne.")
        }
        switch s.personsOnBoard {
        case .none where options.requirePersonsOnBoard:
            c.add(.warning, .personsMissing, .personsOnBoard, "Persons on board (P/) is missing.",
                  "Give the total number of persons on board, or TBN if it is not yet known.")
        case .count(let n)? where n <= 0 || n > 999:
            c.add(.error, .personsInvalid, .personsOnBoard, "Persons on board must be 1–999 (or TBN).",
                  "The number includes the pilot.")
        default:
            break
        }
        if FPLText.freeText(s.pilotInCommand).isEmpty {
            c.add(.warning, .pilotMissing, .pilotInCommand, "Pilot in command (C/) is missing.",
                  "Give the name of the pilot in command.")
        }
        if FPLText.freeText(s.aircraftColourAndMarkings).isEmpty {
            c.add(.info, .colourMissing, .aircraftColourAndMarkings, "Aircraft colour and markings (A/) are not given.",
                  "The colour helps search and rescue to find the aircraft, e.g. A/WHITE BLUE.")
        }
        if let d = s.dinghies {
            if !(1...99).contains(d.number) || !(1...999).contains(d.totalCapacity) || FPLText.freeText(d.colour).isEmpty {
                c.add(.warning, .dinghiesInvalid, .dinghies, "Dinghy details are incomplete.",
                      "Give the number of dinghies (1–99), their total capacity in persons (1–999), C if covered, and their colour.")
            }
        }
        for (field, text) in [(FPLField.aircraftColourAndMarkings, s.aircraftColourAndMarkings), (.supplementaryRemarks, s.remarks),
                              (.pilotInCommand, s.pilotInCommand)]
            where !text.isEmpty && !FPLText.isCleanFreeText(text) {
            c.add(.info, .item19TextWillChange, field, "\(field.label) contains characters that cannot be transmitted.",
                  "It will be sent as: \(FPLText.freeText(text)).")
        }
    }
}
