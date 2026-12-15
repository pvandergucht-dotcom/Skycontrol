import Foundation
import SkyCore

/// ATS message types handled by SkyFlightPlan (Doc 4444 Appendix 3).
public enum ATSMessageType: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Filed flight plan — fields 7 8 9 10 13 15 16 18 (19).
    case flightPlan = "FPL"
    /// Delay — fields 7 13 16 18, field 13 carrying the new EOBT.
    case delay = "DLA"
    /// Modification — fields 7 13 16 18 followed by one or more field 22 amendments.
    case change = "CHG"
    /// Cancellation — fields 7 13 16 18.
    case cancellation = "CNL"
    /// Departure — fields 7 13 16 18, field 13 carrying the actual time of departure.
    case departure = "DEP"
    /// Arrival — fields 7 13 (16 after a diversion) 17.
    case arrival = "ARR"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .flightPlan: "Flight plan"
        case .delay: "Delay"
        case .change: "Modification"
        case .cancellation: "Cancellation"
        case .departure: "Departure"
        case .arrival: "Arrival"
        }
    }
}

/// One field of an ATS message: its ICAO field type number and its content
/// (without the leading hyphen). Amendments of a CHG message are field type 22
/// with content `15/N0105A025 DCT …`.
public struct ATSMessageField: Codable, Hashable, Sendable {
    public var fieldType: Int
    public var content: String

    public init(_ fieldType: Int, _ content: String) {
        self.fieldType = fieldType
        self.content = content
    }

    /// For a field 22 amendment: the field number being amended (`15/…` → 15).
    public var amendedFieldType: Int? {
        guard fieldType == 22, let slash = content.firstIndex(of: "/") else { return nil }
        return Int(content[..<slash])
    }

    /// For a field 22 amendment: the new content of the amended field.
    public var amendedContent: String? {
        guard fieldType == 22, let slash = content.firstIndex(of: "/") else { return nil }
        return String(content[content.index(after: slash)...])
    }

    /// Whether the field starts a new line when line breaks are enabled: in an
    /// FPL fields 9, 13, 15, 16, 18 and 19 (as in the Doc 4444 examples), in a
    /// CHG every amendment.
    func startsNewLine(in type: ATSMessageType) -> Bool {
        switch type {
        case .flightPlan: return [9, 13, 15, 16, 18, 19].contains(fieldType)
        case .change: return fieldType == 22
        default: return false
        }
    }
}

/// How an ATS message is laid out as text.
public struct ATSMessageFormat: Codable, Hashable, Sendable {
    /// Start fields on new lines as in the ICAO examples. When false the whole
    /// message is one logical line.
    public var lineBreaks: Bool
    /// Maximum characters per line (AFTN: 69). Long lines are wrapped at spaces
    /// or before a field hyphen; nil disables wrapping.
    public var maxLineLength: Int?
    /// Line separator — `\n`, or `\r\n` for teleprinter-style text.
    public var lineSeparator: String

    public init(lineBreaks: Bool = true, maxLineLength: Int? = 69, lineSeparator: String = "\n") {
        self.lineBreaks = lineBreaks
        self.maxLineLength = maxLineLength
        self.lineSeparator = lineSeparator
    }

    /// Fields on separate lines, wrapped at 69 characters.
    public static let aftn = ATSMessageFormat()
    /// One line, no wrapping — convenient for copy/paste into web forms.
    public static let singleLine = ATSMessageFormat(lineBreaks: false, maxLineLength: nil)
}

/// An ATS message (FPL, DLA, CHG, CNL, DEP, ARR) as a list of fields.
public struct ATSMessage: Codable, Hashable, Sendable {
    public var type: ATSMessageType
    public var fields: [ATSMessageField]

    public init(type: ATSMessageType, fields: [ATSMessageField]) {
        self.type = type
        self.fields = fields
    }

    /// Content of the first field of `fieldType`.
    public func content(of fieldType: Int) -> String? {
        fields.first { $0.fieldType == fieldType }?.content
    }

    /// Field 22 amendments (CHG).
    public var amendments: [ATSMessageField] { fields.filter { $0.fieldType == 22 } }

    /// Field 7 without any SSR mode/code suffix.
    public var aircraftIdentification: String? {
        content(of: 7).map { String($0.split(separator: "/").first ?? "") }
    }

    /// The message text, e.g. `(FPL-OOABC-VG` … `-E/0430 P/2 R/VE A/WHITE BLUE C/DUPONT)`.
    public func text(format: ATSMessageFormat = .aftn) -> String {
        var logical: [String] = []
        var current = "(" + type.rawValue
        for f in fields {
            if format.lineBreaks, f.startsNewLine(in: type) {
                logical.append(current)
                current = ""
            }
            current += "-" + f.content
        }
        current += ")"
        logical.append(current)
        let lines: [String]
        if let max = format.maxLineLength, max > 0 {
            lines = logical.flatMap { ATSMessageText.wrap($0, maxLength: max) }
        } else {
            lines = logical
        }
        return lines.joined(separator: format.lineSeparator)
    }

    /// An AFTN-style telegram: priority and addressee line(s) (at most seven
    /// addressees per line), origin line (filing time `DDHHMM` and originator)
    /// and the message text. SkyControl does not verify AFTN addresses — use the
    /// ones published in the AIP or given by the ARO.
    public func aftnTelegram(priority: String = "FF", addressees: [String], filingTime: Date, originator: String,
                             format: ATSMessageFormat = .aftn) -> String {
        let addrs = addressees.map(FPLText.code).filter { !$0.isEmpty }
        var lines: [String] = []
        var i = 0
        let p = FPLText.code(priority).isEmpty ? "FF" : FPLText.code(priority)
        repeat {
            let chunk = addrs[min(i, addrs.count)..<min(i + 7, addrs.count)]
            lines.append(([i == 0 ? p : ""] + chunk).filter { !$0.isEmpty }.joined(separator: " "))
            i += 7
        } while i < addrs.count
        let c = FPLText.utc.dateComponents([.day, .hour, .minute], from: filingTime)
        let stamp = FPLText.pad(c.day ?? 0, 2) + FPLText.pad(c.hour ?? 0, 2) + FPLText.pad(c.minute ?? 0, 2)
        let orig = FPLText.code(originator)
        lines.append(orig.isEmpty ? stamp : stamp + " " + orig)
        lines.append(text(format: format))
        return lines.joined(separator: format.lineSeparator)
    }

    // MARK: - Parsing

    /// Parses an ATS message of a supported type from text that may include an
    /// AFTN header, line breaks and surrounding prose. Fields are assigned their
    /// field types from the message composition. Returns nil when no message (of
    /// the `expecting` type, if given) is found.
    public static func parse(_ text: String, expecting: ATSMessageType? = nil) -> ATSMessage? {
        let types = expecting.map { [$0] } ?? ATSMessageType.allCases
        guard let (type, body) = ATSMessageText.extractBody(text, types: types) else { return nil }
        var parts = ATSMessageText.splitFields(body)
        guard !parts.isEmpty else { return nil }
        parts.removeFirst()   // the type itself
        var fields: [ATSMessageField] = []
        switch type {
        case .flightPlan:
            let base = [7, 8, 9, 10, 13, 15, 16]
            for (i, ft) in base.enumerated() where i < parts.count { fields.append(ATSMessageField(ft, parts[i])) }
            if parts.count > base.count {
                let (item18, item19) = ATSMessageText.splitItem18And19(Array(parts[base.count...]))
                fields.append(ATSMessageField(18, item18))
                if let i19 = item19 { fields.append(ATSMessageField(19, i19)) }
            }
        case .delay, .cancellation, .departure:
            let base = [7, 13, 16, 18]
            for (i, ft) in base.enumerated() where i < parts.count { fields.append(ATSMessageField(ft, parts[i])) }
            if parts.count > base.count, let last = fields.indices.last {
                fields[last].content += " " + parts[base.count...].joined(separator: " ")
            }
        case .change:
            let base = [7, 13, 16, 18]
            for (i, p) in parts.enumerated() { fields.append(ATSMessageField(i < base.count ? base[i] : 22, p)) }
        case .arrival:
            let base = parts.count >= 4 ? [7, 13, 16, 17] : [7, 13, 17]
            for (i, ft) in base.enumerated() where i < parts.count { fields.append(ATSMessageField(ft, parts[i])) }
            if parts.count > base.count, let last = fields.indices.last {
                fields[last].content += " " + parts[base.count...].joined(separator: " ")
            }
        }
        return ATSMessage(type: type, fields: fields)
    }
}

// MARK: - Message builders

extension ATSMessage {
    /// The filed flight plan message (FPL). Item 19 is included when requested
    /// and not empty.
    public static func filedFlightPlan(_ plan: ICAOFlightPlan, includeSupplementaryInformation: Bool = true) -> ATSMessage {
        var fields = [
            ATSMessageField(7, plan.item7Text), ATSMessageField(8, plan.item8Text),
            ATSMessageField(9, plan.item9Text), ATSMessageField(10, plan.item10Text),
            ATSMessageField(13, plan.item13Text), ATSMessageField(15, plan.item15Text),
            ATSMessageField(16, plan.item16Text), ATSMessageField(18, plan.item18Text),
        ]
        let i19 = plan.item19Text
        if includeSupplementaryInformation, !i19.isEmpty { fields.append(ATSMessageField(19, i19)) }
        return ATSMessage(type: .flightPlan, fields: fields)
    }

    /// Identification fields shared by DLA, CHG, CNL and DEP: 7, 13 (aerodrome +
    /// `time`), 16 (destination only) and 18 (`DOF/` of the plan, or `0`).
    static func identification(_ plan: ICAOFlightPlan, time: FPLTimeOfDay, item18: String? = nil) -> [ATSMessageField] {
        [
            ATSMessageField(7, plan.item7Text),
            ATSMessageField(13, FPLText.code(plan.departureAerodrome) + time.hhmm),
            ATSMessageField(16, FPLText.code(plan.destinationAerodrome)),
            ATSMessageField(18, item18 ?? plan.associatedItem18Text),
        ]
    }

    /// Delay message (DLA) with the new EOBT, e.g.
    /// `(DLA-OOABC-EBAW1030-EBKT-DOF/261215)`.
    ///
    /// - Parameter dateOfFlight: DOF/ to transmit. Defaults to the plan's DOF.
    ///   Practice differs between systems when a delay moves the EOBT past
    ///   midnight (some expect the new date); follow the ARO's instructions.
    public static func delay(_ plan: ICAOFlightPlan, newEOBT: FPLTimeOfDay, dateOfFlight: FPLDateOfFlight? = nil) -> ATSMessage {
        let i18 = dateOfFlight.map { "DOF/" + $0.text }
        return ATSMessage(type: .delay, fields: identification(plan, time: newEOBT, item18: i18))
    }

    /// Delay message for a new EOBT given as a date. DOF/ is the UTC date of the
    /// new EOBT when the plan carries a DOF/, otherwise `0`.
    public static func delay(_ plan: ICAOFlightPlan, newEOBT: Date) -> ATSMessage {
        let dof: FPLDateOfFlight? = plan.dateOfFlight == nil ? nil : FPLDateOfFlight(date: newEOBT)
        return delay(plan, newEOBT: FPLTimeOfDay(date: newEOBT), dateOfFlight: dof)
    }

    /// Cancellation message (CNL): `(CNL-OOABC-EBAW1000-EBKT-DOF/261215)`.
    public static func cancellation(_ plan: ICAOFlightPlan) -> ATSMessage {
        ATSMessage(type: .cancellation, fields: identification(plan, time: plan.eobt))
    }

    /// Departure message (DEP) with the actual time of departure:
    /// `(DEP-OOABC-EBAW1012-EBKT-DOF/261215)`.
    public static func departure(_ plan: ICAOFlightPlan, actualDepartureTime: FPLTimeOfDay) -> ATSMessage {
        ATSMessage(type: .departure, fields: identification(plan, time: actualDepartureTime))
    }

    /// Departure message for an actual time of departure given as a date.
    public static func departure(_ plan: ICAOFlightPlan, actualDeparture: Date) -> ATSMessage {
        departure(plan, actualDepartureTime: FPLTimeOfDay(date: actualDeparture))
    }

    /// Modification message (CHG) with explicit amendments. Each amendment is
    /// given as the field it replaces (e.g. `ATSMessageField(15, "N0105A025 DCT")`)
    /// and is transmitted as field 22 (`-15/N0105A025 DCT`).
    public static func change(_ plan: ICAOFlightPlan, amendments: [ATSMessageField]) -> ATSMessage {
        let f22 = amendments.map { a -> ATSMessageField in
            a.fieldType == 22 ? a : ATSMessageField(22, "\(a.fieldType)/\(a.content)")
        }
        return ATSMessage(type: .change, fields: identification(plan, time: plan.eobt) + f22)
    }

    /// Modification message (CHG) computed by comparing an amended plan with the
    /// plan as filed. The flight is identified with the original fields; every
    /// field (7, 8, 9, 10, 13, 15, 16, 18 and optionally 19) whose transmitted
    /// text differs becomes an amendment. Returns nil when nothing changed.
    ///
    /// A new EOBT alone is normally sent as a DLA rather than a CHG.
    public static func change(original: ICAOFlightPlan, amended: ICAOFlightPlan,
                              includeSupplementaryInformation: Bool = true) -> ATSMessage? {
        let a = filedFlightPlan(original, includeSupplementaryInformation: includeSupplementaryInformation)
        let b = filedFlightPlan(amended, includeSupplementaryInformation: includeSupplementaryInformation)
        var amendments: [ATSMessageField] = []
        for ft in [7, 8, 9, 10, 13, 15, 16, 18, 19] {
            let old = a.content(of: ft) ?? "", new = b.content(of: ft) ?? ""
            if old != new { amendments.append(ATSMessageField(ft, new.isEmpty && ft == 18 ? "0" : new)) }
        }
        return amendments.isEmpty ? nil : change(original, amendments: amendments)
    }

    /// Arrival message (ARR): `(ARR-OOABC-EBAW-EBKT1042)`.
    ///
    /// - Parameters:
    ///   - arrivalAerodrome: where the aircraft landed; defaults to the planned
    ///     destination. When it differs from the destination (a diversion) the
    ///     planned destination is included as field 16.
    ///   - arrivalAerodromeName: name of the arrival aerodrome when it is `ZZZZ`;
    ///     defaults to DEST/ of the plan when landing at a `ZZZZ` destination.
    public static func arrival(_ plan: ICAOFlightPlan, arrivalTime: FPLTimeOfDay, arrivalAerodrome: String? = nil,
                               arrivalAerodromeName: String? = nil) -> ATSMessage {
        let planned = FPLText.code(plan.destinationAerodrome)
        let arr = arrivalAerodrome.map(FPLText.code).flatMap { $0.isEmpty ? nil : $0 } ?? planned
        var fields = [ATSMessageField(7, plan.item7Text), ATSMessageField(13, FPLText.code(plan.departureAerodrome))]
        let diverted = arr != planned
        if diverted { fields.append(ATSMessageField(16, planned)) }
        var f17 = arr + arrivalTime.hhmm
        if arr == "ZZZZ" {
            let name = FPLText.freeText(arrivalAerodromeName ?? (diverted ? "" : plan.otherInformation(.dest) ?? ""))
            if !name.isEmpty { f17 += " " + name }
        }
        fields.append(ATSMessageField(17, f17))
        return ATSMessage(type: .arrival, fields: fields)
    }

    /// Arrival message for an arrival time given as a date.
    public static func arrival(_ plan: ICAOFlightPlan, arrival: Date, arrivalAerodrome: String? = nil,
                               arrivalAerodromeName: String? = nil) -> ATSMessage {
        self.arrival(plan, arrivalTime: FPLTimeOfDay(date: arrival), arrivalAerodrome: arrivalAerodrome,
                     arrivalAerodromeName: arrivalAerodromeName)
    }
}

// MARK: - Text helpers

enum ATSMessageText {
    /// Locates `(TYPE` (or a bare `TYPE-` at the start) and returns the type and
    /// the message body without parentheses, upper-cased.
    static func extractBody(_ text: String, types: [ATSMessageType]) -> (ATSMessageType, String)? {
        let upper = text.uppercased()
        var best: (ATSMessageType, String.Index)?
        for t in types {
            if let r = upper.range(of: "(" + t.rawValue), best.map({ r.lowerBound < $0.1 }) ?? true {
                best = (t, r.lowerBound)
            }
        }
        if let (type, start) = best {
            let bodyStart = upper.index(after: start)
            let end = upper[bodyStart...].firstIndex(of: ")") ?? upper.endIndex
            return (type, String(upper[bodyStart..<end]))
        }
        let trimmed = upper.trimmingCharacters(in: .whitespacesAndNewlines)
        for t in types where trimmed.hasPrefix(t.rawValue + "-") {
            var body = trimmed
            if let close = body.firstIndex(of: ")") { body = String(body[..<close]) }
            return (t, body)
        }
        return nil
    }

    /// Splits a message body at hyphens; each field has its whitespace collapsed.
    static func splitFields(_ body: String) -> [String] {
        body.split(separator: "-", omittingEmptySubsequences: false).map { FPLText.collapse($0) }
    }

    /// Separates item 18 from item 19 in the fields that follow item 16. Item 19
    /// starts at the first part beginning with a one-letter element (`E/`, `P/`,
    /// `R/` …); stray hyphens inside free text are re-joined with a space.
    static func splitItem18And19(_ parts: [String]) -> (String, String?) {
        func isItem19Start(_ p: String) -> Bool {
            let c = Array(p)
            return c.count >= 2 && c[1] == "/" && "EPRSJDANC".contains(c[0])
        }
        guard let first = parts.first else { return ("0", nil) }
        var item18 = first, item19: String?
        if isItem19Start(first) { item18 = "0"; item19 = first }
        for p in parts.dropFirst() {
            if item19 == nil, isItem19Start(p) {
                item19 = p
            } else if let i = item19 {
                item19 = i + " " + p
            } else {
                item18 += " " + p
            }
        }
        return (FPLText.collapse(item18).isEmpty ? "0" : FPLText.collapse(item18), item19.map(FPLText.collapse))
    }

    /// Wraps one logical line at spaces or before a field hyphen so that no line
    /// exceeds `maxLength`. A single word longer than the limit is split.
    static func wrap(_ line: String, maxLength: Int) -> [String] {
        guard line.count > maxLength else { return [line] }
        var pieces: [(sep: String, word: String)] = []
        var word = "", sep = ""
        for ch in line {
            if ch == " " {
                if !word.isEmpty { pieces.append((sep, word)); word = "" }
                sep = " "
            } else if ch == "-", !word.isEmpty {
                pieces.append((sep, word))
                word = "-"
                sep = ""
            } else {
                word.append(ch)
            }
        }
        if !word.isEmpty { pieces.append((sep, word)) }
        var lines: [String] = []
        var cur = ""
        for (s, w) in pieces {
            if cur.isEmpty {
                cur = w
            } else if cur.count + s.count + w.count <= maxLength {
                cur += s + w
            } else {
                lines.append(cur)
                cur = w
            }
            while cur.count > maxLength {
                lines.append(String(cur.prefix(maxLength)))
                cur = String(cur.dropFirst(maxLength))
            }
        }
        if !cur.isEmpty { lines.append(cur) }
        return lines
    }
}
