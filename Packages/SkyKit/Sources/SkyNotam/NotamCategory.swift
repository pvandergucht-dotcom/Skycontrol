import Foundation
import SkyCore

/// UI grouping of NOTAMs.
public enum NotamCategory: String, Codable, Sendable, CaseIterable, Comparable {
    case aerodrome
    case runwayTaxiway
    case airspaceWarnings
    case navigationAids
    case obstacles
    case communicationsServices
    case other

    /// Section title, e.g. "Airspace & warnings".
    public var title: String {
        switch self {
        case .aerodrome: "Aerodrome"
        case .runwayTaxiway: "Runways & taxiways"
        case .airspaceWarnings: "Airspace & warnings"
        case .navigationAids: "Navigation aids"
        case .obstacles: "Obstacles"
        case .communicationsServices: "Communications & services"
        case .other: "Other"
        }
    }

    /// Suggested SF Symbol name for list rows.
    public var systemImageName: String {
        switch self {
        case .aerodrome: "building.2"
        case .runwayTaxiway: "road.lanes"
        case .airspaceWarnings: "exclamationmark.triangle"
        case .navigationAids: "antenna.radiowaves.left.and.right"
        case .obstacles: "building.columns"
        case .communicationsServices: "headphones"
        case .other: "doc.text"
        }
    }

    /// Order in briefing lists (airspace first — the most safety-relevant for VFR en route).
    public var sortOrder: Int {
        switch self {
        case .airspaceWarnings: 0
        case .runwayTaxiway: 1
        case .aerodrome: 2
        case .obstacles: 3
        case .navigationAids: 4
        case .communicationsServices: 5
        case .other: 6
        }
    }

    public static func < (a: NotamCategory, b: NotamCategory) -> Bool { a.sortOrder < b.sortOrder }

    /// Category of a Q-code subject (letters 2–3); nil for plain language (`XX`) or unknown letters.
    public static func category(forSubject subject: String, scope: NotamScope = []) -> NotamCategory? {
        let s = subject.uppercased()
        guard let first = s.first, s != "XX" else { return nil }
        switch first {
        case "M": return .runwayTaxiway
        case "L", "F": return .aerodrome
        case "A", "R", "W": return .airspaceWarnings
        case "N", "I", "G": return .navigationAids
        case "C", "S": return .communicationsServices
        case "O": return ["OB", "OL"].contains(s) ? .obstacles : .other
        case "P": return scope.contains(.aerodrome) ? .aerodrome : .other
        case "K": return .other
        default: return nil
        }
    }

    // MARK: - Heuristics for plain-language NOTAMs

    static let obstacleWords: Set<String> = ["OBST", "OBSTACLE", "OBSTACLES", "CRANE", "CRANES", "MAST", "CHIMNEY", "TURBINE", "TURBINES", "ANTENNA"]
    static let airspaceWords: Set<String> = [
        "PJE", "PARACHUTE", "PARACHUTING", "TRA", "TSA", "CBA", "RESTRICTED", "DANGER", "PROHIBITED", "UAS", "UAV", "RPAS",
        "DRONE", "DRONES", "EXER", "EXERCISE", "AEROBATIC", "AEROBATICS", "BALLOON", "GLIDER", "GLIDING", "WINCH", "FIRING",
        "CTR", "TMA", "ATZ", "RMZ", "TMZ", "AIRSPACE", "DISPLAY",
    ]
    static let runwayWords: Set<String> = ["RWY", "TWY", "APN", "APRON", "THR", "DTHR", "TORA", "TODA", "LDA", "ASDA", "STAND", "STANDS"]
    static let navaidWords: Set<String> = ["VOR", "DME", "NDB", "ILS", "LOC", "GP", "GNSS", "GPS", "TACAN", "VORTAC", "RNAV", "RNP"]
    static let commsWords: Set<String> = ["FREQ", "ATIS", "TWR", "APP", "AFIS", "ACC", "FIS", "ATC", "MHZ", "RADAR", "SSR"]
    static let aerodromeWords: Set<String> = ["AD", "AERODROME", "AIRPORT", "AP", "FUEL", "PPR", "CUSTOMS", "LGT", "PAPI", "HOURS", "HR", "FIRE"]

    static func words(_ text: String) -> Set<String> {
        Set(NotamTextDecoder.tokenize(text.uppercased()).filter(\.isWord).flatMap { t in
            [t.text] + t.text.split(separator: "/").map(String.init)
        })
    }

    /// Category guessed from the text of item E.
    static func heuristic(for text: String) -> NotamCategory {
        let w = words(text)
        if !w.isDisjoint(with: obstacleWords) { return .obstacles }
        if !w.isDisjoint(with: airspaceWords) { return .airspaceWarnings }
        if !w.isDisjoint(with: runwayWords) { return .runwayTaxiway }
        if !w.isDisjoint(with: navaidWords) { return .navigationAids }
        if !w.isDisjoint(with: commsWords) { return .communicationsServices }
        if !w.isDisjoint(with: aerodromeWords) { return .aerodrome }
        return .other
    }

    /// A title guessed from item E for NOTAMs without a usable Q-code.
    static func heuristicTitle(for text: String) -> String? {
        let w = words(text)
        let closed = w.contains("CLSD") || w.contains("CLOSED")
        if w.contains("RWY") && closed { return "Runway closed" }
        if w.contains("TWY") && closed { return "Taxiway closed" }
        if w.contains("AD") && closed { return "Aerodrome closed" }
        if w.contains("PJE") || w.contains("PARACHUTE") { return "Parachute jumping" }
        if !w.isDisjoint(with: ["CRANE", "CRANES"]) { return "Crane" }
        if !w.isDisjoint(with: obstacleWords) { return "Obstacle" }
        if !w.isDisjoint(with: ["UAS", "UAV", "RPAS", "DRONE", "DRONES"]) { return "Unmanned aircraft" }
        if w.contains("U/S") || w.contains("UNSERVICEABLE") { return "Facility unserviceable" }
        return nil
    }
}

extension Notam {
    /// UI category from the Q-code subject, else from keywords in item E.
    public var category: NotamCategory {
        if let s = qLine?.subjectCode, let c = NotamCategory.category(forSubject: s, scope: qLine?.scope ?? []) { return c }
        return NotamCategory.heuristic(for: text)
    }

    /// True for checklist NOTAMs (`QKKKK`, traffic/purpose/scope `K`).
    public var isChecklist: Bool {
        guard let q = qLine else { return false }
        return q.subjectCode == "KK" || q.traffic == .checklist || q.purpose == .checklist || q.scope == .checklist
    }

    /// True when the Q-line limits the NOTAM to IFR traffic only.
    public var isIFROnly: Bool { qLine?.traffic == .ifr }

    /// True when item A names the FIR (e.g. "EBBU") rather than an aerodrome.
    public var isFIRLocation: Bool {
        guard let first = locations.first else { return false }
        if let fir = qLine?.fir { return locations.allSatisfy { $0 == fir } }
        return ["EBBU", "EBUR"].contains(first)
    }

    /// One line for lists: "EBAW · Runway closed — Runway 11/29 closed due to work in progress".
    public func summaryLine(maxLength: Int = 110) -> String {
        var head = title
        if !isFIRLocation, !locations.isEmpty { head = "\(locationsText) · \(head)" }
        if category == .airspaceWarnings || category == .obstacles, !verticalLimitsText.isEmpty {
            head += " (\(verticalLimitsText))"
        }
        let firstLine = readableText.split(separator: "\n").first.map(String.init) ?? ""
        guard !firstLine.isEmpty else { return head }
        let line = "\(head) — \(firstLine)"
        guard line.count > maxLength, maxLength > 1 else { return line }
        return String(line.prefix(maxLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// `summaryLine(maxLength: 110)`.
    public var summary: String { summaryLine() }
}
