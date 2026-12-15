import Foundation
import SkyCore

/// Somewhere a flight plan message can be sent: an e-mail address of an ATS
/// reporting office (ARO) or filing service, or an AFTN address.
///
/// SkyControl does not ship verified addresses. The default list contains a
/// Brussels ARO entry with an EMPTY address and a placeholder telling the
/// pilot where to look it up; the pilot must enter and verify it.
public struct FPLFilingAddressee: Codable, Hashable, Sendable, Identifiable {
    public enum Channel: String, Codable, CaseIterable, Sendable {
        case email
        /// Eight-letter AFTN address (used in the AFTN telegram text).
        case aftn
    }

    public var id: String
    public var name: String
    public var channel: Channel
    /// E-mail or AFTN address; empty until the pilot enters it.
    public var address: String
    /// Hint shown in an empty address field.
    public var placeholder: String
    /// The address must be checked against the current AIP before use.
    public var requiresVerification: Bool
    public var isEnabled: Bool

    public init(id: String = UUID().uuidString, name: String, channel: Channel = .email, address: String = "",
                placeholder: String = "", requiresVerification: Bool = true, isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.channel = channel
        self.address = address
        self.placeholder = placeholder
        self.requiresVerification = requiresVerification
        self.isEnabled = isEnabled
    }

    /// Enabled and filled in with a plausible address (`x@y` for e-mail, eight letters for AFTN).
    public var isUsable: Bool {
        guard isEnabled else { return false }
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        switch channel {
        case .email:
            let parts = a.split(separator: "@")
            return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !a.contains(" ")
        case .aftn:
            return a.count == 8 && FPLText.allLetters(a.uppercased())
        }
    }

    /// Brussels ARO, address deliberately left empty.
    public static let brusselsARO = FPLFilingAddressee(
        id: "be.brussels-aro", name: "Brussels ARO (flight plan office)", channel: .email, address: "",
        placeholder: "ARO e-mail address — verify in AIP Belgium ENR 1.10 / GEN 3.3 before use",
        requiresVerification: true)

    /// Brussels ARO AFTN address, deliberately left empty.
    public static let brusselsAROAFTN = FPLFilingAddressee(
        id: "be.brussels-aro-aftn", name: "Brussels ARO (AFTN)", channel: .aftn, address: "",
        placeholder: "8-letter AFTN address — verify in AIP Belgium ENR 1.10 / GEN 3.3 before use",
        requiresVerification: true, isEnabled: false)

    /// Default list for a Belgian departure: both entries empty, to be completed and verified by the pilot.
    public static let defaultAddressees: [FPLFilingAddressee] = [brusselsARO, brusselsAROAFTN]
}

/// Everything needed to send a flight plan (or associated message) by e-mail
/// or the share sheet.
public struct FPLFilingPackage: Hashable, Sendable {
    /// e.g. `FPL OOABC EBAW-EBKT DOF 261215 EOBT 1000Z`.
    public var subject: String
    /// The message text, a blank line and the human-readable summary.
    public var body: String
    /// The ATS message alone (copy/paste into a filing service).
    public var messageText: String
    /// Plain-language summary for the pilot and the ARO.
    public var summaryText: String
    /// Usable e-mail recipients.
    public var emailRecipients: [String]
    /// Usable AFTN addressees.
    public var aftnAddressees: [String]
    /// AFTN telegram (priority, addressees, origin, message) when AFTN addressees and an originator exist.
    public var aftnText: String?
    /// Warnings about the addressees (missing, unverified).
    public var addresseeWarnings: [String]
    /// `mailto:` URL with recipients, subject and body.
    public var mailtoURL: URL?

    /// Packages `message`.
    ///
    /// - Parameters:
    ///   - plan: the plan the message belongs to (used for the summary).
    ///   - originator: eight-letter AFTN originator, needed for `aftnText`.
    ///   - filingTime: time stamp of the AFTN origin line.
    ///   - contactPhone: a phone number the ARO can call back (recommended).
    public init(message: ATSMessage, plan: ICAOFlightPlan, addressees: [FPLFilingAddressee] = FPLFilingAddressee.defaultAddressees,
                format: ATSMessageFormat = .aftn, contactPhone: String? = nil, originator: String? = nil,
                filingTime: Date = Date()) {
        let text = message.text(format: format)
        messageText = text
        let id = message.aircraftIdentification ?? plan.item7Text
        let dep = FPLText.code(plan.departureAerodrome), dest = FPLText.code(plan.destinationAerodrome)
        var subject = "\(message.type.rawValue) \(id) \(dep)-\(dest)"
        if let dof = plan.dateOfFlight { subject += " DOF \(dof.text)" }
        let time: String
        switch message.type {
        case .delay, .departure:
            time = String((message.content(of: 13) ?? "").suffix(4))
        case .arrival:
            time = String((message.content(of: 17) ?? "").dropFirst(4).prefix(4))
        default:
            time = plan.eobt.hhmm
        }
        let label: String
        switch message.type {
        case .departure: label = "ATD"
        case .arrival: label = "ATA"
        case .delay: label = "NEW EOBT"
        default: label = "EOBT"
        }
        subject += " \(label) \(time)Z"
        self.subject = subject

        var summary = FPLFilingPackage.summary(for: plan, messageType: message.type)
        if let phone = contactPhone?.trimmingCharacters(in: .whitespacesAndNewlines), !phone.isEmpty {
            summary.append("Contact phone: \(phone)")
        }
        summaryText = summary.joined(separator: "\n")
        body = text + "\n\n" + summaryText + "\n\n" + FPLFilingGuidance.generatedByNote

        let usable = addressees.filter(\.isUsable)
        emailRecipients = usable.filter { $0.channel == .email }.map { $0.address.trimmingCharacters(in: .whitespacesAndNewlines) }
        aftnAddressees = usable.filter { $0.channel == .aftn }.map { FPLText.code($0.address) }
        var warnings: [String] = []
        if emailRecipients.isEmpty, aftnAddressees.isEmpty {
            warnings.append("No addressee is filled in. Enter the ARO address published in \(FPLFilingGuidance.aipReference) before sending.")
        }
        for a in addressees where a.isEnabled && !a.address.isEmpty && !a.isUsable {
            warnings.append("\(a.name): \"\(a.address)\" does not look like a valid \(a.channel == .email ? "e-mail" : "AFTN") address.")
        }
        for a in usable where a.requiresVerification {
            warnings.append("\(a.name): verify the address against the current AIP before relying on it.")
        }
        addresseeWarnings = warnings
        if let orig = originator.map(FPLText.code), orig.count == 8, !aftnAddressees.isEmpty {
            aftnText = message.aftnTelegram(addressees: aftnAddressees, filingTime: filingTime, originator: orig, format: format)
        } else {
            aftnText = nil
        }
        mailtoURL = FPLFilingPackage.mailto(recipients: emailRecipients, subject: subject, body: body)
    }

    /// Packages the filed flight plan message.
    public static func flightPlan(_ plan: ICAOFlightPlan, addressees: [FPLFilingAddressee] = FPLFilingAddressee.defaultAddressees,
                                  format: ATSMessageFormat = .aftn, contactPhone: String? = nil, originator: String? = nil,
                                  filingTime: Date = Date()) -> FPLFilingPackage {
        FPLFilingPackage(message: .filedFlightPlan(plan), plan: plan, addressees: addressees, format: format,
                         contactPhone: contactPhone, originator: originator, filingTime: filingTime)
    }

    /// Human-readable lines describing the plan.
    public static func summary(for plan: ICAOFlightPlan, messageType: ATSMessageType = .flightPlan) -> [String] {
        var lines = ["\(messageType.title) — summary (verify before filing)"]
        let type = plan.hasUnlistedAircraftType ? (plan.otherInformation(.typ) ?? "ZZZZ") : FPLText.code(plan.aircraftType)
        lines.append("Aircraft: \(plan.item7Text) — \(type), wake \(plan.wakeTurbulenceCategory.rawValue)"
            + (plan.registration.map { $0 != plan.item7Text ? ", registration \($0)" : "" } ?? ""))
        lines.append("Flight rules: \(plan.flightRules.title), \(plan.flightType.title.lowercased())")
        var depLine = "Departure: \(aerodromeText(plan.departureAerodrome, name: plan.otherInformation(.dep))), EOBT \(plan.eobt.displayText)"
        if let dof = plan.dateOfFlight { depLine += " on \(dof.displayText)" }
        lines.append(depLine)
        lines.append("Speed and level: \(plan.cruisingSpeed.displayText), \(plan.cruisingLevel.displayText)")
        lines.append("Route: \(plan.normalizedRoute.isEmpty ? "—" : plan.normalizedRoute)")
        lines.append("Destination: \(aerodromeText(plan.destinationAerodrome, name: plan.otherInformation(.dest))), total EET \(plan.totalEET.displayText)")
        let alternates = plan.alternateAerodromes.map(FPLText.code).filter { !$0.isEmpty }
        if !alternates.isEmpty { lines.append("Alternates: \(alternates.joined(separator: ", "))") }
        let eet = plan.estimatedElapsedTimes
        if !eet.isEmpty { lines.append("FIR estimates: " + eet.map { "\($0.location) \($0.elapsed.displayText)" }.joined(separator: ", ")) }
        let s = plan.supplementary
        if let e = s.endurance { lines.append("Endurance: \(e.displayText)") }
        if let p = s.personsOnBoard { lines.append("Persons on board: \(p.displayText)") }
        if !FPLText.freeText(s.pilotInCommand).isEmpty { lines.append("Pilot in command: \(FPLText.freeText(s.pilotInCommand))") }
        lines.append("Equipment: \(plan.item10Text)")
        if !s.emergencyRadios.isEmpty { lines.append("Emergency radio: " + FPLSupplementaryInformation.EmergencyRadio.allCases.filter { s.emergencyRadios.contains($0) }.map(\.title).joined(separator: ", ")) }
        if !FPLText.freeText(s.aircraftColourAndMarkings).isEmpty { lines.append("Colour and markings: \(FPLText.freeText(s.aircraftColourAndMarkings))") }
        if let rmk = plan.remarks { lines.append("Remarks: \(rmk)") }
        return lines
    }

    private static func aerodromeText(_ code: String, name: String?) -> String {
        let c = FPLText.code(code)
        if c == "ZZZZ" || c == "AFIL", let n = name { return "\(c) (\(n))" }
        return c.isEmpty ? "—" : c
    }

    static func mailto(recipients: [String], subject: String, body: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?#,")
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        var pathAllowed = CharacterSet.urlPathAllowed
        pathAllowed.remove(charactersIn: "?#,")
        let to = recipients.map { $0.addingPercentEncoding(withAllowedCharacters: pathAllowed) ?? "" }.joined(separator: ",")
        return URL(string: "mailto:\(to)?subject=\(enc(subject))&body=\(enc(body))")
    }
}

/// Guidance texts about filing VFR flight plans from Belgium.
///
/// These are summaries for orientation only. The binding requirements are in
/// SERA (Regulation (EU) No 923/2012) and AIP Belgium ENR 1.10; neither the
/// texts nor the checks in SkyControl replace them.
public enum FPLFilingGuidance {
    public static let aipReference = "AIP Belgium ENR 1.10 (flight planning) and GEN 3.3 (air traffic services)"

    /// When a flight plan is generally required — summarised from SERA.4001(b).
    public static let whenRequired: [String] = [
        "Any flight or part of a flight to be provided with air traffic control service (e.g. a VFR transit of controlled airspace) — unless the competent authority prescribes otherwise.",
        "Any flight across international borders, unless otherwise prescribed by the States concerned (check whether exemptions apply within the Schengen area).",
        "Any flight within or into areas, or along routes, where the ATS authority requires one to facilitate flight information, alerting or search and rescue, or coordination with military units or adjacent States.",
        "Any flight planned to operate at night, if leaving the vicinity of an aerodrome.",
        "Any IFR flight within advisory airspace.",
    ]

    /// Short explanation shown above the guidance list.
    public static let whenRequiredIntroduction =
        "SERA.4001 lists when a flight plan must be submitted. The summary below is for orientation only — check \(aipReference) for the Belgian rules and the AIPs of every State you will fly through."

    /// When to file.
    public static let filingTimeNote =
        "Unless otherwise prescribed, a flight plan for a flight that will receive air traffic control or advisory service should be submitted at least 60 minutes before departure (SERA.4001(c)). Check \(aipReference) for Belgian filing times and addresses."

    /// Closing the flight plan.
    public static let closingNote =
        "A flight plan must be closed after landing with an arrival report to the appropriate ATS unit (SERA.4020). If the destination has no ATS unit, close it by telephone or other prescribed means as soon as possible after landing — otherwise alerting and search-and-rescue action may be started."

    /// Delays and cancellation.
    public static let delayNote =
        "If you will be delayed, send a DLA (or contact the ARO) with the new EOBT; if you do not fly, cancel the plan with a CNL. Many systems treat a plan as invalid when the flight has not departed within a set time after the EOBT."

    public static let disclaimer =
        "SkyControl is a planning aid. You remain responsible for the content of the flight plan and for filing it through an approved channel."

    /// Appended to e-mail bodies.
    public static let generatedByNote = "Prepared with SkyControl. The pilot has reviewed and is responsible for this flight plan."

    /// Hints that depend on the plan: cross-border flights, ZZZZ aerodromes, IFR
    /// portions. Country detection uses the first two letters of the location
    /// indicators (EB Belgium, EL Luxembourg, EH Netherlands, ED/ET Germany,
    /// LF France, EG United Kingdom) and is only a heuristic.
    public static func contextualNotes(for plan: ICAOFlightPlan) -> [String] {
        var notes: [String] = []
        let dep = FPLText.code(plan.departureAerodrome), dest = FPLText.code(plan.destinationAerodrome)
        func country(_ c: String) -> String? {
            guard FPLText.isLocationIndicator(c), c != "ZZZZ", c != "AFIL" else { return nil }
            let p = String(c.prefix(2))
            return p == "ET" ? "ED" : p
        }
        let firs = Set(plan.estimatedElapsedTimes.map { String($0.location.prefix(2)) })
        if let a = country(dep), let b = country(dest), a != b {
            notes.append("This flight crosses an international border (\(dep) → \(dest)). A flight plan is generally required for cross-border flights unless the States concerned prescribe otherwise — check \(aipReference) and the destination State's AIP.")
        } else if !plan.estimatedElapsedTimes.isEmpty, firs.contains(where: { $0 != String(dep.prefix(2)) }) {
            notes.append("The route enters another FIR. Cross-border flights generally require a flight plan — check \(aipReference).")
        }
        if dep == "ZZZZ" || dest == "ZZZZ" {
            notes.append("ZZZZ aerodromes: give the name and position in DEP/ or DEST/ so the ARO can identify them, and check that the destination accepts your flight (PPR).")
        }
        if plan.flightRules.includesIFR {
            notes.append("The flight includes an IFR portion: a flight plan is required and is processed by the network manager (IFPS) as well.")
        }
        notes.append(closingNote)
        return notes
    }
}
