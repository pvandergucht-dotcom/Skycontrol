import Foundation
@testable import SkyNotam
import SkyCore

/// Realistic Belgian-style NOTAMs (fictitious numbers, plausible content) used across the tests.
enum NotamSamples {
    /// Parachute jumping near Schaffen (EBDT), daily schedule, circle in item E.
    static let schaffenPJE = """
    (B0456/26 NOTAMN
    Q) EBBU/QWPLW/IV/BO/W/000/095/5100N00504E002
    A) EBBU B) 2612150800 C) 2612201600
    D) DAILY 0800-1600
    E) PJE WILL TAKE PLACE WI 2NM RADIUS OF PSN 505958N0050400E (SCHAFFEN AD).
    CTC SCHAFFEN RADIO 122.105 BFR ENTERING.
    F) GND G) FL095)
    """

    /// Antwerp runway closure.
    static let antwerpRunway = """
    (A2345/26 NOTAMN
    Q) EBBU/QMRLC/IV/NBO/A/000/999/5111N00428E005
    A) EBAW B) 2612160600 C) 2612161400
    E) RWY 11/29 CLSD DUE WIP.)
    """

    /// Cancels the Antwerp runway closure.
    static let antwerpCancel = """
    (A2400/26 NOTAMC A2345/26
    Q) EBBU/QMRXX/IV/NBO/A/000/999/5111N00428E005
    A) EBAW B) 2612161000
    E) RWY 11/29 AVBL. REF A2345/26 CNL.)
    """

    /// Crane near Brussels Airport, estimated end.
    static let brusselsCrane = """
    (A3001/26 NOTAMN
    Q) EBBU/QOBCE/IV/M/AE/000/007/5054N00429E001
    A) EBBR B) 2612010000 C) 2701312359 EST
    E) OBST CRANE ERECTED PSN 505405N0042904E, HGT 150FT AGL, ELEV 330FT AMSL, LGTD.)
    """

    /// Florennes military activity, polygon in item E.
    static let florennesExercise = """
    (A3100/26 NOTAMN
    Q) EBBU/QRTCA/IV/BO/W/000/085/5014N00440E010
    A) EBBU B) 2612170900 C) 2612171500
    E) TEMPO RESTRICTED AREA FLORENNES ACTIVATED DUE TO MIL EXER.
    AREA: 502000N0043000E - 502000N0045000E - 500800N0045000E - 500800N0043000E - 502000N0043000E.
    ENTRY PROHIBITED EXC FOR ACFT PARTICIPATING IN THE EXER.
    F) GND G) FL085)
    """

    /// FIR-wide information, permanent.
    static let firWide = """
    (B0500/26 NOTAMN
    Q) EBBU/QSEXX/V/BO/E/000/045/5030N00440E999
    A) EBBU B) 2612010000 C) PERM
    E) BRUSSELS FIS: VFR FLIGHTS ARE REQUESTED TO MONITOR FREQ 126.900 WHEN NOT IN CTC WITH ANOTHER ATS UNIT.)
    """

    /// IFR-only navaid outage.
    static let navaidIFR = """
    (A3200/26 NOTAMN
    Q) EBBU/QNVAS/I/BO/E/000/999/5054N00429E025
    A) EBBR B) 2612150000 C) 2612202359
    E) VOR BUB 114.600MHZ U/S.)
    """

    /// Glider activity at Kiewit (EBZH).
    static let kiewitGliders = """
    (B0610/26 NOTAMN
    Q) EBBU/QWGLW/IV/BO/W/000/035/5058N00523E003
    A) EBZH B) 2612150900 C) 2612201700
    D) SAT SUN 0900-1700
    E) INTENSIVE GLD ACT INCL WINCH LAUNCHING UP TO 2000FT AMSL.
    F) GND G) 3500FT AMSL)
    """

    /// High-level exercise above the planned VFR altitudes.
    static let highExercise = """
    (A3300/26 NOTAMN
    Q) EBBU/QRAXX/IV/BO/W/100/245/5050N00510E015
    A) EBBU B) 2612160000 C) 2612162359
    E) AIRSPACE RESERVATION FOR MIL TRAINING.
    F) FL100 G) FL245)
    """

    static var all: String {
        [schaffenPJE, antwerpRunway, antwerpCancel, brusselsCrane, florennesExercise, firWide, navaidIFR, kiewitGliders, highExercise]
            .joined(separator: "\n\n")
    }

    static func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? c.timeZone
        return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi)) ?? Date(timeIntervalSince1970: 0)
    }

    static func parse(_ text: String) -> Notam {
        guard let n = NotamParser.parse(text) else { return Notam(text: "PARSE FAILED") }
        return n
    }

    // Aerodromes (approximate reference points).
    static let ebaw = Coordinate(51.1894, 4.4603)
    static let ebsp = Coordinate(50.4825, 5.9103)
    static let ebbr = Coordinate(50.9014, 4.4844)
    static let ebci = Coordinate(50.4592, 4.4538)
    static let ellx = Coordinate(49.6233, 6.2044)

    static func airport(_ icao: String, _ c: Coordinate, altitude: Double? = nil) -> RouteWaypoint {
        RouteWaypoint(name: icao, identifier: icao, kind: .airport, coordinate: c, legAltitudeFt: altitude)
    }

    /// EBAW → EBSP at 2500 ft with EBLG as alternate.
    static var antwerpToSpa: Route {
        Route(name: "", waypoints: [airport("EBAW", ebaw), airport("EBSP", ebsp)], cruiseAltitudeFt: 2500,
              alternates: [airport("EBLG", Coordinate(50.6374, 5.4432))])
    }
}
