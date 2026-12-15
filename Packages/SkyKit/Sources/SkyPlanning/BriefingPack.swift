import Foundation
import SkyCore

/// An additional section of the briefing pack (weather, NOTAMs, weight & balance…).
public struct BriefingPackSection: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// HTML fragment inserted verbatim into the document. It is trusted: the caller
    /// must escape any user text in it and must not reference external resources
    /// (scripts, images, fonts) to keep the pack self-contained and printable.
    public var htmlFragment: String
    /// Plain-text version used by `BriefingPack.plainText()`.
    public var plainText: String

    public init(id: String? = nil, title: String, htmlFragment: String, plainText: String = "") {
        self.id = id ?? title
        self.title = title
        self.htmlFragment = htmlFragment
        self.plainText = plainText
    }

    /// A section built from plain text (escaped and shown pre-formatted).
    public static func text(title: String, body: String) -> BriefingPackSection {
        BriefingPackSection(title: title, htmlFragment: "<pre>\(BriefingHTML.escape(body))</pre>", plainText: body)
    }
}

/// A printable briefing pack: route summary, route check, PLOG, fuel plan, daylight,
/// airspace briefing, frequencies, vertical profile summary and caller-supplied
/// sections. `html()` produces a single self-contained A4 document (inline CSS, no
/// scripts, no external resources); all route/user text is HTML-escaped.
public struct BriefingPack: Sendable {
    public var title: String
    public var route: Route
    public var aircraft: AircraftProfile?
    public var navLog: NavLog?
    public var fuelPlan: FuelPlan?
    public var airspaceBriefing: RouteAirspaceBriefing?
    public var daylight: RouteDaylightReport?
    public var routeCheck: RouteCheckReport?
    public var verticalProfile: VerticalProfile?
    /// Extra sections appended after the built-in ones, in order.
    public var extraSections: [BriefingPackSection]
    public var pilotName: String?
    public var generatedAt: Date
    public var units: UnitFormatter
    public var transitionAltitudeFt: Double
    /// AIRAC cycle / data provenance line, e.g. "AIRAC 2613 · openAIP".
    public var dataSource: String?
    public var disclaimer: String

    public static let defaultDisclaimer = "SkyControl is a planning aid. This pack does not replace the official AIP, NOTAMs, weather briefing or the aircraft flight manual. Verify all data before flight."

    public init(title: String? = nil, route: Route, aircraft: AircraftProfile? = nil, navLog: NavLog? = nil,
                fuelPlan: FuelPlan? = nil, airspaceBriefing: RouteAirspaceBriefing? = nil,
                daylight: RouteDaylightReport? = nil, routeCheck: RouteCheckReport? = nil,
                verticalProfile: VerticalProfile? = nil, extraSections: [BriefingPackSection] = [],
                pilotName: String? = nil, generatedAt: Date = Date(), units: UnitFormatter = UnitFormatter(),
                transitionAltitudeFt: Double = 4500, dataSource: String? = nil,
                disclaimer: String = BriefingPack.defaultDisclaimer) {
        self.title = title ?? "Briefing \(route.title)"
        self.route = route
        self.aircraft = aircraft
        self.navLog = navLog
        self.fuelPlan = fuelPlan
        self.airspaceBriefing = airspaceBriefing
        self.daylight = daylight
        self.routeCheck = routeCheck
        self.verticalProfile = verticalProfile
        self.extraSections = extraSections
        self.pilotName = pilotName
        self.generatedAt = generatedAt
        self.units = units
        self.transitionAltitudeFt = transitionAltitudeFt
        self.dataSource = dataSource
        self.disclaimer = disclaimer
    }

    // MARK: - HTML

    /// The complete HTML document.
    public func html() -> String {
        let e = BriefingHTML.escape
        var b = ""
        b += "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n"
        b += "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
        b += "<title>\(e(title))</title>\n<style>\n\(Self.css)</style>\n</head>\n<body>\n"
        b += "<header><h1>\(e(title))</h1>\n"
        b += "<p class=\"small\">Generated \(e(PlanningFormat.utcDateTime(generatedAt)))"
        if let pilot = pilotName, !pilot.isEmpty { b += " · PIC \(e(pilot))" }
        if let src = dataSource, !src.isEmpty { b += " · \(e(src))" }
        b += "</p>\n<div class=\"disclaimer\">\(e(disclaimer))</div></header>\n"
        b += summarySection()
        if let check = routeCheck { b += routeCheckSection(check) }
        if let log = navLog { b += plogSection(log) }
        if let fuel = fuelPlan { b += fuelSection(fuel) }
        if let day = daylight { b += daylightSection(day) }
        if let brief = airspaceBriefing {
            b += airspaceSection(brief)
            b += frequencySection(brief)
        }
        if let profile = verticalProfile { b += profileSection(profile) }
        for s in extraSections {
            b += "<section class=\"extra\"><h2>\(e(s.title))</h2>\n\(s.htmlFragment)\n</section>\n"
        }
        b += "<footer class=\"small\"><p>\(e(disclaimer))</p></footer>\n</body>\n</html>\n"
        return b
    }

    static let css = """
    @page { size: A4; margin: 12mm; }
    * { box-sizing: border-box; }
    html { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
    body { font-family: -apple-system, "Helvetica Neue", Helvetica, Arial, sans-serif; font-size: 9.5pt; color: #111; margin: 0 auto; max-width: 190mm; padding: 4mm; }
    h1 { font-size: 15pt; margin: 0 0 2px; }
    h2 { font-size: 11.5pt; margin: 12px 0 5px; border-bottom: 1.5px solid #222; padding-bottom: 2px; }
    h3 { font-size: 10pt; margin: 8px 0 4px; }
    table { width: 100%; border-collapse: collapse; margin: 3px 0 8px; }
    th, td { border: 1px solid #999; padding: 2px 4px; text-align: left; vertical-align: top; }
    th { background: #e9e9e9; font-weight: 600; }
    td.n, th.n { text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }
    table.plog { font-size: 8pt; }
    table.plog td, table.plog th { padding: 1px 3px; }
    tr.vpoint td { background: #f4f4f4; font-style: italic; }
    tr.total td { font-weight: 600; border-top: 2px solid #222; }
    .warning { color: #a00000; font-weight: 600; }
    .caution { color: #8a4b00; font-weight: 600; }
    .info { color: #234; }
    .ok { color: #11611b; font-weight: 600; }
    .small { font-size: 8pt; color: #444; }
    .disclaimer { border: 1px solid #a00000; padding: 3px 6px; margin: 6px 0; font-size: 8pt; }
    section { break-inside: avoid; page-break-inside: avoid; }
    section.plogsec, section.extra { break-inside: auto; page-break-inside: auto; }
    pre { white-space: pre-wrap; font-family: Menlo, Consolas, monospace; font-size: 8pt; }
    ul { margin: 2px 0 6px 16px; padding: 0; }
    @media print { body { padding: 0; } }

    """

    private func fmtAlt(_ ft: Double) -> String {
        ft > transitionAltitudeFt + 0.5 ? PlanningFormat.altitude(ft, transitionAltitudeFt: transitionAltitudeFt) : units.altitude(ft: ft)
    }

    private func limitText(_ ft: Double) -> String { ft.isFinite ? fmtAlt(ft) : "UNL" }

    private func summarySection() -> String {
        let e = BriefingHTML.escape
        var rows: [(String, String)] = []
        let points = route.waypoints.map(\.label)
        rows.append(("Route", points.isEmpty ? "—" : points.joined(separator: " → ")))
        if !route.alternates.isEmpty { rows.append(("Alternates", route.alternates.map(\.label).joined(separator: ", "))) }
        if let ac = aircraft {
            rows.append(("Aircraft", "\(ac.registration) · \(ac.icaoType)" + (ac.model.isEmpty ? "" : " · \(ac.model)")))
            rows.append(("Cruise", "\(units.speed(kt: ac.performance.cruiseTASKt)) TAS · \(PlanningFormat.fixed(ac.performance.cruiseFuelLph, 1)) L/h"))
        }
        rows.append(("Cruise altitude", fmtAlt(route.cruiseAltitudeFt)))
        if let log = navLog {
            rows.append(("Date", PlanningFormat.utcDate(log.departureTime)))
            rows.append(("ETD / ETA (UTC)", "\(PlanningFormat.utcTime(log.departureTime)) / \(PlanningFormat.utcTime(log.arrivalTime))"))
            rows.append(("Distance", units.distance(nm: log.totalDistanceNM)))
            rows.append(("Flight time", PlanningFormat.hmm(log.totalTimeSeconds)))
            rows.append(("Trip fuel", units.fuel(liters: log.totalFuelL)))
        } else {
            rows.append(("Distance", units.distance(nm: route.totalDistanceNM)))
        }
        if let fuel = fuelPlan {
            rows.append(("Fuel", "\(units.fuel(liters: fuel.onBoardL)) on board · \(units.fuel(liters: fuel.requiredL)) required · endurance \(fuel.enduranceHHMM)"))
        }
        if let notes = route.notes, !notes.isEmpty { rows.append(("Notes", notes)) }
        var s = "<section><h2>Route summary</h2>\n<table>\n"
        for (k, v) in rows { s += "<tr><th>\(e(k))</th><td>\(e(v))</td></tr>\n" }
        return s + "</table>\n</section>\n"
    }

    private func routeCheckSection(_ check: RouteCheckReport) -> String {
        let e = BriefingHTML.escape
        var s = "<section><h2>Route check</h2>\n"
        if check.findings.isEmpty {
            return s + "<p class=\"ok\">No findings.</p>\n</section>\n"
        }
        s += "<table>\n<tr><th>Severity</th><th>Finding</th><th>Details</th><th class=\"n\">At</th></tr>\n"
        for f in check.findings {
            let cls: String
            switch f.severity { case .warning: cls = "warning"; case .caution: cls = "caution"; case .info: cls = "info" }
            s += "<tr><td class=\"\(cls)\">\(e(f.severity.displayName))</td><td>\(e(f.title))</td><td>\(e(f.detail))</td>"
            s += "<td class=\"n\">\(f.distanceNM.map { e(units.distance(nm: $0)) } ?? "")</td></tr>\n"
        }
        return s + "</table>\n</section>\n"
    }

    private func plogSection(_ log: NavLog) -> String {
        let e = BriefingHTML.escape
        let p = units.preferences
        func dist(_ nm: Double) -> String { PlanningFormat.fixed(p.distance.fromNM(nm), 1) }
        func spd(_ kt: Double) -> String { PlanningFormat.int(p.speed.fromKnots(kt)) }
        func fuel(_ l: Double) -> String { PlanningFormat.fixed(p.fuel.fromLiters(l), 1) }
        var s = "<section class=\"plogsec\"><h2>Navigation log</h2>\n<table class=\"plog\">\n<tr>"
        let heads: [(String, Bool)] = [("From", false), ("To", false), ("Alt", true), ("TC", true), ("Var", true), ("MC", true),
                                      ("Wind", true), ("TAS", true), ("WCA", true), ("TH", true), ("MH", true), ("GS", true),
                                      ("Dist \(p.distance.symbol)", true), ("Time", true), ("Fuel \(p.fuel.symbol)", true),
                                      ("Σ Dist", true), ("Σ Time", true), ("ETA", true), ("Rem", true), ("MSA", true)]
        for (h, num) in heads { s += num ? "<th class=\"n\">\(e(h))</th>" : "<th>\(e(h))</th>" }
        s += "</tr>\n"
        for leg in log.legs {
            let cells: [String] = [
                fmtAlt(leg.altitudeFt), PlanningFormat.direction(leg.trueCourse), MagneticVariation.formatted(leg.magneticVariation),
                PlanningFormat.direction(leg.magneticCourse), leg.wind.description, spd(leg.trueAirspeedKt),
                PlanningFormat.signedDegrees(leg.windCorrectionAngle), PlanningFormat.direction(leg.trueHeading),
                PlanningFormat.direction(leg.magneticHeading), spd(leg.groundSpeedKt), dist(leg.distanceNM),
                PlanningFormat.hmm(leg.timeSeconds), fuel(leg.fuelL), dist(leg.cumulativeDistanceNM),
                PlanningFormat.hmm(leg.cumulativeTimeSeconds), PlanningFormat.utcTime(leg.eta),
                leg.remainingFuelL.map(fuel) ?? "", leg.minimumSafeAltitudeFt.map { fmtAlt($0) } ?? "",
            ]
            s += "<tr><td>\(e(leg.fromLabel))</td><td>\(e(leg.toLabel))\(leg.isFlyable ? "" : " <span class=\"warning\">(unflyable)</span>")</td>"
            for c in cells { s += "<td class=\"n\">\(e(c))</td>" }
            s += "</tr>\n"
            for v in log.verticalPoints where v.legIndex == leg.index {
                let text = "\(v.label) \(dist(v.distanceIntoLegNM)) \(p.distance.symbol) after \(leg.fromLabel) · \(fmtAlt(v.altitudeFt)) · \(PlanningFormat.utcTime(v.eta))Z" + (v.reachesPlannedAltitude ? "" : " · planned altitude not reached")
                s += "<tr class=\"vpoint\"><td colspan=\"20\">\(e(text))</td></tr>\n"
            }
        }
        s += "<tr class=\"total\"><td colspan=\"12\">Total</td><td class=\"n\">\(e(dist(log.totalDistanceNM)))</td>"
        s += "<td class=\"n\">\(e(PlanningFormat.hmm(log.totalTimeSeconds)))</td><td class=\"n\">\(e(fuel(log.totalFuelL)))</td>"
        s += "<td colspan=\"2\"></td><td class=\"n\">\(e(PlanningFormat.utcTime(log.arrivalTime)))</td>"
        s += "<td class=\"n\">\(e(log.landingFuelL.map(fuel) ?? ""))</td><td></td></tr>\n</table>\n"
        s += "<p class=\"small\">Times UTC from take-off \(e(PlanningFormat.utcTime(log.departureTime)))Z. Headings in degrees; Var east positive. Winds at the leg midpoint and planned altitude.</p>\n"
        if log.hasUnflyableLegs {
            s += "<p class=\"warning\">One or more legs cannot be flown in the forecast wind.</p>\n"
        }
        return s + "</section>\n"
    }

    private func fuelSection(_ fuel: FuelPlan) -> String {
        let e = BriefingHTML.escape
        var s = "<section><h2>Fuel plan</h2>\n<table>\n<tr><th>Item</th><th class=\"n\">Fuel</th><th class=\"n\">Time</th></tr>\n"
        for line in fuel.lines {
            let strong = line.item == .required || line.item == .onBoard || line.item == .surplus
            let cls = line.item == .surplus ? (fuel.isSufficient ? " class=\"ok\"" : " class=\"warning\"") : (strong ? " class=\"info\"" : "")
            s += "<tr><td\(cls)>\(e(line.label))</td><td class=\"n\">\(e(line.formattedFuel(units, densityKgPerL: fuel.densityKgPerL)))</td>"
            s += "<td class=\"n\">\(e(line.minutes.map { PlanningFormat.hmm($0 * 60) } ?? ""))</td></tr>\n"
        }
        s += "</table>\n<ul>\n"
        for line in fuel.explanation {
            let cls = line.hasPrefix("INSUFFICIENT") ? " class=\"warning\"" : ""
            s += "<li\(cls)>\(e(line))</li>\n"
        }
        return s + "</ul>\n</section>\n"
    }

    private func daylightSection(_ day: RouteDaylightReport) -> String {
        let e = BriefingHTML.escape
        func t(_ d: Date?) -> String { d.map { PlanningFormat.utcTime($0) } ?? "—" }
        var s = "<section><h2>Daylight (UTC)</h2>\n<table>\n<tr><th>Place</th><th class=\"n\">Time</th><th class=\"n\">Civil dawn</th><th class=\"n\">Sunrise</th><th class=\"n\">Sunset</th><th class=\"n\">Civil dusk</th><th>Status</th></tr>\n"
        for (kind, ep) in [("ETD", day.departure), ("ETA", day.destination)] {
            s += "<tr><td>\(e(kind)) \(e(ep.label))</td><td class=\"n\">\(e(t(ep.time)))</td><td class=\"n\">\(e(t(ep.civilDawn)))</td>"
            s += "<td class=\"n\">\(e(t(ep.sunrise)))</td><td class=\"n\">\(e(t(ep.sunset)))</td><td class=\"n\">\(e(t(ep.civilDusk)))</td>"
            s += ep.isNight ? "<td class=\"warning\">Night (EASA)</td></tr>\n" : "<td>Day</td></tr>\n"
        }
        s += "</table>\n"
        if !day.findings.isEmpty {
            s += "<ul>\n"
            for f in day.findings {
                let cls: String
                switch f.severity { case .warning: cls = "warning"; case .caution: cls = "caution"; case .info: cls = "info" }
                s += "<li class=\"\(cls)\">\(e(f.message))</li>\n"
            }
            s += "</ul>\n"
        }
        return s + "</section>\n"
    }

    private func airspaceSection(_ brief: RouteAirspaceBriefing) -> String {
        let e = BriefingHTML.escape
        var s = "<section><h2>Airspace along the route</h2>\n"
        if brief.crossings.isEmpty {
            s += "<p>No airspace crossed.</p>\n"
        } else {
            s += "<table>\n<tr><th>Airspace</th><th>Limits</th><th class=\"n\">Entry</th><th class=\"n\">Exit</th><th>At planned altitude</th><th>Clearance</th><th>Frequency</th><th>Activation</th></tr>\n"
            for c in brief.crossings {
                let a = c.airspace
                let relCls = c.relation.isInside ? (c.requiresClearance || c.isSpecialUse ? "warning" : "info") : ""
                let freq = a.frequencies.map { "\($0.name ?? $0.type.rawValue) \($0.formatted)" }.joined(separator: ", ")
                let act = a.activation.kind == .permanent ? "H24" : (a.activation.schedule ?? a.activation.kind.rawValue)
                s += "<tr><td>\(e(a.title)) <span class=\"small\">\(e(a.type.shortLabel))</span></td><td>\(e(c.limitsText))</td>"
                s += "<td class=\"n\">\(e(units.distance(nm: c.entryDistanceNM)))</td><td class=\"n\">\(e(units.distance(nm: c.exitDistanceNM)))</td>"
                s += "<td class=\"\(relCls)\">\(e(c.relation.displayText))</td><td>\(c.requiresClearance ? "Yes" : "No")</td>"
                s += "<td>\(e(freq))</td><td>\(e(act))</td></tr>\n"
            }
            s += "</table>\n"
        }
        if !brief.nearby.isEmpty {
            s += "<h3>Nearby (not entered)</h3>\n<table>\n<tr><th>Airspace</th><th>Limits</th><th class=\"n\">At</th><th class=\"n\">Lateral</th><th>Side</th><th>Vertical</th></tr>\n"
            for n in brief.nearby {
                s += "<tr><td>\(e(n.airspace.title))</td><td>\(e("\(n.airspace.lower) – \(n.airspace.upper)"))</td>"
                s += "<td class=\"n\">\(e(units.distance(nm: n.alongRouteDistanceNM)))</td><td class=\"n\">\(e(units.distance(nm: n.lateralDistanceNM)))</td>"
                s += "<td>\(e(n.side.rawValue))</td><td>\(e(n.relation.displayText))</td></tr>\n"
            }
            s += "</table>\n"
        }
        return s + "</section>\n"
    }

    private func frequencySection(_ brief: RouteAirspaceBriefing) -> String {
        let e = BriefingHTML.escape
        var s = "<section><h2>Frequencies in order of use</h2>\n"
        if brief.frequencies.isEmpty { return s + "<p>No frequencies known.</p>\n</section>\n" }
        s += "<table>\n<tr><th>Phase</th><th>Station</th><th>Callsign / type</th><th class=\"n\">MHz</th><th class=\"n\">At</th></tr>\n"
        for f in brief.frequencies {
            s += "<tr><td>\(e(f.role.displayName))</td><td>\(e(f.stationName))</td><td>\(e(f.frequency.name ?? f.frequency.type.rawValue))</td>"
            s += "<td class=\"n\">\(e(f.frequency.formatted))</td><td class=\"n\">\(e(units.distance(nm: f.distanceNM)))</td></tr>\n"
        }
        return s + "</table>\n</section>\n"
    }

    private func profileSection(_ profile: VerticalProfile) -> String {
        let e = BriefingHTML.escape
        var s = "<section><h2>Vertical profile</h2>\n"
        if !profile.legMSAs.isEmpty {
            s += "<table>\n<tr><th>Leg</th><th class=\"n\">Planned</th><th class=\"n\">MSA</th><th class=\"n\">Highest terrain</th><th>Highest obstacle</th></tr>\n"
            for m in profile.legMSAs {
                let label: String
                if let log = navLog, log.legs.indices.contains(m.legIndex) { label = log.legs[m.legIndex].title }
                else if route.legs.indices.contains(m.legIndex) {
                    let l = route.legs[m.legIndex]; label = "\(l.from.label) → \(l.to.label)"
                } else { label = "Leg \(m.legIndex + 1)" }
                let obstacle = m.highestObstacle.map { "\($0.type.rawValue) \(PlanningFormat.int($0.elevationFt)) ft" + ($0.name.map { " (\($0))" } ?? "") } ?? "—"
                s += "<tr><td>\(e(label))</td><td class=\"n\">\(e(fmtAlt(m.plannedAltitudeFt)))</td>"
                s += "<td class=\"n\(m.isBelowMSA ? " caution" : "")\">\(e(m.msaFt.map { fmtAlt($0) } ?? "—"))</td>"
                s += "<td class=\"n\">\(e(m.highestTerrainFt.map { units.altitude(ft: $0) } ?? "—"))</td><td>\(e(obstacle))</td></tr>\n"
            }
            s += "</table>\n"
        }
        if profile.conflicts.isEmpty {
            s += "<p class=\"ok\">No vertical conflicts found.</p>\n"
        } else {
            s += "<ul>\n"
            for c in profile.conflicts { s += "<li class=\"warning\">\(e(c.message))</li>\n" }
            s += "</ul>\n"
        }
        return s + "</section>\n"
    }

    // MARK: - Plain text

    /// The pack as plain text (for e-mail bodies or a share sheet).
    public func plainText() -> String {
        var out: [String] = []
        out.append(title.uppercased())
        out.append("Generated \(PlanningFormat.utcDateTime(generatedAt))" + (pilotName.map { " · PIC \($0)" } ?? ""))
        out.append(disclaimer)
        out.append("")
        out.append("ROUTE: " + route.waypoints.map(\.label).joined(separator: " → "))
        if !route.alternates.isEmpty { out.append("ALTERNATES: " + route.alternates.map(\.label).joined(separator: ", ")) }
        if let ac = aircraft { out.append("AIRCRAFT: \(ac.registration) \(ac.icaoType)") }
        if let log = navLog {
            out.append("ETD \(PlanningFormat.utcDateTime(log.departureTime))  ETA \(PlanningFormat.utcDateTime(log.arrivalTime))  \(units.distance(nm: log.totalDistanceNM))  \(PlanningFormat.hmm(log.totalTimeSeconds))")
        }
        if let check = routeCheck, !check.findings.isEmpty {
            out.append("")
            out.append("ROUTE CHECK")
            for f in check.findings { out.append("[\(f.severity.displayName.uppercased())] \(f.title)" + (f.detail.isEmpty ? "" : " — \(f.detail)")) }
        }
        if let log = navLog {
            out.append("")
            out.append(NavLogExporter.plainText(log, formatter: units, transitionAltitudeFt: transitionAltitudeFt))
        }
        if let fuel = fuelPlan {
            out.append("FUEL PLAN")
            for l in fuel.lines {
                out.append("  \(l.label): \(l.formattedFuel(units, densityKgPerL: fuel.densityKgPerL))" + (l.minutes.map { " (\(PlanningFormat.hmm($0 * 60)))" } ?? ""))
            }
            for line in fuel.explanation { out.append("  - \(line)") }
        }
        if let day = daylight {
            out.append("")
            out.append("DAYLIGHT (UTC)")
            out.append("  \(day.departure.label): \(day.departure.summary)")
            out.append("  \(day.destination.label): \(day.destination.summary)")
            for f in day.findings { out.append("  - \(f.message)") }
        }
        if let brief = airspaceBriefing {
            out.append("")
            out.append("AIRSPACE")
            for c in brief.crossings {
                out.append("  \(c.airspace.title) \(c.limitsText): \(units.distance(nm: c.entryDistanceNM)) – \(units.distance(nm: c.exitDistanceNM)), \(c.relation.displayText)" + (c.requiresClearance && c.relation.isInside ? ", CLEARANCE REQUIRED" : ""))
            }
            for n in brief.nearby {
                out.append("  nearby: \(n.airspace.title) \(units.distance(nm: n.lateralDistanceNM)) \(n.side.rawValue) at \(units.distance(nm: n.alongRouteDistanceNM))")
            }
            out.append("")
            out.append("FREQUENCIES")
            for f in brief.frequencies { out.append("  \(f.role.displayName): \(f.stationName) \(f.frequency.name ?? f.frequency.type.rawValue) \(f.frequency.formatted)") }
        }
        if let profile = verticalProfile, !profile.conflicts.isEmpty {
            out.append("")
            out.append("VERTICAL CONFLICTS")
            for c in profile.conflicts { out.append("  - \(c.message)") }
        }
        for s in extraSections where !s.plainText.isEmpty {
            out.append("")
            out.append(s.title.uppercased())
            out.append(s.plainText)
        }
        return out.joined(separator: "\n") + "\n"
    }
}
