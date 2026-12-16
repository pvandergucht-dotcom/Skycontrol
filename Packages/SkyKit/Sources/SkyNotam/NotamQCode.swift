import Foundation
import SkyCore

/// Decoding of the five-letter ICAO NOTAM code (`QRTCA` → "Temporary restricted
/// area" + "activated").
///
/// Tables follow the ICAO NOTAM Code (PANS-AIM, Doc 10066 / Doc 8126 appendix
/// and Doc 8400). They cover the subjects and conditions in general use; the
/// wording is lightly shortened for display. Unverified against the latest ICAO
/// amendment — the raw NOTAM text always remains the authoritative source.
public enum NotamQCode {
    /// A decoded Q-code.
    public struct Decoded: Hashable, Sendable {
        /// Second + third letters, e.g. "RT".
        public var subjectCode: String
        /// Fourth + fifth letters, e.g. "CA".
        public var conditionCode: String
        /// English subject, e.g. "Temporary restricted area"; nil when unknown.
        public var subject: String?
        /// English condition, e.g. "activated"; nil when unknown.
        public var condition: String?

        /// "Temporary restricted area activated", "Runway closed", "VOR unserviceable".
        /// Unknown parts fall back to the code letters; plain-language conditions read "(see text)".
        public var title: String {
            let s = subject ?? (subjectCode == "XX" ? "NOTAM" : "Subject \(subjectCode)")
            switch conditionCode {
            case "XX": return "\(s) (see text)"
            case "TT": return "\(s) — trigger NOTAM"
            default:
                if let c = condition { return "\(s) \(c)" }
                return conditionCode.isEmpty ? s : "\(s) (condition \(conditionCode))"
            }
        }

        /// Short subject label for map captions, e.g. "PJE / paragliding".
        public var shortSubject: String {
            NotamQCode.shortSubjects[subjectCode] ?? subject ?? (subjectCode == "XX" ? "NOTAM" : subjectCode)
        }

        /// True when both letters pairs were found in the tables (or are plain-language `XX`).
        public var isFullyDecoded: Bool {
            (subject != nil || subjectCode == "XX") && (condition != nil || ["XX", "TT"].contains(conditionCode))
        }
    }

    /// Decodes a full code ("QRTCA", "rtca", "QOBCE", truncated "QRTC"). Returns nil
    /// when fewer than two subject letters remain.
    public static func decode(_ code: String) -> Decoded? {
        var c = code.uppercased().filter(\.isNotamLetter)
        // No subject starts with Q, so a leading Q is always the code's "Q" prefix
        // (also in a truncated "QRTC", which must read subject RT, not QR).
        if (c.first == "Q" && c.count >= 3) || c.count == 5 { c = String(c.dropFirst()) }
        guard c.count >= 2 else { return nil }
        let chars = Array(c)
        let subj = String(chars[0...1])
        let cond = chars.count >= 4 ? String(chars[2...3]) : ""
        return Decoded(subjectCode: subj, conditionCode: cond, subject: subjects[subj], condition: conditions[cond])
    }

    /// English name of a subject (letters 2–3), e.g. "MR" → "Runway".
    public static func subjectName(_ subjectCode: String) -> String? { subjects[subjectCode.uppercased()] }

    /// English text of a condition (letters 4–5), e.g. "LC" → "closed".
    public static func conditionName(_ conditionCode: String) -> String? { conditions[conditionCode.uppercased()] }

    /// Subjects (second and third letters).
    public static let subjects: [String: String] = [
        // A — Airspace organisation (ATM)
        "AA": "Minimum altitude", "AC": "Control zone", "AD": "Air defence identification zone",
        "AE": "Control area", "AF": "Flight information region", "AH": "Upper control area",
        "AL": "Minimum usable flight level", "AN": "Area navigation route", "AO": "Oceanic control area",
        "AP": "Reporting point", "AR": "ATS route", "AT": "Terminal control area",
        "AU": "Upper flight information region", "AV": "Upper advisory area", "AX": "Significant point",
        "AZ": "Aerodrome traffic zone",
        // C — Communications and surveillance (CNS)
        "CA": "Air/ground facility", "CB": "ADS-B", "CC": "ADS-C", "CD": "CPDLC",
        "CE": "En-route surveillance radar", "CG": "Ground controlled approach system (GCA)",
        "CL": "Selective calling system (SELCAL)", "CM": "Surface movement radar",
        "CP": "Precision approach radar (PAR)", "CR": "Surveillance radar element of PAR",
        "CS": "Secondary surveillance radar (SSR)", "CT": "Terminal area surveillance radar",
        // F — Facilities and services (AGA)
        "FA": "Aerodrome", "FB": "Friction measuring device", "FC": "Ceiling measurement equipment",
        "FD": "Docking system", "FE": "Oxygen", "FF": "Fire fighting and rescue", "FG": "Ground movement control",
        "FH": "Helicopter alighting area/platform", "FI": "Aircraft de-icing", "FJ": "Oils",
        "FL": "Landing direction indicator", "FM": "Meteorological service", "FO": "Fog dispersal system",
        "FP": "Heliport", "FS": "Snow removal equipment", "FT": "Transmissometer", "FU": "Fuel availability",
        "FW": "Wind direction indicator", "FZ": "Customs/immigration",
        // G — GNSS services
        "GA": "GNSS airfield-specific operations", "GW": "GNSS area-wide operations",
        // I — ILS / MLS
        "IC": "Instrument landing system (ILS)", "ID": "DME associated with ILS", "IG": "ILS glide path",
        "II": "ILS inner marker", "IL": "ILS localizer", "IM": "ILS middle marker",
        "IN": "Localizer (not associated with ILS)", "IO": "ILS outer marker", "IS": "ILS category I",
        "IT": "ILS category II", "IU": "ILS category III", "IW": "Microwave landing system (MLS)",
        "IX": "Locator, outer (ILS)", "IY": "Locator, middle (ILS)",
        // L — Lighting facilities
        "LA": "Approach lighting system", "LB": "Aerodrome beacon", "LC": "Runway centre line lights",
        "LD": "Landing direction indicator lights", "LE": "Runway edge lights", "LF": "Sequenced flashing lights",
        "LG": "Pilot-controlled lighting", "LH": "High intensity runway lights", "LI": "Runway end identifier lights",
        "LJ": "Runway alignment indicator lights", "LK": "Category II components of approach lighting",
        "LL": "Low intensity runway lights", "LM": "Medium intensity runway lights",
        "LP": "Precision approach path indicator (PAPI)", "LR": "All landing area lighting facilities",
        "LS": "Stopway lights", "LT": "Threshold lights", "LU": "Helicopter approach path indicator",
        "LV": "Visual approach slope indicator system (VASIS)", "LW": "Heliport lighting",
        "LX": "Taxiway centre line lights", "LY": "Taxiway edge lights", "LZ": "Runway touchdown zone lights",
        // M — Movement and landing area
        "MA": "Movement area", "MB": "Bearing strength", "MC": "Clearway", "MD": "Declared distances",
        "MG": "Taxiing guidance system", "MH": "Runway arresting gear", "MK": "Parking area",
        "MM": "Daylight markings", "MN": "Apron", "MO": "Stop bar", "MP": "Aircraft stands", "MR": "Runway",
        "MS": "Stopway", "MT": "Threshold", "MU": "Runway turning bay", "MW": "Strip/shoulder",
        "MX": "Taxiway", "MY": "Rapid exit taxiway",
        // N — Terminal and en-route navigation facilities
        "NA": "All radio navigation facilities", "NB": "Non-directional radio beacon (NDB)", "NC": "DECCA",
        "ND": "Distance measuring equipment (DME)", "NF": "Fan marker", "NL": "Locator", "NM": "VOR/DME",
        "NN": "TACAN", "NO": "OMEGA", "NT": "VORTAC", "NV": "VOR", "NX": "Direction finding station",
        // O — Other information
        "OA": "Aeronautical information service", "OB": "Obstacle", "OE": "Aircraft entry requirements",
        "OL": "Obstacle lights", "OR": "Rescue coordination centre",
        // P — Air traffic procedures
        "PA": "Standard instrument arrival (STAR)", "PB": "Standard VFR arrival", "PC": "Contingency procedures",
        "PD": "Standard instrument departure (SID)", "PE": "Standard VFR departure", "PF": "Flow control procedure",
        "PH": "Holding procedure", "PI": "Instrument approach procedure", "PK": "VFR approach procedure",
        "PL": "Flight plan processing", "PM": "Aerodrome operating minima", "PN": "Noise operating restrictions",
        "PO": "Obstacle clearance altitude and height", "PR": "Radio failure procedures",
        "PT": "Transition altitude or transition level", "PU": "Missed approach procedure",
        "PX": "Minimum holding altitude", "PZ": "ADIZ procedure",
        // R — Airspace restrictions
        "RA": "Airspace reservation", "RD": "Danger area", "RM": "Military operating area",
        "RO": "Overflying", "RP": "Prohibited area", "RR": "Restricted area", "RT": "Temporary restricted area",
        // S — Air traffic and VOLMET services
        "SA": "Automatic terminal information service (ATIS)", "SB": "ATS reporting office",
        "SC": "Area control centre", "SE": "Flight information service", "SF": "Aerodrome flight information service",
        "SL": "Flow control centre", "SO": "Oceanic area control centre", "SP": "Approach control service",
        "SS": "Flight service station", "ST": "Aerodrome control tower", "SU": "Upper area control centre",
        "SV": "VOLMET broadcast", "SY": "Upper advisory service",
        // W — Navigation warnings
        "WA": "Air display", "WB": "Aerobatics", "WC": "Captive balloon or kite", "WD": "Demolition of explosives",
        "WE": "Exercises", "WF": "Air refuelling", "WG": "Glider flying", "WH": "Blasting",
        "WJ": "Banner/target towing", "WL": "Ascent of free balloon", "WM": "Missile, gun or rocket firing",
        "WP": "Parachute jumping exercise, paragliding or hang gliding",
        "WR": "Radioactive materials or toxic chemicals", "WS": "Burning or blowing gas",
        "WT": "Mass movement of aircraft", "WU": "Unmanned aircraft", "WV": "Formation flight",
        "WW": "Significant volcanic activity", "WY": "Aerial survey", "WZ": "Model flying",
        // Checklist / plain language
        "KK": "Checklist",
    ]

    /// Conditions (fourth and fifth letters), phrased to follow the subject.
    public static let conditions: [String: String] = [
        // A — Availability
        "AC": "withdrawn for maintenance", "AD": "available for daylight operation",
        "AF": "flight checked and found reliable", "AG": "operating but ground checked only, awaiting flight check",
        "AH": "hours of service changed", "AK": "resumed normal operation",
        "AL": "operative subject to previously published limitations/conditions", "AM": "military operations only",
        "AN": "available for night operation", "AO": "operational", "AP": "available, prior permission required",
        "AR": "available on request", "AS": "unserviceable", "AU": "not available", "AW": "completely withdrawn",
        "AX": "previously promulgated shutdown cancelled",
        // C — Changes
        "CA": "activated", "CC": "completed", "CD": "deactivated", "CE": "erected",
        "CF": "operating frequency changed", "CG": "downgraded", "CH": "changed",
        "CI": "identification or radio call sign changed", "CL": "realigned", "CM": "displaced", "CN": "cancelled",
        "CO": "operating", "CP": "operating on reduced power", "CR": "temporarily replaced", "CS": "installed",
        "CT": "on test, do not use",
        // H — Hazard conditions
        "HA": "braking action", "HB": "friction coefficient", "HC": "covered by compacted snow",
        "HD": "covered by dry snow", "HE": "covered by water", "HF": "totally free of snow and ice",
        "HG": "grass cutting in progress", "HH": "hazard", "HI": "covered by ice", "HJ": "launch planned",
        "HK": "bird migration in progress", "HL": "snow clearance completed", "HM": "marked",
        "HN": "covered by wet snow or slush", "HO": "obscured by snow", "HP": "snow clearance in progress",
        "HQ": "operation cancelled", "HR": "standing water", "HS": "sanding in progress",
        "HT": "approach according to signal area only", "HU": "launch in progress", "HV": "work completed",
        "HW": "work in progress", "HX": "concentration of birds", "HY": "snow banks exist",
        "HZ": "covered by frozen ruts and ridges",
        // L — Limitations
        "LA": "operating on auxiliary power supply", "LB": "reserved for aircraft based therein", "LC": "closed",
        "LD": "unsafe", "LE": "operating without auxiliary power supply", "LF": "interference",
        "LG": "operating without identification", "LH": "unserviceable for aircraft heavier than stated",
        "LI": "closed to IFR operations", "LK": "operating as a fixed light", "LL": "usable with reduced length/width",
        "LN": "closed to all night operations", "LP": "prohibited", "LR": "aircraft restricted to runways and taxiways",
        "LS": "subject to interruption", "LT": "limited", "LV": "closed to VFR operations", "LW": "will take place",
        "LX": "operating but caution advised",
        // K — checklist
        "KK": "checklist",
    ]

    /// Compact labels for map captions and airspace names.
    static let shortSubjects: [String: String] = [
        "WP": "PJE / paragliding", "WM": "Firing", "WU": "UAS / drones", "WE": "Exercise", "WA": "Air display",
        "WB": "Aerobatics", "WC": "Captive balloon/kite", "WG": "Gliding", "WL": "Balloon ascent",
        "WJ": "Banner/target towing", "WT": "Mass aircraft movement", "WV": "Formation flight", "WZ": "Model flying",
        "WD": "Explosives demolition", "WH": "Blasting", "WF": "Air refuelling", "WY": "Aerial survey",
        "WR": "Radioactive/toxic", "WS": "Gas burning/blowing", "WW": "Volcanic activity",
        "RT": "Temporary restricted area", "RR": "Restricted area", "RD": "Danger area", "RP": "Prohibited area",
        "RA": "Airspace reservation", "RM": "Military operating area", "RO": "Overflight restriction",
        "OB": "Obstacle", "OL": "Obstacle lights", "MR": "Runway", "MX": "Taxiway", "FA": "Aerodrome",
    ]
}

extension Notam {
    /// The decoded Q-code, if the Q-line has one.
    public var decodedQCode: NotamQCode.Decoded? { qLine?.code.flatMap(NotamQCode.decode) }

    /// Decoded title, e.g. "Runway closed", falling back to a heuristic from item E.
    public var title: String {
        if let d = decodedQCode, d.subjectCode != "XX" || d.conditionCode != "XX" { return d.title }
        return NotamCategory.heuristicTitle(for: text) ?? "NOTAM"
    }
}
