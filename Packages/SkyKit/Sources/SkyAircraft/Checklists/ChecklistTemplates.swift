import Foundation
import SkyCore

/// Generic single-engine piston checklists built from SkyCore `Checklist` types.
///
/// They are clearly labelled GENERIC: they follow common training practice for simple
/// single-engine pistons (carburettor, fixed pitch, fixed gear) and are meant as a
/// starting point to be edited into the aircraft's own POH/AFM checklist. Items that do
/// not exist on a given aircraft (fuel pump, carburettor heat, mixture on FADEC engines…)
/// must be removed or replaced. ALWAYS FOLLOW THE POH/AFM.
///
/// When an aircraft profile is given, its speeds (Vr, Vy, best glide, Vso) are inserted
/// in the responses; otherwise the response says "see POH".
public enum ChecklistTemplates {
    /// Shown as the first item of every generic checklist.
    public static let disclaimer = "GENERIC checklist — not specific to any aircraft type. Always follow the POH/AFM."

    public static let normalProceduresName = "Generic single-engine piston — normal procedures"
    public static let emergencyProceduresName = "Generic single-engine piston — emergency procedures"

    /// Prefix used for the checklist names when built for an aircraft ("OO-ABC · …").
    static func name(_ base: String, aircraft: AircraftProfile?) -> String {
        guard let a = aircraft, !a.registration.isEmpty, a.registration != "TEMPLATE" else { return base }
        return "\(a.registration) · \(base)"
    }

    /// True for checklists produced by this library (by name), so the app can badge them.
    public static func isGeneric(_ checklist: Checklist) -> Bool {
        checklist.name.hasSuffix(normalProceduresName) || checklist.name.hasSuffix(emergencyProceduresName)
    }

    /// Normal and emergency checklists.
    public static func all(for aircraft: AircraftProfile? = nil) -> [Checklist] {
        [normalProcedures(for: aircraft), emergencyProcedures(for: aircraft)]
    }

    // MARK: - Helpers

    static func item(_ challenge: String, _ response: String, critical: Bool = false) -> ChecklistItem {
        ChecklistItem(challenge: challenge, response: response, isCritical: critical)
    }

    static func section(_ title: String, _ phase: ChecklistPhase, _ items: [ChecklistItem]) -> ChecklistSection {
        ChecklistSection(title: title, phase: phase, items: items)
    }

    static func readFirst() -> ChecklistSection {
        section("Read first", .other, [item("Generic checklist", disclaimer, critical: true)])
    }

    /// "68 KIAS" or "see POH".
    static func speed(_ kt: Double?) -> String {
        guard let kt, kt.isFinite, kt > 0 else { return "see POH" }
        return "\(Int(kt.rounded())) KIAS"
    }

    struct SpeedSet {
        var vr: String, vy: String, bestGlide: String, approach: String
        init(_ a: AircraftProfile?) {
            let p = a?.performance
            vr = ChecklistTemplates.speed(p?.vrKIAS)
            vy = ChecklistTemplates.speed(p?.vyKIAS)
            bestGlide = ChecklistTemplates.speed(p?.bestGlideKIAS)
            approach = ChecklistTemplates.speed(p.map { 1.3 * $0.vsoKIAS })
        }
    }

    // MARK: - Normal procedures

    /// Preflight walk-around → shutdown.
    public static func normalProcedures(for aircraft: AircraftProfile? = nil) -> Checklist {
        let s = SpeedSet(aircraft)
        let sections: [ChecklistSection] = [
            readFirst(),
            section("Preflight — documents & planning", .preflight, [
                item("Documents (CofR, ARC/CofA, insurance, radio licence, POH, W&B)", "ON BOARD, VALID"),
                item("Pilot licence, medical, ID", "ON PERSON"),
                item("Weather, NOTAMs, AUP (TRA/TSA), route, alternates", "CHECKED"),
                item("Fuel plan (incl. final reserve)", "CHECKED"),
                item("Mass & balance, take-off & landing performance", "CHECKED"),
            ]),
            section("Preflight — walk-around", .preflight, [
                item("Magnetos / ignition", "OFF, KEY OUT", critical: true),
                item("Master switch", "ON — check fuel gauges, lights, stall warner, flaps — then OFF"),
                item("Control lock, pitot cover, tie-downs, chocks", "REMOVED"),
                item("Fuel quantity", "CHECKED VISUALLY / DIPSTICK", critical: true),
                item("Fuel caps", "SECURE"),
                item("Fuel drains (all sumps)", "SAMPLED — correct grade, no water or sediment", critical: true),
                item("Oil level, oil cap and dipstick", "CHECKED, SECURE"),
                item("Propeller and spinner", "NO NICKS OR CRACKS, SECURE"),
                item("Air intake, cowlings, exhaust", "CLEAR, SECURE"),
                item("Landing gear, tyres, brakes", "CONDITION, INFLATION, NO LEAKS"),
                item("Wings, flaps, ailerons, hinges", "CONDITION, FREE MOVEMENT"),
                item("Pitot tube, static ports, fuel vents", "CLEAR"),
                item("Empennage, rudder, elevator, trim tab", "CONDITION, SECURE"),
                item("Antennas, lights, windows", "CONDITION"),
                item("Doors and baggage door", "SECURE"),
            ]),
            section("Before start", .beforeStart, [
                item("Passenger briefing (belts, doors, exits, extinguisher, sterile cockpit)", "COMPLETE"),
                item("Seats, belts, harnesses", "ADJUSTED, LOCKED, FASTENED"),
                item("Doors", "CLOSED AND LOCKED"),
                item("Parking brake", "SET"),
                item("Circuit breakers", "IN"),
                item("Avionics and electrical equipment", "OFF"),
                item("Fuel selector", "ON / CORRECT TANK"),
                item("Flight controls", "FREE AND CORRECT"),
            ]),
            section("Engine start", .engineStart, [
                item("Mixture", "RICH (as POH)"),
                item("Carburettor heat", "COLD"),
                item("Throttle", "OPEN ≈ 1 cm"),
                item("Fuel pump / primer", "AS REQUIRED (POH)"),
                item("Master switch, beacon", "ON"),
                item("Propeller area", "CLEAR — \"CLEAR PROP!\"", critical: true),
                item("Starter", "ENGAGE, release when the engine fires"),
                item("Oil pressure", "RISING WITHIN 30 s (else shut down)", critical: true),
                item("RPM", "1000–1200"),
                item("Ammeter / alternator", "CHARGING"),
                item("Avionics", "ON"),
                item("Fuel pump", "OFF — check fuel pressure (as POH)"),
            ]),
            section("Taxi", .taxi, [
                item("ATIS / aerodrome information", "OBTAINED"),
                item("Altimeter", "SET QNH, check elevation"),
                item("Radio call / taxi clearance", "OBTAINED, READ BACK"),
                item("Brakes", "CHECK when moving off"),
                item("Flight instruments (turn coordinator, DI, compass, AI)", "CHECK in turns"),
            ]),
            section("Run-up", .runUp, [
                item("Parking brake", "SET, nose into wind if possible"),
                item("Fuel selector", "CORRECT TANK"),
                item("Mixture", "RICH"),
                item("Engine instruments", "IN THE GREEN"),
                item("Throttle", "RUN-UP RPM (POH)"),
                item("Magnetos", "CHECK — drop and difference within POH limits", critical: true),
                item("Carburettor heat", "CHECK (RPM drop), then COLD"),
                item("Suction / vacuum, ammeter", "CHECK"),
                item("Idle", "CHECK, then 1000–1200 RPM"),
            ]),
            section("Before take-off", .beforeTakeoff, [
                item("Trim", "SET FOR TAKE-OFF"),
                item("Throttle friction", "SET"),
                item("Mixture", "RICH (lean only as POH for high density altitude)"),
                item("Fuel", "ON, correct tank, pump as POH, quantity checked", critical: true),
                item("Flaps", "SET FOR TAKE-OFF"),
                item("Instruments", "DI aligned with compass, altimeter QNH"),
                item("Transponder, lights", "ALT, ON"),
                item("Flight controls", "FULL AND FREE", critical: true),
                item("Doors, harnesses", "SECURE"),
                item("Take-off briefing (abort point, engine failure plan, Vr \(s.vr), Vy \(s.vy))", "COMPLETE"),
                item("Approach and runway", "CLEAR — clearance received"),
            ]),
            section("Take-off", .takeoff, [
                item("Runway heading vs DI", "CHECK"),
                item("Throttle", "FULL — check static RPM and engine instruments"),
                item("Airspeed", "ALIVE"),
                item("Rotate", s.vr),
                item("Climb", "Vy \(s.vy)"),
                item("Flaps", "UP at a safe height (POH)"),
                item("Fuel pump", "OFF at a safe altitude (as POH)"),
            ]),
            section("Climb", .climb, [
                item("Airspeed", "Vy \(s.vy) / cruise climb"),
                item("Power, mixture", "AS POH"),
                item("Engine temperatures and pressures", "MONITOR"),
                item("Lookout", "GENTLE WEAVES"),
            ]),
            section("Cruise", .cruise, [
                item("Power", "SET"),
                item("Mixture", "LEANED (as POH)"),
                item("Trim", "SET"),
                item("FREDA every 10–15 min (Fuel, Radio, Engine incl. carb heat, DI vs compass, Altimeter)", "CHECK"),
                item("Altimeter above 4500 ft in Belgium (transition altitude)", "1013 hPa when flying FLs"),
            ]),
            section("Descent", .descent, [
                item("Weather / ATIS", "OBTAINED"),
                item("Altimeter", "QNH"),
                item("Approach briefing (runway, circuit, frequencies, VAC)", "COMPLETE"),
                item("Mixture", "ENRICH progressively"),
                item("Carburettor heat", "AS REQUIRED (on at low power, as POH)"),
                item("Fuel", "FULLEST TANK"),
            ]),
            section("Approach (downwind)", .approach, [
                item("Brakes", "OFF, pressure checked"),
                item("Undercarriage", "DOWN (fixed)"),
                item("Mixture", "RICH"),
                item("Fuel", "ON, fullest tank, pump as POH", critical: true),
                item("Harnesses, doors", "SECURE"),
                item("Carburettor heat", "AS POH"),
                item("Landing light", "ON"),
            ]),
            section("Landing (final)", .landing, [
                item("Flaps", "AS REQUIRED"),
                item("Airspeed", "Final approach \(s.approach) (≈ 1.3 Vso, see POH)"),
                item("Runway", "CLEAR / cleared to land", critical: true),
                item("Go-around", "FULL POWER, carb heat COLD, flaps per POH"),
            ]),
            section("After landing", .afterLanding, [
                item("Runway", "VACATED"),
                item("Flaps", "UP"),
                item("Carburettor heat", "COLD"),
                item("Fuel pump", "OFF"),
                item("Transponder, lights", "AS REQUIRED"),
            ]),
            section("Shutdown", .shutdown, [
                item("Parking brake", "SET"),
                item("Avionics and electrical equipment", "OFF"),
                item("Magnetos dead-cut check", "AS POH"),
                item("Mixture", "IDLE CUT-OFF"),
                item("Magnetos", "OFF, KEY OUT", critical: true),
                item("Master switch", "OFF"),
                item("Fuel selector", "AS POH"),
                item("Control lock, chocks, tie-downs, covers", "INSTALLED"),
                item("Flight time, fuel, defects", "RECORDED (tech log)"),
            ]),
        ]
        return Checklist(name: name(normalProceduresName, aircraft: aircraft), aircraftID: aircraft?.id, sections: sections)
    }

    // MARK: - Emergency procedures

    /// Generic emergency procedures.
    public static func emergencyProcedures(for aircraft: AircraftProfile? = nil) -> Checklist {
        let s = SpeedSet(aircraft)
        let sections: [ChecklistSection] = [
            readFirst(),
            section("Engine fire during start", .emergency, [
                item("Starter", "KEEP CRANKING (draws the fire into the engine)", critical: true),
                item("If the engine starts", "Run ≈ 1700 RPM for a few minutes, then shut down and inspect"),
                item("If it does not start — throttle", "FULL OPEN"),
                item("Mixture", "IDLE CUT-OFF", critical: true),
                item("Fuel selector, fuel pump", "OFF", critical: true),
                item("Magnetos, master switch", "OFF"),
                item("Aircraft", "EVACUATE with the extinguisher"),
                item("Fire", "EXTINGUISH; do not fly before inspection"),
            ]),
            section("Engine failure during the take-off run", .emergency, [
                item("Throttle", "IDLE", critical: true),
                item("Brakes", "APPLY, keep straight", critical: true),
                item("Flaps", "UP"),
                item("Mixture", "IDLE CUT-OFF"),
                item("Magnetos, master switch", "OFF if the aircraft will overrun"),
            ]),
            section("Engine failure after take-off", .emergency, [
                item("Airspeed", "BEST GLIDE \(s.bestGlide) — LOWER THE NOSE IMMEDIATELY", critical: true),
                item("Landing area", "AHEAD, within ±30° of the nose", critical: true),
                item("Turn back", "DO NOT, unless height and training allow"),
                item("Flaps", "AS REQUIRED"),
                item("Fuel selector", "OFF (time permitting)"),
                item("Mixture", "IDLE CUT-OFF"),
                item("Magnetos", "OFF"),
                item("Master switch", "OFF (after flaps are set)"),
                item("Doors", "UNLATCH before touchdown"),
                item("Touchdown", "SLOWEST SAFE SPEED, wings level"),
            ]),
            section("Engine failure in flight / forced landing", .emergency, [
                item("Airspeed", "BEST GLIDE \(s.bestGlide)", critical: true),
                item("Field", "SELECT — wind, size, surface, slope, obstacles", critical: true),
                item("Fuel selector", "OTHER TANK"),
                item("Fuel pump", "ON"),
                item("Mixture", "RICH"),
                item("Carburettor heat", "HOT"),
                item("Magnetos", "LEFT, RIGHT, BOTH"),
                item("Primer", "IN AND LOCKED"),
                item("MAYDAY", "current frequency or 121.5 MHz", critical: true),
                item("Transponder", "7700"),
                item("Passengers", "BRIEFED — brace position, doors"),
                item("Fuel selector, mixture, magnetos", "OFF / IDLE CUT-OFF / OFF (engine not restarting)"),
                item("Flaps", "AS REQUIRED"),
                item("Master switch", "OFF (after the last flap selection)"),
                item("Doors", "UNLATCH before touchdown"),
                item("Touchdown", "SLOWEST SAFE SPEED"),
            ]),
            section("Engine fire in flight", .emergency, [
                item("Mixture", "IDLE CUT-OFF", critical: true),
                item("Fuel selector", "OFF", critical: true),
                item("Fuel pump", "OFF"),
                item("Master switch", "OFF"),
                item("Cabin heat and air", "OFF / CLOSED (as POH)"),
                item("Airspeed", "AS POH to extinguish the fire"),
                item("Forced landing", "EXECUTE — do not restart"),
            ]),
            section("Electrical fire / smoke", .emergency, [
                item("Master switch", "OFF", critical: true),
                item("Avionics and all electrical switches", "OFF"),
                item("Vents and cabin heat", "CLOSED (until the fire is out)"),
                item("Fire extinguisher", "USE"),
                item("Ventilate", "OPEN VENTS when the fire is out"),
                item("If electrical power is essential", "Master ON, then items one by one, watching for smoke (as POH)"),
                item("Land", "AS SOON AS POSSIBLE", critical: true),
            ]),
            section("Rough running / carburettor icing", .emergency, [
                item("Carburettor heat", "HOT — icing is common in humid Belgian air, even at +25 °C", critical: true),
                item("Mixture", "RICH, then adjust for smoothest running"),
                item("Fuel selector", "OTHER TANK"),
                item("Fuel pump", "ON"),
                item("Magnetos", "LEFT, RIGHT, BOTH — select the smoothest"),
                item("Primer", "IN AND LOCKED"),
                item("Throttle", "SMOOTHEST SETTING"),
                item("Plan", "LAND AT THE NEAREST SUITABLE AERODROME; keep a field in reach"),
            ]),
            section("Radio failure", .emergency, [
                item("Volume, squelch, frequency, PTT, headset plugs", "CHECK"),
                item("Avionics master, circuit breakers", "CHECK"),
                item("Previous frequency, second radio, handheld", "TRY"),
                item("Transponder", "7600", critical: true),
                item("Transmit blind", "\"TRANSMITTING BLIND\" — position and intentions, twice"),
                item("Listen", "Current frequency and 121.5 MHz (the receiver may still work)"),
                item("Weather", "REMAIN IN VMC", critical: true),
                item("Not yet in controlled airspace", "DO NOT ENTER — land at the nearest suitable aerodrome"),
                item("Already cleared into a CTR", "Follow the radio-failure procedure of the aerodrome (AIP Belgium AD 2 / VAC); watch for light signals"),
                item("After landing", "INFORM the ATS unit by telephone"),
                item("Reference", "AIP Belgium ENR 1 and the VAC — verify the current procedure"),
            ]),
            section("Lost procedure", .emergency, [
                item("Aviate", "FLY THE AIRCRAFT — do not panic", critical: true),
                item("Heading", "HOLD, NOTE THE TIME"),
                item("DI vs compass", "CHECK ALIGNED"),
                item("Fuel, daylight, weather", "ASSESS"),
                item("GPS / moving map position", "CHECK"),
                item("Climb", "IF airspace and cloud permit (radio range, view)"),
                item("Communicate", "Brussels Information / current unit; 121.5 MHz (PAN PAN if appropriate)"),
                item("Transponder", "7700 if in distress and unable to make contact"),
                item("Line feature", "FIND ONE — motorway, canal, river (Meuse, Scheldt), coastline"),
                item("Memory aid", "Confess · Climb · Conserve · Communicate · Comply"),
                item("Still lost, fuel or daylight low", "PRECAUTIONARY LANDING while you still have power", critical: true),
            ]),
            section("Precautionary landing", .emergency, [
                item("Field", "SELECT, note wind"),
                item("MAYDAY / PAN PAN", "AS APPROPRIATE"),
                item("Inspection pass", "AT A SAFE HEIGHT, into wind along the landing direction"),
                item("Circuit", "LOW, tight, keep the field in sight"),
                item("Before touchdown", "Harnesses tight, doors unlatched"),
                item("Touchdown", "Short-field technique, \(s.approach)"),
            ]),
        ]
        return Checklist(name: name(emergencyProceduresName, aircraft: aircraft), aircraftID: aircraft?.id, sections: sections)
    }
}
