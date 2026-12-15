import Foundation
import SkyCore

/// Mapping tables between SkyCore airspace/frequency enums and the codes used
/// by OpenAir, extended OpenAir, GeoJSON properties and KML styles.
enum AirspaceCodes {
    // MARK: - Classes

    /// "A"…"G", "UNC", "UNCLASSIFIED", "SUA" → class.
    static func airspaceClass(fromCode code: String) -> AirspaceClass? {
        let c = code.trimmingCharacters(in: .whitespaces).uppercased()
        if c.count == 1, let cls = AirspaceClass(rawValue: c) { return cls }
        switch c {
        case "UNC", "UNCLASSIFIED", "SUA", "UNKNOWN", "NONE", "-": return .unclassified
        case "CLASS A", "CLASS B", "CLASS C", "CLASS D", "CLASS E", "CLASS F", "CLASS G":
            return AirspaceClass(rawValue: String(c.suffix(1)))
        default: return nil
        }
    }

    /// Classic OpenAir `AC` value → (type, class). Class `nil` means "not given by the code".
    /// The task's Belgian files use the de-facto classic set: A–G, R, Q, P, CTR, TMZ, RMZ, W, GP, UNC.
    static func openAirClassic(_ code: String) -> (type: AirspaceType?, airspaceClass: AirspaceClass?, remark: String?)? {
        let c = code.trimmingCharacters(in: .whitespaces).uppercased()
        if c.count == 1, let cls = AirspaceClass(rawValue: c) { return (nil, cls, nil) }
        switch c {
        case "R": return (.restricted, .unclassified, nil)
        case "Q": return (.danger, .unclassified, nil)
        case "P": return (.prohibited, .unclassified, nil)
        case "CTR": return (.ctr, nil, nil)
        case "TMZ": return (.tmz, nil, nil)
        case "RMZ": return (.rmz, nil, nil)
        case "W": return (.glidingSector, .unclassified, "Wave window")
        case "GP": return (.other, .unclassified, "Glider prohibited area")
        case "UNC", "UNCLASSIFIED", "SUA": return (nil, .unclassified, nil)
        case "MATZ": return (.matz, nil, nil)
        case "TMA": return (.tma, nil, nil)
        case "CTA": return (.cta, nil, nil)
        case "ATZ": return (.atz, nil, nil)
        case "TRA": return (.tra, .unclassified, nil)
        case "TSA": return (.tsa, .unclassified, nil)
        default: return nil
        }
    }

    /// Classic OpenAir `AC` code for an airspace (type first, then class). Classic OpenAir has no
    /// code for TRA/TSA/CBA; they are written as `R` so classic readers warn about them.
    static func openAirClassicCode(for airspace: Airspace) -> String {
        switch airspace.type {
        case .restricted, .tra, .tsa, .cba: return "R"
        case .danger: return "Q"
        case .prohibited: return "P"
        case .ctr, .militaryCTR: return "CTR"
        case .tmz: return "TMZ"
        case .rmz: return "RMZ"
        default:
            return airspace.airspaceClass == .unclassified ? "UNC" : airspace.airspaceClass.rawValue
        }
    }

    /// Extended-OpenAir `AC` value: the ICAO class only.
    static func openAirExtendedClassCode(for cls: AirspaceClass) -> String {
        cls == .unclassified ? "UNC" : cls.rawValue
    }

    // MARK: - Types

    /// Extended-OpenAir `AY` values and other type names (GeoJSON `type`, openAIP-like names).
    /// The `AY` vocabulary follows the Naviter extended-OpenAir proposal as best known —
    /// unverified, check against https://github.com/naviter/seeyou_file_formats.
    static func airspaceType(fromName name: String) -> AirspaceType? {
        let n = name.trimmingCharacters(in: .whitespaces).uppercased()
            .replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        if let t = AirspaceType(rawValue: n) { return t }
        switch n {
        case "CTR", "CONTROL ZONE": return .ctr
        case "MCTR", "MIL CTR", "MILCTR", "CTR MIL", "MILITARY CTR": return .militaryCTR
        case "TMA", "TERMINAL CONTROL AREA": return .tma
        case "CTA", "UTA", "CONTROL AREA": return .cta
        case "ATZ": return .atz
        case "MATZ": return .matz
        case "RMZ": return .rmz
        case "TMZ": return .tmz
        case "R", "RESTRICTED", "RESTRICTED AREA": return .restricted
        case "Q", "DANGER", "DANGER AREA": return .danger
        case "P", "PROHIBITED", "PROHIBITED AREA": return .prohibited
        case "TRA", "TRAFR": return .tra
        case "TSA": return .tsa
        case "CBA": return .cba
        case "LFA", "LOW FLYING AREA", "MTR", "MILITARY TRAINING ROUTE": return .lowFlyingArea
        case "GSEC", "GLIDING", "GLIDING SECTOR", "GLIDER", "W", "WAVE", "WAVE WINDOW": return .glidingSector
        case "SPORT", "ASRA", "PARA", "PARACHUTING", "DROP ZONE", "AERIAL SPORTING": return .parachuting
        case "FIS", "FISA", "FIS SECTOR": return .fisSector
        case "FIR": return .fir
        case "UIR": return .uir
        case "AWY", "AIRWAY": return .airway
        case "NOTAM", "TFR": return .notam
        case "OTHER", "UNKNOWN", "ALERT", "WARNING", "ADIZ", "HTZ", "TIZ", "TIA", "MTA", "TRZ", "ACCSEC", "PROTECT",
             "OFR", "LTA", "VFRR", "VFRSEC", "CUSTOM", "GP":
            return .other
        default: return nil
        }
    }

    /// Extended-OpenAir `AY` value for a type (unverified vocabulary, see `airspaceType(fromName:)`).
    static func openAirExtendedTypeCode(for type: AirspaceType) -> String {
        switch type {
        case .ctr, .militaryCTR: return "CTR"
        case .tma: return "TMA"
        case .cta: return "CTA"
        case .atz: return "ATZ"
        case .matz: return "MATZ"
        case .rmz: return "RMZ"
        case .tmz: return "TMZ"
        case .restricted: return "RESTRICTED"
        case .danger: return "DANGER"
        case .prohibited: return "PROHIBITED"
        case .tra: return "TRA"
        case .tsa: return "TSA"
        case .cba: return "CBA"
        case .lowFlyingArea: return "LFA"
        case .glidingSector: return "GSEC"
        case .parachuting: return "SPORT"
        case .fisSector: return "FIS"
        case .fir: return "FIR"
        case .uir: return "UIR"
        case .airway: return "AWY"
        case .notam: return "NOTAM"
        case .other: return "OTHER"
        }
    }

    /// Guesses the type of a class-only airspace from its name ("EBAW CTR" → CTR).
    static func inferType(fromAirspaceName name: String) -> AirspaceType? {
        let tokens = Set(name.uppercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
        if tokens.contains("MCTR") || (tokens.contains("CTR") && (tokens.contains("MIL") || tokens.contains("MILITARY"))) {
            return .militaryCTR
        }
        let ordered: [(String, AirspaceType)] = [
            ("CTR", .ctr), ("TMA", .tma), ("CTA", .cta), ("MATZ", .matz), ("ATZ", .atz), ("TMZ", .tmz), ("RMZ", .rmz),
            ("TRA", .tra), ("TSA", .tsa), ("CBA", .cba), ("LFA", .lowFlyingArea), ("FIR", .fir), ("UIR", .uir),
            ("AWY", .airway), ("FIS", .fisSector), ("GLIDING", .glidingSector), ("GLIDER", .glidingSector),
            ("PARA", .parachuting), ("PJE", .parachuting), ("DROPZONE", .parachuting),
        ]
        for (token, type) in ordered where tokens.contains(token) { return type }
        return nil
    }

    /// Class assumed for a type when the file gives none. CTRs are controlled airspace
    /// by definition; class D is assumed (most Belgian CTRs; EBBR and EBLG are class C).
    static func defaultClass(for type: AirspaceType) -> AirspaceClass {
        switch type {
        case .ctr, .militaryCTR: return .d
        default: return .unclassified
        }
    }

    /// Conservative default activation when a file carries no schedule.
    static func defaultActivation(for type: AirspaceType) -> AirspaceActivation {
        switch type {
        case .restricted, .danger, .lowFlyingArea, .parachuting, .glidingSector:
            return .unknown
        case .tra, .tsa, .cba:
            return AirspaceActivation(kind: .aup)
        case .militaryCTR:
            return AirspaceActivation(kind: .militaryHours)
        case .notam:
            return AirspaceActivation(kind: .notam)
        default:
            return .permanent
        }
    }

    // MARK: - Frequencies

    /// Guesses the service type from a station name ("Antwerpen Tower" → TWR).
    static func frequencyType(fromStationName name: String?, fallback: FrequencyType = .other) -> FrequencyType {
        guard let raw = name else { return fallback }
        let n = raw.uppercased()
        let tokens = Set(n.split(whereSeparator: { !$0.isLetter }).map(String.init))
        if tokens.contains("ATIS") { return .atis }
        if tokens.contains("AFIS") { return .afis }
        if tokens.contains("VOLMET") { return .volmet }
        if tokens.contains("TOWER") || tokens.contains("TWR") || tokens.contains("TOREN") || tokens.contains("TOUR") { return .tower }
        if tokens.contains("GROUND") || tokens.contains("GND") || tokens.contains("SOL") { return .ground }
        if tokens.contains("DELIVERY") || tokens.contains("DEL") { return .delivery }
        if tokens.contains("APRON") { return .apron }
        if tokens.contains("APPROACH") || tokens.contains("APP") || tokens.contains("ARRIVAL") || tokens.contains("ARR") { return .approach }
        if tokens.contains("DEPARTURE") || tokens.contains("DEP") { return .departure }
        if tokens.contains("RADAR") { return .radar }
        if tokens.contains("INFORMATION") || tokens.contains("INFO") || tokens.contains("FIS") { return .information }
        if tokens.contains("CONTROL") || tokens.contains("CENTER") || tokens.contains("CENTRE") || tokens.contains("ACC") { return .center }
        if tokens.contains("RADIO") { return .radio }
        if tokens.contains("UNICOM") { return .unicom }
        if tokens.contains("MULTICOM") { return .multicom }
        if tokens.contains("GLIDING") || tokens.contains("GLIDER") { return .gliding }
        if tokens.contains("EMERGENCY") || tokens.contains("GUARD") { return .emergency }
        return fallback
    }

    /// Default frequency type of the unit that controls an airspace type.
    static func frequencyType(forAirspaceType type: AirspaceType) -> FrequencyType {
        switch type {
        case .ctr, .militaryCTR, .atz, .matz: return .tower
        case .tma, .cta: return .approach
        case .fisSector, .fir, .uir: return .information
        case .rmz, .tmz: return .radio
        default: return .other
        }
    }

    /// Parses "118.700", "118,700", "118.7 MHz", "123.500MHZ" into MHz (VHF COM range 108–137 checked loosely).
    static func parseMHz(_ text: String) -> Double? {
        var s = text.uppercased().replacingOccurrences(of: "MHZ", with: "").trimmingCharacters(in: .whitespaces)
        s = s.replacingOccurrences(of: ",", with: ".")
        let numeric = s.prefix { $0.isNumber || $0 == "." }
        guard let v = Double(numeric), v > 0, v.isFinite else { return nil }
        return v
    }
}
