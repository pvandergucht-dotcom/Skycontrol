import Foundation
import SkyCore

/// Escaping helpers for the briefing exporters.
public enum BriefingHTML {
    /// Escapes text for HTML element content and attribute values (& < > " ').
    public static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for ch in text.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default:
                // Drop control characters other than tab/newline (invalid in HTML).
                if ch.value < 0x20 && ch != "\n" && ch != "\t" { continue }
                out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    /// Escapes one CSV field (RFC 4180): quotes fields containing separators, quotes
    /// or line breaks, and neutralises spreadsheet formulas in text cells by
    /// prefixing `'` to values starting with = + - @.
    public static func csvField(_ text: String, isText: Bool = true) -> String {
        var s = text
        if isText, let first = s.unicodeScalars.first, ["=", "+", "-", "@", "\t", "\r"].contains(first) {
            s = "'" + s
        }
        if s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r") || s.contains(";") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }
}

/// Plain-text and CSV renderings of a `NavLog`.
public enum NavLogExporter {
    /// A fixed-width plain-text PLOG (one line per leg, TOC/TOD notes, totals).
    /// Distances, speeds, altitudes and fuel follow the formatter's unit preferences.
    public static func plainText(_ navLog: NavLog, formatter: UnitFormatter = UnitFormatter(),
                                 transitionAltitudeFt: Double = 4500) -> String {
        let p = formatter.preferences
        let distU = p.distance.symbol, spdU = p.speed.symbol, fuelU = p.fuel.symbol
        func dist(_ nm: Double) -> String { PlanningFormat.fixed(p.distance.fromNM(nm), 1) }
        func spd(_ kt: Double) -> String { PlanningFormat.int(p.speed.fromKnots(kt)) }
        func fuel(_ l: Double) -> String { PlanningFormat.fixed(p.fuel.fromLiters(l), 1) }
        func alt(_ ft: Double) -> String {
            ft > transitionAltitudeFt + 0.5 ? PlanningFormat.altitude(ft, transitionAltitudeFt: transitionAltitudeFt)
                : PlanningFormat.int(p.altitude.fromFeet(ft))
        }
        let headers = ["FROM", "TO", "ALT(\(p.altitude.symbol))", "TC", "VAR", "MC", "WIND", "TAS", "WCA", "TH", "MH",
                       "GS", "DIST", "TIME", "FUEL", "ΣDIST", "ΣTIME", "ETA", "REM", "MSA"]
        var rows: [[String]] = []
        for leg in navLog.legs {
            rows.append([
                String(leg.fromLabel.prefix(8)), String(leg.toLabel.prefix(8)), alt(leg.altitudeFt),
                PlanningFormat.direction(leg.trueCourse), MagneticVariation.formatted(leg.magneticVariation),
                PlanningFormat.direction(leg.magneticCourse), leg.wind.description, spd(leg.trueAirspeedKt),
                PlanningFormat.signedDegrees(leg.windCorrectionAngle), PlanningFormat.direction(leg.trueHeading),
                PlanningFormat.direction(leg.magneticHeading), spd(leg.groundSpeedKt) + (leg.isFlyable ? "" : "!"),
                dist(leg.distanceNM), PlanningFormat.hmm(leg.timeSeconds), fuel(leg.fuelL),
                dist(leg.cumulativeDistanceNM), PlanningFormat.hmm(leg.cumulativeTimeSeconds),
                PlanningFormat.utcTime(leg.eta), leg.remainingFuelL.map(fuel) ?? "-",
                leg.minimumSafeAltitudeFt.map { PlanningFormat.int(p.altitude.fromFeet($0)) } ?? "-",
            ])
        }
        var widths = headers.map(\.count)
        for r in rows { for (i, c) in r.enumerated() where i < widths.count { widths[i] = max(widths[i], c.count) } }
        func line(_ cells: [String]) -> String {
            cells.enumerated().map { i, c in
                let w = i < widths.count ? widths[i] : c.count
                let padding = String(repeating: " ", count: max(0, w - c.count))
                return i < 2 ? c + padding : padding + c
            }.joined(separator: " ")
        }
        var out: [String] = []
        out.append("PLOG \(navLog.routeTitle)")
        out.append("ETD \(PlanningFormat.utcDateTime(navLog.departureTime))  ETA \(PlanningFormat.utcDateTime(navLog.arrivalTime))  Units: \(distU), \(spdU), \(fuelU), headings °")
        out.append(line(headers))
        out.append(String(repeating: "-", count: widths.reduce(0, +) + max(0, widths.count - 1)))
        for (k, r) in rows.enumerated() {
            out.append(line(r))
            for v in navLog.verticalPoints where v.legIndex == k {
                out.append("    \(v.label) \(dist(v.distanceIntoLegNM)) \(distU) after \(navLog.legs[k].fromLabel) at \(alt(v.altitudeFt))\(v.altitudeFt <= transitionAltitudeFt + 0.5 ? " " + p.altitude.symbol : ""), \(PlanningFormat.utcTime(v.eta))Z" + (v.reachesPlannedAltitude ? "" : " (planned altitude not reached)"))
            }
        }
        out.append("TOTAL \(dist(navLog.totalDistanceNM)) \(distU)  \(PlanningFormat.hmm(navLog.totalTimeSeconds))  \(fuel(navLog.totalFuelL)) \(fuelU)" +
                   (navLog.landingFuelL.map { "  landing fuel \(fuel($0)) \(fuelU)" } ?? ""))
        if navLog.hasUnflyableLegs { out.append("! = leg cannot be flown in the forecast wind") }
        return out.joined(separator: "\n") + "\n"
    }

    /// CSV of the legs in canonical units (NM, kt, ft, L, degrees, minutes; ETA in UTC ISO-8601).
    public static func csv(_ navLog: NavLog) -> String {
        let header = ["leg", "from", "to", "altitude_ft", "tc_true", "variation_east_deg", "mc", "wind_dir_true", "wind_kt",
                      "tas_kt", "wca_deg", "th_true", "mh", "gs_kt", "distance_nm", "time_min", "fuel_l",
                      "cum_distance_nm", "cum_time_min", "cum_fuel_l", "eta_utc", "remaining_fuel_l", "msa_ft",
                      "climb_nm", "cruise_nm", "descent_nm", "flyable"]
        var lines = [header.joined(separator: ",")]
        func n(_ v: Double, _ d: Int) -> String { PlanningFormat.fixed(v, d) }
        for leg in navLog.legs {
            let fields: [String] = [
                "\(leg.index + 1)", BriefingHTML.csvField(leg.fromLabel), BriefingHTML.csvField(leg.toLabel),
                n(leg.altitudeFt, 0), n(leg.trueCourse, 1), n(leg.magneticVariation, 1), n(leg.magneticCourse, 1),
                n(leg.wind.directionTrue, 0), n(leg.wind.speedKt, 0), n(leg.trueAirspeedKt, 0),
                n(leg.windCorrectionAngle, 1), n(leg.trueHeading, 1), n(leg.magneticHeading, 1), n(leg.groundSpeedKt, 1),
                n(leg.distanceNM, 2), n(leg.timeSeconds / 60, 2), n(leg.fuelL, 2), n(leg.cumulativeDistanceNM, 2),
                n(leg.cumulativeTimeSeconds / 60, 2), n(leg.cumulativeFuelL, 2), isoUTC(leg.eta),
                leg.remainingFuelL.map { n($0, 2) } ?? "", leg.minimumSafeAltitudeFt.map { n($0, 0) } ?? "",
                n(leg.climbDistanceNM, 2), n(leg.cruiseDistanceNM, 2), n(leg.descentDistanceNM, 2),
                leg.isFlyable ? "yes" : "no",
            ]
            lines.append(fields.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func isoUTC(_ date: Date) -> String {
        guard date.timeIntervalSinceReferenceDate.isFinite else { return "" }
        let c = PlanningFormat.utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return "\(c.year ?? 0)-\(PlanningFormat.pad2(c.month ?? 0))-\(PlanningFormat.pad2(c.day ?? 0))T\(PlanningFormat.pad2(c.hour ?? 0)):\(PlanningFormat.pad2(c.minute ?? 0)):\(PlanningFormat.pad2(c.second ?? 0))Z"
    }
}
