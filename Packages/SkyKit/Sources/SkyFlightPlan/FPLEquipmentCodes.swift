import Foundation

/// Decoding tables for the ICAO 2012 equipment designators of item 10a
/// (COM/NAV/approach), item 10b (surveillance) and item 18 `PBN/`.
///
/// Descriptions follow Doc 4444 Appendix 2. The `P1`–`P9` designators were
/// added by later amendments (RCP specifications); check the current edition
/// of Doc 4444 if you rely on them.
public enum FPLEquipmentCodes {
    /// Item 10a designators.
    public static let comNavDescriptions: [String: String] = [
        "N": "No COM/NAV/approach aid equipment for the route, or unserviceable",
        "S": "Standard equipment: VHF RTF, VOR and ILS",
        "A": "GBAS landing system",
        "B": "LPV (APV with SBAS)",
        "C": "LORAN C",
        "D": "DME",
        "E1": "FMC WPR ACARS",
        "E2": "D-FIS ACARS",
        "E3": "PDC ACARS",
        "F": "ADF",
        "G": "GNSS",
        "H": "HF RTF",
        "I": "Inertial navigation",
        "J1": "CPDLC ATN VDL Mode 2",
        "J2": "CPDLC FANS 1/A HFDL",
        "J3": "CPDLC FANS 1/A VDL Mode A",
        "J4": "CPDLC FANS 1/A VDL Mode 2",
        "J5": "CPDLC FANS 1/A SATCOM (INMARSAT)",
        "J6": "CPDLC FANS 1/A SATCOM (MTSAT)",
        "J7": "CPDLC FANS 1/A SATCOM (Iridium)",
        "K": "MLS",
        "L": "ILS",
        "M1": "ATC SATVOICE (INMARSAT)",
        "M2": "ATC SATVOICE (MTSAT)",
        "M3": "ATC SATVOICE (Iridium)",
        "O": "VOR",
        "P1": "RCP designator (see current Doc 4444)",
        "P2": "RCP designator (see current Doc 4444)",
        "P3": "RCP designator (see current Doc 4444)",
        "P4": "Reserved for RCP",
        "P5": "Reserved for RCP",
        "P6": "Reserved for RCP",
        "P7": "Reserved for RCP",
        "P8": "Reserved for RCP",
        "P9": "Reserved for RCP",
        "R": "PBN approved (capabilities in PBN/)",
        "T": "TACAN",
        "U": "UHF RTF",
        "V": "VHF RTF",
        "W": "RVSM approved",
        "X": "MNPS / NAT HLA approved",
        "Y": "VHF with 8.33 kHz channel spacing",
        "Z": "Other equipment or capabilities (specify in COM/, NAV/ or DAT/)",
    ]

    /// Item 10b designators.
    public static let surveillanceDescriptions: [String: String] = [
        "N": "No surveillance equipment for the route, or unserviceable",
        "A": "Transponder Mode A (4 digits, 4096 codes)",
        "C": "Transponder Mode A and Mode C",
        "E": "Transponder Mode S with aircraft identification, pressure-altitude and extended squitter (ADS-B)",
        "H": "Transponder Mode S with aircraft identification, pressure-altitude and enhanced surveillance",
        "I": "Transponder Mode S with aircraft identification, without pressure-altitude",
        "L": "Transponder Mode S with aircraft identification, pressure-altitude, extended squitter (ADS-B) and enhanced surveillance",
        "P": "Transponder Mode S with pressure-altitude, without aircraft identification",
        "S": "Transponder Mode S with aircraft identification and pressure-altitude",
        "X": "Transponder Mode S without aircraft identification or pressure-altitude",
        "B1": "ADS-B 'out' on 1090 MHz",
        "B2": "ADS-B 'out' and 'in' on 1090 MHz",
        "U1": "ADS-B 'out' using UAT",
        "U2": "ADS-B 'out' and 'in' using UAT",
        "V1": "ADS-B 'out' using VDL Mode 4",
        "V2": "ADS-B 'out' and 'in' using VDL Mode 4",
        "D1": "ADS-C with FANS 1/A capabilities",
        "G1": "ADS-C with ATN capabilities",
    ]

    /// SSR transponder designators of item 10b (normally only one is filed).
    public static let transponderDesignators: Set<String> = ["A", "C", "E", "H", "I", "L", "P", "S", "X"]

    /// Item 18 PBN/ descriptors.
    public static let pbnDescriptions: [String: String] = [
        "A1": "RNAV 10 (RNP 10)",
        "B1": "RNAV 5 all permitted sensors",
        "B2": "RNAV 5 GNSS",
        "B3": "RNAV 5 DME/DME",
        "B4": "RNAV 5 VOR/DME",
        "B5": "RNAV 5 INS or IRS",
        "B6": "RNAV 5 LORAN C",
        "C1": "RNAV 2 all permitted sensors",
        "C2": "RNAV 2 GNSS",
        "C3": "RNAV 2 DME/DME",
        "C4": "RNAV 2 DME/DME/IRU",
        "D1": "RNAV 1 all permitted sensors",
        "D2": "RNAV 1 GNSS",
        "D3": "RNAV 1 DME/DME",
        "D4": "RNAV 1 DME/DME/IRU",
        "L1": "RNP 4",
        "O1": "Basic RNP 1 all permitted sensors",
        "O2": "Basic RNP 1 GNSS",
        "O3": "Basic RNP 1 DME/DME",
        "O4": "Basic RNP 1 DME/DME/IRU",
        "S1": "RNP APCH",
        "S2": "RNP APCH with BARO-VNAV",
        "T1": "RNP AR APCH with RF",
        "T2": "RNP AR APCH without RF",
    ]

    /// Splits item 10a into designators: `SDFGY` → S D F G Y, `SE2J3` → S E2 J3.
    public static func splitComNav(_ text: String) -> [String] {
        split(FPLText.code(text), twoCharacterPrefixes: "EJMP")
    }

    /// Splits item 10b into designators: `EB1` → E B1, `SB2U1` → S B2 U1.
    public static func splitSurveillance(_ text: String) -> [String] {
        split(FPLText.code(text), twoCharacterPrefixes: "BUVDG")
    }

    /// Splits PBN/ into two-character descriptors: `B2D2S1` → B2 D2 S1.
    public static func splitPBN(_ text: String) -> [String] {
        let c = Array(FPLText.code(text))
        return stride(from: 0, to: c.count, by: 2).map { String(c[$0..<min($0 + 2, c.count)]) }
    }

    /// "S — Standard equipment: …" lines for item 10a.
    public static func describeComNav(_ text: String) -> [String] {
        splitComNav(text).map { "\($0) — \(comNavDescriptions[$0] ?? "unknown designator")" }
    }

    /// "S — Transponder Mode S …" lines for item 10b.
    public static func describeSurveillance(_ text: String) -> [String] {
        splitSurveillance(text).map { "\($0) — \(surveillanceDescriptions[$0] ?? "unknown designator")" }
    }

    /// "B2 — RNAV 5 GNSS" lines for PBN/.
    public static func describePBN(_ text: String) -> [String] {
        splitPBN(text).map { "\($0) — \(pbnDescriptions[$0] ?? "unknown descriptor")" }
    }

    private static func split(_ s: String, twoCharacterPrefixes: String) -> [String] {
        let c = Array(s)
        var out: [String] = []
        var i = 0
        while i < c.count {
            if twoCharacterPrefixes.contains(c[i]), i + 1 < c.count, FPLText.isDigit(c[i + 1]) {
                out.append(String(c[i...(i + 1)]))
                i += 2
            } else {
                out.append(String(c[i]))
                i += 1
            }
        }
        return out
    }
}
