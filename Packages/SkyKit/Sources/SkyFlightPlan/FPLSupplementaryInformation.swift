import Foundation

/// Item 19 — supplementary information. It is not normally transmitted to ATC
/// units en route but is kept by the ATS reporting office for alerting and
/// search-and-rescue, so it should always be completed accurately.
public struct FPLSupplementaryInformation: Codable, Hashable, Sendable {
    /// `R/` emergency radio available.
    public enum EmergencyRadio: String, Codable, CaseIterable, Sendable, Identifiable {
        /// UHF 243.0 MHz.
        case uhf = "U"
        /// VHF 121.5 MHz.
        case vhf = "V"
        /// Emergency locator transmitter.
        case elt = "E"
        public var id: String { rawValue }
        public var title: String {
            switch self { case .uhf: "UHF 243.0 MHz"; case .vhf: "VHF 121.5 MHz"; case .elt: "ELT" }
        }
    }

    /// `S/` survival equipment carried.
    public enum SurvivalEquipment: String, Codable, CaseIterable, Sendable, Identifiable {
        case polar = "P", desert = "D", maritime = "M", jungle = "J"
        public var id: String { rawValue }
        public var title: String {
            switch self { case .polar: "Polar"; case .desert: "Desert"; case .maritime: "Maritime"; case .jungle: "Jungle" }
        }
    }

    /// `J/` life-jacket features. Jackets without any of these features cannot
    /// be coded in J/; mention them in the N/ remarks instead.
    public enum LifeJacket: String, Codable, CaseIterable, Sendable, Identifiable {
        /// Equipped with lights.
        case light = "L"
        /// Equipped with fluorescein.
        case fluorescein = "F"
        /// Equipped with a UHF 243.0 MHz radio.
        case uhf = "U"
        /// Equipped with a VHF 121.5 MHz radio.
        case vhf = "V"
        public var id: String { rawValue }
        public var title: String {
            switch self { case .light: "Lights"; case .fluorescein: "Fluorescein"; case .uhf: "UHF radio"; case .vhf: "VHF radio" }
        }
    }

    /// `P/` persons on board.
    public enum PersonsOnBoard: Codable, Hashable, Sendable {
        /// Total number of persons (crew and passengers).
        case count(Int)
        /// "To be notified" — the number is not known at filing time.
        case toBeNotified

        /// `2` or `TBN`.
        public var text: String {
            switch self {
            case .count(let n): return String(FPLText.clamp(n, 0, 999))
            case .toBeNotified: return "TBN"
            }
        }

        public var displayText: String {
            switch self {
            case .count(let n): return "\(n)"
            case .toBeNotified: return "To be notified (TBN)"
            }
        }

        /// Parses `2`, `002` or `TBN`.
        public init?(text: String) {
            let s = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if s == "TBN" { self = .toBeNotified; return }
            guard FPLText.allDigits(s), s.count <= 4, let n = Int(s) else { return nil }
            self = .count(n)
        }
    }

    /// `D/` dinghies.
    public struct Dinghies: Codable, Hashable, Sendable {
        public var number: Int
        /// Total capacity, in persons, of all dinghies.
        public var totalCapacity: Int
        public var covered: Bool
        public var colour: String

        public init(number: Int, totalCapacity: Int, covered: Bool = false, colour: String = "") {
            self.number = number
            self.totalCapacity = totalCapacity
            self.covered = covered
            self.colour = colour
        }

        /// `2 8 C YELLOW` (number, capacity, `C` when covered, colour), as in the
        /// Doc 4444 examples.
        public var text: String {
            var parts = [String(FPLText.clamp(number, 0, 99)), String(FPLText.clamp(totalCapacity, 0, 999))]
            if covered { parts.append("C") }
            let c = FPLText.freeText(colour)
            if !c.isEmpty { parts.append(c) }
            return parts.joined(separator: " ")
        }

        public var displayText: String {
            "\(number) dinghies, \(totalCapacity) persons" + (covered ? ", covered" : "") + (colour.isEmpty ? "" : ", \(colour)")
        }
    }

    /// `E/` fuel endurance.
    public var endurance: FPLDuration?
    /// `P/` persons on board.
    public var personsOnBoard: PersonsOnBoard?
    /// `R/` emergency radios available.
    public var emergencyRadios: Set<EmergencyRadio>
    /// `S/` survival equipment carried.
    public var survivalEquipment: Set<SurvivalEquipment>
    /// `J/` life-jacket features.
    public var lifeJackets: Set<LifeJacket>
    /// `D/` dinghies, if carried.
    public var dinghies: Dinghies?
    /// `A/` colour of the aircraft and significant markings, e.g. "WHITE BLUE".
    public var aircraftColourAndMarkings: String
    /// `N/` other remarks for search and rescue.
    public var remarks: String
    /// `C/` name of the pilot-in-command.
    public var pilotInCommand: String

    public init(endurance: FPLDuration? = nil, personsOnBoard: PersonsOnBoard? = nil,
                emergencyRadios: Set<EmergencyRadio> = [], survivalEquipment: Set<SurvivalEquipment> = [],
                lifeJackets: Set<LifeJacket> = [], dinghies: Dinghies? = nil,
                aircraftColourAndMarkings: String = "", remarks: String = "", pilotInCommand: String = "") {
        self.endurance = endurance
        self.personsOnBoard = personsOnBoard
        self.emergencyRadios = emergencyRadios
        self.survivalEquipment = survivalEquipment
        self.lifeJackets = lifeJackets
        self.dinghies = dinghies
        self.aircraftColourAndMarkings = aircraftColourAndMarkings
        self.remarks = remarks
        self.pilotInCommand = pilotInCommand
    }

    /// Letters for a set, in the order of the ICAO form.
    static func letters<T: CaseIterable & RawRepresentable & Hashable>(_ set: Set<T>) -> String where T.RawValue == String {
        T.allCases.filter { set.contains($0) }.map(\.rawValue).joined()
    }

    /// `R/VE` style letter group text, e.g. "VE".
    public var emergencyRadioLetters: String { Self.letters(emergencyRadios) }
    public var survivalEquipmentLetters: String { Self.letters(survivalEquipment) }
    public var lifeJacketLetters: String { Self.letters(lifeJackets) }

    /// The item 19 field text: `E/0430 P/2 R/VE A/WHITE BLUE C/DUPONT`
    /// (elements in form order E P R S J D A N C; empty elements omitted).
    public var text: String {
        var parts: [String] = []
        if let e = endurance { parts.append("E/" + e.hhmm) }
        if let p = personsOnBoard { parts.append("P/" + p.text) }
        if !emergencyRadios.isEmpty { parts.append("R/" + emergencyRadioLetters) }
        if !survivalEquipment.isEmpty { parts.append("S/" + survivalEquipmentLetters) }
        if !lifeJackets.isEmpty { parts.append("J/" + lifeJacketLetters) }
        if let d = dinghies { parts.append("D/" + d.text) }
        for (prefix, value) in [("A/", aircraftColourAndMarkings), ("N/", remarks), ("C/", pilotInCommand)] {
            let t = FPLText.freeText(value)
            if !t.isEmpty { parts.append(prefix + t) }
        }
        return parts.joined(separator: " ")
    }

    /// True when nothing would be transmitted.
    public var isEmpty: Bool { text.isEmpty }

    /// Parses item 19 text. Unknown elements are ignored; tokens that do not
    /// start a new `X/` element continue the previous one (so "A/WHITE BLUE"
    /// keeps both words).
    public static func parse(_ text: String) -> FPLSupplementaryInformation {
        var elements: [(key: Character, value: String)] = []
        for token in FPLText.tokens(text.uppercased()) {
            let chars = Array(token)
            if chars.count >= 2, chars[1] == "/", "EPRSJDANC".contains(chars[0]) {
                elements.append((chars[0], String(chars.dropFirst(2))))
            } else if !elements.isEmpty {
                let i = elements.count - 1
                elements[i].value = elements[i].value.isEmpty ? token : elements[i].value + " " + token
            }
        }
        var info = FPLSupplementaryInformation()
        func append(_ current: String, _ new: String) -> String {
            current.isEmpty ? new : (new.isEmpty ? current : current + " " + new)
        }
        for (key, value) in elements {
            let compact = value.replacingOccurrences(of: " ", with: "")
            switch key {
            case "E": info.endurance = FPLDuration(hhmm: compact)
            case "P": info.personsOnBoard = PersonsOnBoard(text: compact)
            case "R": info.emergencyRadios = Set(compact.compactMap { EmergencyRadio(rawValue: String($0)) })
            case "S": info.survivalEquipment = Set(compact.compactMap { SurvivalEquipment(rawValue: String($0)) })
            case "J": info.lifeJackets = Set(compact.compactMap { LifeJacket(rawValue: String($0)) })
            case "D": info.dinghies = parseDinghies(value)
            case "A": info.aircraftColourAndMarkings = append(info.aircraftColourAndMarkings, value)
            case "N": info.remarks = append(info.remarks, value)
            case "C": info.pilotInCommand = append(info.pilotInCommand, value)
            default: break
            }
        }
        return info
    }

    private static func parseDinghies(_ value: String) -> Dinghies? {
        var tokens = FPLText.tokens(value)
        guard let first = tokens.first, FPLText.allDigits(first), first.count <= 3, let n = Int(first) else { return nil }
        tokens.removeFirst()
        var capacity = 0
        if let c = tokens.first, FPLText.allDigits(c), c.count <= 4, let v = Int(c) { capacity = v; tokens.removeFirst() }
        var covered = false
        if tokens.first == "C" { covered = true; tokens.removeFirst() }
        return Dinghies(number: n, totalCapacity: capacity, covered: covered, colour: tokens.joined(separator: " "))
    }
}
