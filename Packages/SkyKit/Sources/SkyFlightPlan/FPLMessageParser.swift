import Foundation
import SkyCore

/// Why an FPL message could not be read into an `ICAOFlightPlan`.
public enum FPLParseError: Error, Hashable, Sendable, CustomStringConvertible {
    /// No `(FPL-…` message was found in the text.
    case noFlightPlanMessage
    /// Fewer than the seven mandatory fields (7, 8, 9, 10, 13, 15, 16).
    case missingFields(found: Int)
    /// A field could not be represented (e.g. an unknown flight-rules letter).
    case invalidField(item: Int, text: String, reason: String)

    public var description: String {
        switch self {
        case .noFlightPlanMessage: return "No (FPL-… message found."
        case .missingFields(let n): return "The FPL message has only \(n) of the 7 mandatory fields (items 7, 8, 9, 10, 13, 15, 16)."
        case .invalidField(let item, let text, let reason): return "Item \(item) \"\(text)\": \(reason)"
        }
    }
}

extension ICAOFlightPlan {
    /// Parses an FPL message, e.g. pasted from an e-mail or an AFTN print-out
    /// (headers and line breaks are ignored). Lenient about spacing, missing
    /// item 18/19 and leading zeros; throws only when a typed field cannot be
    /// read. Run the validator on the result for detailed checks.
    public static func parse(_ text: String) throws(FPLParseError) -> ICAOFlightPlan {
        guard let message = ATSMessage.parse(text, expecting: .flightPlan) else { throw .noFlightPlanMessage }
        return try ICAOFlightPlan(message: message)
    }

    /// Builds a plan from a parsed FPL `ATSMessage`.
    public init(message: ATSMessage) throws(FPLParseError) {
        guard message.type == .flightPlan else { throw .noFlightPlanMessage }
        let mandatory = [7, 8, 9, 10, 13, 15, 16]
        let found = mandatory.filter { message.content(of: $0) != nil }.count
        guard found == mandatory.count else { throw .missingFields(found: found) }
        func field(_ n: Int) -> String { message.content(of: n) ?? "" }

        var plan = ICAOFlightPlan()

        // Item 7 (an optional SSR mode/code after "/" is ignored).
        plan.aircraftIdentification = String(field(7).split(separator: "/").first ?? "").replacingOccurrences(of: " ", with: "")

        // Item 8.
        let f8 = Array(field(8).replacingOccurrences(of: " ", with: ""))
        guard let r = f8.first, let rules = FlightRules(rawValue: String(r)) else {
            throw .invalidField(item: 8, text: field(8), reason: "flight rules must be I, V, Y or Z")
        }
        plan.flightRules = rules
        if f8.count >= 2 {
            guard let t = FlightType(rawValue: String(f8[1])) else {
                throw .invalidField(item: 8, text: field(8), reason: "type of flight must be S, N, G, M or X")
            }
            plan.flightType = t
        }

        // Item 9.
        let f9 = field(9).replacingOccurrences(of: " ", with: "")
        let digits = f9.prefix(while: FPLText.isDigit)
        let rest9 = f9.dropFirst(digits.count)
        let parts9 = rest9.split(separator: "/", omittingEmptySubsequences: false)
        guard parts9.count == 2, let wake = WakeTurbulenceCategory(rawValue: String(parts9[1])) else {
            throw .invalidField(item: 9, text: field(9), reason: "expected type/wake category, e.g. C172/L")
        }
        plan.numberOfAircraft = digits.isEmpty ? 1 : (Int(digits.prefix(3)) ?? 1)
        plan.aircraftType = String(parts9[0])
        plan.wakeTurbulenceCategory = wake

        // Item 10.
        let parts10 = field(10).replacingOccurrences(of: " ", with: "").split(separator: "/", omittingEmptySubsequences: false)
        plan.comNavEquipment = String(parts10.first ?? "")
        plan.surveillanceEquipment = parts10.count > 1 ? String(parts10[1]) : ""

        // Item 13.
        let f13 = field(13).replacingOccurrences(of: " ", with: "")
        guard f13.count == 8, let eobt = FPLTimeOfDay(hhmm: String(f13.suffix(4))) else {
            throw .invalidField(item: 13, text: field(13), reason: "expected aerodrome and EOBT, e.g. EBAW1000")
        }
        plan.departureAerodrome = String(f13.prefix(4))
        plan.eobt = eobt

        // Item 15.
        var tokens15 = FPLText.tokens(field(15))
        guard let head = tokens15.first else {
            throw .invalidField(item: 15, text: field(15), reason: "missing cruising speed and level")
        }
        if let sl = FPLCruisingSpeed.parseSpeedAndLevel(head) {
            plan.cruisingSpeed = sl.speed
            plan.cruisingLevel = sl.level
            tokens15.removeFirst()
        } else if tokens15.count >= 2, let s = FPLCruisingSpeed(text: head), let l = FPLCruisingLevel(text: tokens15[1]) {
            plan.cruisingSpeed = s
            plan.cruisingLevel = l
            tokens15.removeFirst(2)
        } else {
            throw .invalidField(item: 15, text: head, reason: "expected speed and level, e.g. N0105VFR or N0105A025")
        }
        plan.route = tokens15.joined(separator: " ")

        // Item 16.
        var tokens16 = FPLText.tokens(field(16))
        guard let destToken = tokens16.first else {
            throw .invalidField(item: 16, text: field(16), reason: "missing destination and total EET")
        }
        var destAndEET = destToken
        tokens16.removeFirst()
        if destAndEET.count == 4, let next = tokens16.first, next.count == 4, FPLText.allDigits(next) {
            destAndEET += next
            tokens16.removeFirst()
        }
        guard destAndEET.count == 8, let eet = FPLDuration(hhmm: String(destAndEET.suffix(4))) else {
            throw .invalidField(item: 16, text: field(16), reason: "expected destination and total EET, e.g. EBKT0035")
        }
        plan.destinationAerodrome = String(destAndEET.prefix(4))
        plan.totalEET = eet
        plan.alternateAerodromes = tokens16

        // Items 18 and 19.
        plan.otherInformation = FPLItem18Entry.parse(message.content(of: 18) ?? "0")
        plan.supplementary = FPLSupplementaryInformation.parse(message.content(of: 19) ?? "")
        self = plan
    }
}
