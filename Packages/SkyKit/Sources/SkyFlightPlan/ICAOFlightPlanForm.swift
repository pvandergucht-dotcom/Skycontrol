import Foundation
import SkyCore

/// A read-only, human-readable view of a flight plan for a SwiftUI form:
/// sections in ICAO item order with labelled values, decoded equipment, help
/// texts and the validation issues attached to each row.
public struct ICAOFlightPlanForm: Hashable, Sendable {
    /// One row of the form.
    public struct Field: Identifiable, Hashable, Sendable {
        public var id: FPLField
        /// ICAO item number as text ("7", "10a", "18").
        public var item: String
        public var label: String
        /// The value as entered/transmitted ("OOABC", "VFR (V)", "—" when empty).
        public var value: String
        /// Decoded meaning, e.g. one line per equipment designator.
        public var details: [String]
        public var help: String
        public var issues: [FPLValidationIssue]

        public init(id: FPLField, item: String, label: String, value: String, details: [String] = [], help: String,
                    issues: [FPLValidationIssue] = []) {
            self.id = id
            self.item = item
            self.label = label
            self.value = value
            self.details = details
            self.help = help
            self.issues = issues
        }

        /// The most severe attached issue.
        public var worstSeverity: FPLValidationIssue.Severity? { issues.map(\.severity).max() }
        public var isEmpty: Bool { value == ICAOFlightPlanForm.emptyValue }
    }

    /// A group of rows (one ICAO item or a pair of related items).
    public struct Section: Identifiable, Hashable, Sendable {
        public var id: String
        public var title: String
        /// "Item 7", "Items 9 & 10".
        public var items: String
        public var fields: [Field]

        public var worstSeverity: FPLValidationIssue.Severity? { fields.compactMap(\.worstSeverity).max() }
    }

    /// Shown for empty values.
    public static let emptyValue = "—"

    public var sections: [Section]
    public var report: FPLValidationReport
    /// The FPL message as it would be sent.
    public var messagePreview: String
    public var title: String

    public var errorCount: Int { report.errors.count }
    public var warningCount: Int { report.warnings.count }
    public var canFile: Bool { report.isFileable }

    public init(plan: ICAOFlightPlan, validator: ICAOFlightPlanValidator = .init(), format: ATSMessageFormat = .aftn) {
        let report = validator.validate(plan)
        self.report = report
        self.messagePreview = plan.message(format: format)
        self.title = plan.title
        let e = Self.emptyValue
        func v(_ s: String) -> String { let t = FPLText.collapse(s); return t.isEmpty ? e : t }
        func field(_ f: FPLField, _ item: String, _ value: String, _ details: [String] = []) -> Field {
            Field(id: f, item: item, label: f.label, value: value, details: details, help: f.help, issues: report.issues(for: f))
        }
        let s = plan.supplementary
        var sections: [Section] = []

        sections.append(Section(id: "item7", title: "Aircraft identification", items: "Item 7", fields: [
            field(.aircraftIdentification, "7", v(plan.aircraftIdentification.uppercased())),
        ]))
        sections.append(Section(id: "item8", title: "Flight rules and type of flight", items: "Item 8", fields: [
            field(.flightRules, "8", "\(plan.flightRules.title) (\(plan.flightRules.rawValue))"),
            field(.typeOfFlight, "8", "\(plan.flightType.title) (\(plan.flightType.rawValue))"),
        ]))
        let wake = plan.wakeTurbulenceCategory
        let wakeTitle: String
        switch wake {
        case .light: wakeTitle = "Light"
        case .medium: wakeTitle = "Medium"
        case .heavy: wakeTitle = "Heavy"
        case .superHeavy: wakeTitle = "Super"
        }
        var typeDetails: [String] = []
        if plan.hasUnlistedAircraftType, let typ = plan.otherInformation(.typ) { typeDetails.append("TYP/\(typ)") }
        sections.append(Section(id: "item9-10", title: "Aircraft and equipment", items: "Items 9 & 10", fields: [
            field(.numberOfAircraft, "9", "\(plan.numberOfAircraft)"),
            field(.aircraftType, "9", v(plan.aircraftType.uppercased()), typeDetails),
            field(.wakeTurbulenceCategory, "9", "\(wakeTitle) (\(wake.rawValue))"),
            field(.comNavEquipment, "10a", v(plan.comNavEquipment.uppercased()), FPLEquipmentCodes.describeComNav(plan.comNavEquipment)),
            field(.surveillanceEquipment, "10b", v(plan.surveillanceEquipment.uppercased()),
                  FPLEquipmentCodes.describeSurveillance(plan.surveillanceEquipment)),
        ]))
        var depDetails: [String] = []
        if let d = plan.otherInformation(.dep) { depDetails.append("DEP/\(d)") }
        var eobtDetails: [String] = []
        if let dof = plan.dateOfFlight { eobtDetails.append("Date of flight \(dof.displayText)") }
        sections.append(Section(id: "item13", title: "Departure", items: "Item 13", fields: [
            field(.departureAerodrome, "13", v(plan.departureAerodrome.uppercased()), depDetails),
            field(.eobt, "13", plan.eobt.displayText, eobtDetails),
        ]))
        let routeDetails = plan.routeElements.compactMap { el -> String? in
            switch el {
            case .pointWithSpeedAndLevel(let p, let sp, let lv): return "At \(p.text): \(sp.displayText), \(lv.displayText)"
            case .changeToVFR: return "Change to VFR"
            case .changeToIFR: return "Change to IFR"
            case .point(.coordinate(let c, let t)): return "\(t) = \(CoordinateFormat.format(c, style: .degreesDecimalMinutes))"
            case .point(.bearingDistance(let ref, let b, let d)): return "\(ref) radial \(FPLText.pad(b, 3))° magnetic, \(d) NM"
            default: return nil
            }
        }
        sections.append(Section(id: "item15", title: "Route", items: "Item 15", fields: [
            field(.cruisingSpeed, "15", "\(plan.cruisingSpeed.displayText) (\(plan.cruisingSpeed.text))"),
            field(.cruisingLevel, "15", plan.cruisingLevel == .vfr ? "VFR" : "\(plan.cruisingLevel.displayText) (\(plan.cruisingLevel.text))"),
            field(.route, "15", v(plan.normalizedRoute), routeDetails),
        ]))
        var destDetails: [String] = []
        if let d = plan.otherInformation(.dest) { destDetails.append("DEST/\(d)") }
        var altDetails: [String] = []
        if let a = plan.otherInformation(.altn) { altDetails.append("ALTN/\(a)") }
        sections.append(Section(id: "item16", title: "Destination", items: "Item 16", fields: [
            field(.destinationAerodrome, "16", v(plan.destinationAerodrome.uppercased()), destDetails),
            field(.totalEET, "16", plan.totalEET.displayText + " (\(plan.totalEET.hhmm))"),
            field(.alternateAerodromes, "16", v(plan.alternateAerodromes.map { $0.uppercased() }.joined(separator: " ")), altDetails),
        ]))

        // Item 18: one row per indicator present, plus rows for indicators an issue refers to.
        var indicators = FPLItem18Entry.merged(plan.otherInformation).map(\.indicator)
        for issue in report.issues {
            if case .otherInformation(let i) = issue.field, !indicators.contains(i) { indicators.append(i) }
        }
        indicators = indicators.sorted()
        var item18Fields: [Field] = indicators.map { ind in
            var details: [String] = []
            if ind == .pbn, let p = plan.otherInformation(.pbn) { details = FPLEquipmentCodes.describePBN(p) }
            if ind == .dof, let d = plan.dateOfFlight { details = [d.displayText] }
            if ind == .eet { details = plan.estimatedElapsedTimes.map { "\($0.location) at \($0.elapsed.displayText) after take-off" } }
            return field(.otherInformation(ind), "18", v(plan.otherInformation(ind) ?? ""), details)
        }
        if item18Fields.isEmpty {
            item18Fields = [Field(id: .otherInformation(.rmk), item: "18", label: "Other information", value: "0 (none)",
                                  help: "Item 18 indicators such as DOF/, REG/, EET/, RMK/. 0 when there is nothing to add.")]
        }
        sections.append(Section(id: "item18", title: "Other information", items: "Item 18", fields: item18Fields))

        let radios = FPLSupplementaryInformation.EmergencyRadio.allCases.filter { s.emergencyRadios.contains($0) }
        let survival = FPLSupplementaryInformation.SurvivalEquipment.allCases.filter { s.survivalEquipment.contains($0) }
        let jackets = FPLSupplementaryInformation.LifeJacket.allCases.filter { s.lifeJackets.contains($0) }
        sections.append(Section(id: "item19", title: "Supplementary information", items: "Item 19", fields: [
            field(.endurance, "19", s.endurance.map { "\($0.displayText) (\($0.hhmm))" } ?? e),
            field(.personsOnBoard, "19", s.personsOnBoard?.displayText ?? e),
            field(.emergencyRadio, "19", radios.isEmpty ? "None" : s.emergencyRadioLetters, radios.map(\.title)),
            field(.survivalEquipment, "19", survival.isEmpty ? "None" : s.survivalEquipmentLetters, survival.map(\.title)),
            field(.lifeJackets, "19", jackets.isEmpty ? "None" : s.lifeJacketLetters, jackets.map(\.title)),
            field(.dinghies, "19", s.dinghies?.text ?? "None", s.dinghies.map { [$0.displayText] } ?? []),
            field(.aircraftColourAndMarkings, "19", v(FPLText.freeText(s.aircraftColourAndMarkings))),
            field(.supplementaryRemarks, "19", v(FPLText.freeText(s.remarks))),
            field(.pilotInCommand, "19", v(FPLText.freeText(s.pilotInCommand))),
        ]))
        self.sections = sections
    }

    /// Every row, in form order.
    public var allFields: [Field] { sections.flatMap(\.fields) }

    /// The row for `field`, if shown.
    public func field(_ field: FPLField) -> Field? { allFields.first { $0.id == field } }
}
