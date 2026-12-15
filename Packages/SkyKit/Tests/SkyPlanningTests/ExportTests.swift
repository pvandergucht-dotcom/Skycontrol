import Foundation
import Testing
import SkyCore
@testable import SkyPlanning

@Suite struct ExportTests {
    let calc = NavLogCalculator(aircraft: Fixtures.c172, magneticModel: FixedMagneticModel(2))

    @Test func htmlEscaping() {
        #expect(BriefingHTML.escape("<a href=\"x\">'&'</a>") == "&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#39;&lt;/a&gt;")
        #expect(BriefingHTML.escape("a\u{07}b\nc\td\u{0}") == "ab\nc\td")
        #expect(BriefingHTML.escape("Liège → Kortrijk °") == "Liège → Kortrijk °")
        #expect(BriefingHTML.escape("") == "")
    }

    @Test func csvQuotingAndFormulaGuard() {
        #expect(BriefingHTML.csvField("EBAW") == "EBAW")
        #expect(BriefingHTML.csvField("Wevelgem, Kortrijk") == "\"Wevelgem, Kortrijk\"")
        #expect(BriefingHTML.csvField("say \"hi\"") == "\"say \"\"hi\"\"\"")
        #expect(BriefingHTML.csvField("a;b") == "\"a;b\"")
        #expect(BriefingHTML.csvField("line\nbreak") == "\"line\nbreak\"")
        #expect(BriefingHTML.csvField("=HYPERLINK(\"x\")") == "\"'=HYPERLINK(\"\"x\"\")\"")
        #expect(BriefingHTML.csvField("=1+1") == "'=1+1")
        #expect(BriefingHTML.csvField("@cmd") == "'@cmd")
        #expect(BriefingHTML.csvField("-5") == "'-5")
        #expect(BriefingHTML.csvField("-5", isText: false) == "-5")
    }

    @Test func navLogCSV() throws {
        // 60 NM due east, calm, var 2° E: see NavLogTests for the hand computation.
        let route = Fixtures.eastRoute(legs: [60])
        let log = calc.calculate(route: route, departureTime: Fixtures.summerMorning)
        let lines = NavLogExporter.csv(log).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.count == 3 && lines[2].isEmpty) // header, one leg, trailing newline
        #expect(lines[0].hasPrefix("leg,from,to,altitude_ft,tc_true,variation_east_deg,mc,"))
        #expect(lines[0].split(separator: ",").count == 27)
        #expect(lines[1] == "1,DEP,DEST,3000,90.0,2.0,88.0,0,0,105,0.0,90.0,88.0,105.0,60.00,35.52,18.06,60.00,35.52,18.06,2026-06-15T09:35:31Z,,,6.25,46.42,7.33,yes")

        // Names are quoted and guarded.
        var named = route
        named.waypoints[0].identifier = "Wevelgem, Kortrijk"
        named.waypoints[1].identifier = "=CMD()"
        let csv = NavLogExporter.csv(calc.calculate(route: named, departureTime: Fixtures.summerMorning))
        #expect(csv.contains("1,\"Wevelgem, Kortrijk\",'=CMD(),3000,"))

        // Remaining fuel and MSA columns when known.
        let withFuel = NavLogCalculator(aircraft: Fixtures.c172, magneticModel: FixedMagneticModel(2),
                                        options: NavLogOptions(fuelAtTakeoffL: 100))
        var fuelled = withFuel.calculate(route: route, departureTime: Fixtures.summerMorning)
        let profile = VerticalProfileBuilder().build(route: route, navLog: fuelled, elevationProvider: FlatElevationProvider(elevation: 150))
        fuelled.applyMinimumSafeAltitudes(from: profile)
        let row = try #require(NavLogExporter.csv(fuelled).split(separator: "\n").dropFirst().first)
        #expect(row.contains(",2026-06-15T09:35:31Z,81.94,1200,6.25,"))
    }

    @Test func navLogPlainText() throws {
        let route = Fixtures.eastRoute(legs: [30, 30], altitudes: [3000, 5500])
        let log = calc.calculate(route: route, departureTime: Fixtures.summerMorning)
        let text = NavLogExporter.plainText(log)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines[0] == "PLOG DEP – DEST")
        #expect(lines[1].hasPrefix("ETD 2026-06-15 09:00Z  ETA 2026-06-15 "))
        #expect(lines[2].hasPrefix("FROM") && lines[2].contains("ALT(ft)") && lines[2].hasSuffix("MSA"))
        #expect(lines[3].allSatisfy { $0 == "-" })
        #expect(lines.contains { $0.hasPrefix("DEP ") && $0.contains(" 3000 ") })
        #expect(lines.contains { $0.hasPrefix("WP1 ") && $0.contains(" FL055 ") })
        #expect(lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("TOC ") })
        #expect(lines.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("TOD ") && $0.contains("FL055") })
        let total = try #require(lines.last)
        #expect(total.hasPrefix("TOTAL 60.0 NM  "))
        #expect(!text.contains("cannot be flown"))
        // All table rows are equally wide.
        let tableRows = lines[2...].filter { $0.hasPrefix("FROM") || $0.hasPrefix("DEP ") || $0.hasPrefix("WP1 ") }
        #expect(Set(tableRows.map(\.count)).count == 1)

        // Unflyable legs are flagged.
        let storm = NavLogCalculator(aircraft: Fixtures.c172, windProvider: ConstantWindProvider(Wind(directionTrue: 90, speedKt: 150)),
                                     magneticModel: FixedMagneticModel(2))
        let stormy = NavLogExporter.plainText(storm.calculate(route: Fixtures.eastRoute(legs: [20]), departureTime: Fixtures.summerMorning))
        #expect(stormy.contains("! = leg cannot be flown in the forecast wind"))

        // Metric units.
        var prefs = UnitPreferences()
        prefs.distance = .kilometers
        let metric = NavLogExporter.plainText(log, formatter: UnitFormatter(prefs))
        #expect(metric.contains("TOTAL 111.1 km"))
    }

    func fullPack(routeName: String) -> BriefingPack {
        var route = Fixtures.eastRoute(legs: [20], cruise: 2000)
        route.name = routeName
        route.alternates = [RouteWaypoint(name: "ALT", identifier: "ALT", kind: .airport, coordinate: Fixtures.point(Fixtures.origin, 180, 10))]
        let box = { (x0: Double, x1: Double) in Fixtures.rectangle(center: Fixtures.origin, xMin: x0, xMax: x1, yMin: -3, yMax: 3) }
        let airspaces = [
            Fixtures.airspace("EBXX TMA", .tma, .d, lower: .feetMSL(1500), upper: .flightLevel(55), ring: box(8, 15),
                              frequencies: [Frequency(mhz: 118.25, type: .approach, name: "Test <Approach>")]),
            Fixtures.airspace("EBD99", .danger, .unclassified, lower: .ground, upper: .feetMSL(1500), ring: box(16, 18)),
        ]
        let log = calc.calculate(route: route, departureTime: Fixtures.summerMorning)
        let fuel = FuelPlanner.plan(navLog: log, route: route, aircraft: Fixtures.c172, fuelOnBoardL: 30)
        let profile = VerticalProfileBuilder().build(route: route, navLog: log,
                                                     elevationProvider: RidgeElevationProvider(origin: Fixtures.origin, ridgeFt: 1800),
                                                     airspaces: airspaces)
        let briefing = RouteAirspaceBriefingBuilder().build(route: route, navLog: log, airspaces: airspaces)
        let daylight = RouteDaylightReport.make(route: route, navLog: log)
        let check = RouteChecker(magneticModel: FixedMagneticModel(2))
            .check(route: route, aircraft: Fixtures.c172, navLog: log, fuelPlan: fuel, verticalProfile: profile,
                   airspaceBriefing: briefing, daylight: daylight)
        return BriefingPack(route: route, aircraft: Fixtures.c172, navLog: log, fuelPlan: fuel, airspaceBriefing: briefing,
                            daylight: daylight, routeCheck: check, verticalProfile: profile,
                            extraSections: [.text(title: "NOTAM <B>", body: "EBBR <b>crane</b> & works"),
                                            BriefingPackSection(title: "Mass & balance", htmlFragment: "<p>W&amp;B within limits</p>",
                                                                plainText: "W&B within limits")],
                            pilotName: "J. <i>Pilot</i>", generatedAt: Fixtures.summerMorning, dataSource: "AIRAC 2606 · test data")
    }

    @Test func briefingPackHTML() throws {
        let pack = fullPack(routeName: "<script>alert('x')</script> & Co")
        #expect(pack.title == "Briefing <script>alert('x')</script> & Co")
        let html = pack.html()
        #expect(html.hasPrefix("<!DOCTYPE html>\n<html lang=\"en\">"))
        #expect(html.contains("<meta charset=\"utf-8\">"))
        #expect(html.contains("@page { size: A4"))
        #expect(!html.lowercased().contains("<script"))
        #expect(!html.contains("http://") && !html.contains("https://"))
        #expect(html.contains("<title>Briefing &lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt; &amp; Co</title>"))
        #expect(html.contains("PIC J. &lt;i&gt;Pilot&lt;/i&gt;"))
        #expect(html.contains("AIRAC 2606 · test data"))
        for heading in ["Route summary", "Route check", "Navigation log", "Fuel plan", "Daylight (UTC)",
                        "Airspace along the route", "Frequencies in order of use", "Vertical profile"] {
            #expect(html.contains("<h2>\(heading)</h2>"), "missing \(heading)")
        }
        // Built-in content.
        #expect(html.contains("<table class=\"plog\">") && html.contains("class=\"vpoint\""))
        #expect(html.contains("INSUFFICIENT FUEL"))
        #expect(html.contains("Test &lt;Approach&gt;"))
        #expect(html.contains("Insufficient terrain clearance"))
        // Extra sections: text is escaped, trusted fragments are verbatim, in order.
        #expect(html.contains("<h2>NOTAM &lt;B&gt;</h2>\n<pre>EBBR &lt;b&gt;crane&lt;/b&gt; &amp; works</pre>"))
        #expect(html.contains("<p>W&amp;B within limits</p>"))
        let notam = try #require(html.range(of: "NOTAM &lt;B&gt;")), mb = try #require(html.range(of: "Mass &amp; balance"))
        #expect(notam.lowerBound < mb.lowerBound)
        #expect(html.contains(BriefingPack.defaultDisclaimer))
        #expect(html.hasSuffix("</body>\n</html>\n"))
        // Balanced section tags.
        #expect(html.components(separatedBy: "<section").count == html.components(separatedBy: "</section>").count)
    }

    @Test func briefingPackPlainText() {
        let text = fullPack(routeName: "Local <test>").plainText()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines[0] == "BRIEFING LOCAL <TEST>")
        #expect(lines[1] == "Generated 2026-06-15 09:00Z · PIC J. <i>Pilot</i>")
        #expect(text.contains("ROUTE: DEP → DEST"))
        #expect(text.contains("ALTERNATES: ALT"))
        #expect(text.contains("AIRCRAFT: OO-ABC C172"))
        #expect(text.contains("ROUTE CHECK") && text.contains("[WARNING] Insufficient fuel"))
        #expect(text.contains("PLOG Local <test>"))
        #expect(text.contains("FUEL PLAN") && text.contains("  Final reserve (30 min, day): 15.0 L"))
        #expect(text.contains("DAYLIGHT (UTC)"))
        #expect(text.contains("AIRSPACE") && text.contains("CLEARANCE REQUIRED"))
        #expect(text.contains("FREQUENCIES") && text.contains("En route: EBXX TMA Test <Approach> 118.250"))
        #expect(text.contains("VERTICAL CONFLICTS"))
        #expect(text.contains("MASS & BALANCE\nW&B within limits"))
        #expect(text.contains("NOTAM <B>\nEBBR <b>crane</b> & works"))

        // A bare route still produces a valid pack.
        let bare = BriefingPack(route: Route(), generatedAt: Fixtures.summerMorning)
        #expect(bare.title == "Briefing New route")
        #expect(bare.html().contains("<h2>Route summary</h2>"))
        #expect(bare.plainText().contains("ROUTE: \n") || bare.plainText().contains("ROUTE: "))
    }
}
