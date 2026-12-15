import SkyCore
import SwiftUI
import UIKit

/// How an airspace polygon is drawn on the moving map (MapKit renderer settings).
///
/// Produced by `Palette.airspaceStyle(...)` in the spirit of the ICAO 1:500 000 chart.
struct AirspaceStyle: Equatable {
    /// Outline colour.
    var strokeColor: UIColor
    /// Interior colour, always with a low alpha so the base map stays readable.
    var fillColor: UIColor
    /// Outline width in screen points.
    var lineWidth: CGFloat
    /// Dash pattern in screen points, nil for a solid line.
    var dashPattern: [NSNumber]?
    /// Whether a diagonal hatch band is drawn inside the boundary (R/D/P areas).
    var hatched: Bool
    /// False when this airspace is not drawn at all (class G, by default).
    var isVisible: Bool

    /// SwiftUI colour of the outline, for badges and legends.
    var color: Color { Color(uiColor: strokeColor) }
}

/// The SkyControl aviation colour system.
///
/// UIKit colours (`…UI`) feed MapKit renderers and annotation images; SwiftUI colours are
/// bridges of the same values. Night variants are derived with `adjusted(_:night:)`.
enum Palette {
    // MARK: Helpers

    /// A colour from a 0xRRGGBB literal.
    static func ui(_ hex: UInt32, alpha: CGFloat = 1) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
    }

    /// Night variant of a map colour: dimmed and slightly desaturated so the chart does
    /// not destroy night vision. Returns the colour unchanged by day.
    static func adjusted(_ color: UIColor, night: Bool) -> UIColor {
        guard night else { return color }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) else { return color }
        return UIColor(hue: h, saturation: min(1, s * 0.9), brightness: b * 0.72, alpha: a)
    }

    // MARK: Airspace colours (ICAO chart spirit)

    /// Controlled airspace (CTR, TMA, CTA, ATZ): ICAO blue.
    static let airspaceBlueUI = ui(0x1F5FBF)
    /// Class A/B: darker blue.
    static let airspaceDarkBlueUI = ui(0x163F86)
    /// Military CTR / MATZ: magenta.
    static let militaryMagentaUI = ui(0xB0128C)
    /// Restricted, danger, prohibited: red.
    static let restrictedRedUI = ui(0xD0161E)
    /// TRA, TSA, CBA: orange-red.
    static let reservedOrangeUI = ui(0xE2531B)
    /// Military low-flying areas.
    static let lowFlyingOrangeUI = ui(0xD97A00)
    /// Gliding and parachuting areas: yellow.
    static let sportYellowUI = ui(0xD4A000)
    /// TMZ / RMZ: grey, dashed.
    static let mandatoryZoneGreyUI = ui(0x6E6E73)
    /// FIR / UIR / FIS sectors: light grey.
    static let firGreyUI = ui(0x9AA0A6)
    /// NOTAM areas: orange.
    static let notamOrangeUI = ui(0xF08C1A)
    /// Airways and other airspace.
    static let otherGreyUI = ui(0x8E8E93)

    // MARK: Map symbols

    /// Controlled / international aerodromes.
    static let aerodromeControlledUI = ui(0x1C4FA0)
    /// Civil aerodromes.
    static let aerodromeCivilUI = ui(0x2A63C2)
    /// Military aerodromes.
    static let aerodromeMilitaryUI = ui(0x9B1C31)
    /// ULM fields.
    static let aerodromeULMUI = ui(0x2E8B57)
    /// Glider sites.
    static let aerodromeGliderUI = ui(0x6A4FC1)
    /// Heliports.
    static let heliportUI = ui(0x1C4FA0)
    /// Closed aerodromes.
    static let closedUI = ui(0x7C7C80)
    /// VOR / DME / TACAN.
    static let navaidBlueUI = ui(0x2457A6)
    /// NDB.
    static let ndbPurpleUI = ui(0x8E4585)
    /// Visual reporting points.
    static let reportingPointUI = ui(0x1C4FA0)
    /// Obstacles (unlit, low).
    static let obstacleUI = ui(0x3A3A3C)
    /// Obstacles (lit or high).
    static let obstacleProminentUI = ui(0xD0161E)
    /// User waypoints.
    static let userWaypointUI = ui(0x0F9D8F)

    // MARK: Route, ownship, traffic

    /// Planned route.
    static let routeMagentaUI = ui(0xD6008C)
    /// Active leg.
    static let routeActiveUI = ui(0xFF2DAA)
    /// White casing under the route line.
    static let routeCasingUI = UIColor.white
    /// Passed route waypoints.
    static let routePassedUI = ui(0x8E8E93)
    /// Own aircraft.
    static let ownshipUI = ui(0xFFD60A)
    /// Own aircraft outline.
    static let ownshipOutlineUI = UIColor.black
    /// Non-threat traffic.
    static let trafficUI = ui(0x0A84FF)
    /// Threat traffic.
    static let trafficAlertUI = ui(0xFF3B30)
    /// Recorded track (breadcrumbs).
    static let breadcrumbUI = ui(0x5E5CE6)
    /// Glide range.
    static let glideRangeUI = ui(0x30A14E)
    /// Range rings.
    static let rangeRingUI = ui(0x48484A)
    /// Extended runway centre-lines.
    static let centerlineUI = ui(0x1C4FA0)
    /// Measure tool line.
    static let measureUI = ui(0xFF9F0A)
    /// Track-vector line.
    static let trackVectorUI = ui(0x111111)

    static let route = Color(uiColor: routeMagentaUI)
    static let routeActive = Color(uiColor: routeActiveUI)
    static let ownship = Color(uiColor: ownshipUI)
    static let traffic = Color(uiColor: trafficUI)
    static let trafficAlert = Color(uiColor: trafficAlertUI)
    static let notam = Color(uiColor: notamOrangeUI)

    // MARK: Flight categories (METAR)

    static let vfr = Color(uiColor: ui(0x2E9E44))
    static let mvfr = Color(uiColor: ui(0x1F6FEB))
    static let ifr = Color(uiColor: ui(0xD93025))
    static let lifr = Color(uiColor: ui(0xB517B5))
    static let unknownCategory = Color.gray

    /// Colour for a flight-category code ("VFR", "MVFR", "IFR", "LIFR"); grey otherwise.
    static func flightCategory(_ code: String?) -> Color {
        switch (code ?? "").uppercased() {
        case "VFR": return vfr
        case "MVFR": return mvfr
        case "IFR": return ifr
        case "LIFR": return lifr
        default: return unknownCategory
        }
    }

    /// UIKit colour for a flight-category code.
    static func flightCategoryUI(_ code: String?) -> UIColor {
        switch (code ?? "").uppercased() {
        case "VFR": return ui(0x2E9E44)
        case "MVFR": return ui(0x1F6FEB)
        case "IFR": return ui(0xD93025)
        case "LIFR": return ui(0xB517B5)
        default: return .systemGray
        }
    }

    // MARK: Alerts

    static let advisoryUI = ui(0x0A84FF)
    static let cautionUI = ui(0xF5A623)
    static let warningUI = ui(0xE5252A)
    static let advisory = Color(uiColor: advisoryUI)
    static let caution = Color(uiColor: cautionUI)
    static let warning = Color(uiColor: warningUI)

    /// Colour of an alert severity.
    static func color(for severity: AlertSeverity) -> Color {
        switch severity {
        case .advisory: return advisory
        case .caution: return caution
        case .warning: return warning
        }
    }

    /// UIKit colour of an alert severity.
    static func uiColor(for severity: AlertSeverity) -> UIColor {
        switch severity {
        case .advisory: return advisoryUI
        case .caution: return cautionUI
        case .warning: return warningUI
        }
    }

    // MARK: Night mode chrome

    /// Red-shifted accent used for controls at night.
    static let nightAccent = Color(uiColor: ui(0xE0443A))
    /// Very dark background for night panels.
    static let nightBackground = Color(uiColor: ui(0x0B0B0C))
    /// Dimmed text colour at night.
    static let nightText = Color(uiColor: ui(0xD9A39E))

    // MARK: Airspace styling

    /// Map style for an airspace.
    static func airspaceStyle(for airspace: Airspace, night: Bool = false, highlighted: Bool = false) -> AirspaceStyle {
        airspaceStyle(type: airspace.type, airspaceClass: airspace.airspaceClass, night: night, highlighted: highlighted)
    }

    /// Map style for an airspace type and class, ICAO-chart inspired:
    /// class C/D CTR & TMA blue, military CTR magenta, ATZ thin blue, class E dashed blue,
    /// class G hidden, TMZ/RMZ grey dashed, R/D/P red with hatch, TRA/TSA/CBA orange-red,
    /// gliding/para yellow, FIR light grey, NOTAM orange.
    static func airspaceStyle(type: AirspaceType, airspaceClass: AirspaceClass,
                              night: Bool = false, highlighted: Bool = false) -> AirspaceStyle {
        var style = baseAirspaceStyle(type: type, airspaceClass: airspaceClass)
        if highlighted {
            style.lineWidth *= 2
            style.fillColor = style.strokeColor.withAlphaComponent(0.22)
            style.isVisible = true
        }
        if night {
            style.strokeColor = adjusted(style.strokeColor, night: true)
            style.fillColor = adjusted(style.fillColor, night: true)
        }
        return style
    }

    /// Badge colour for lists ("What's here?", briefings).
    static func airspaceBadgeColor(type: AirspaceType, airspaceClass: AirspaceClass) -> Color {
        let style = baseAirspaceStyle(type: type, airspaceClass: airspaceClass)
        return style.isVisible ? Color(uiColor: style.strokeColor) : Color.gray
    }

    private static func baseAirspaceStyle(type: AirspaceType, airspaceClass: AirspaceClass) -> AirspaceStyle {
        let dashed: [NSNumber] = [8, 5]
        let fineDash: [NSNumber] = [4, 4]
        let longDash: [NSNumber] = [12, 6]

        func make(_ color: UIColor, fill: CGFloat, width: CGFloat, dash: [NSNumber]? = nil,
                  hatched: Bool = false, visible: Bool = true) -> AirspaceStyle {
            AirspaceStyle(strokeColor: color, fillColor: color.withAlphaComponent(fill), lineWidth: width,
                          dashPattern: dash, hatched: hatched, isVisible: visible)
        }

        // Uncontrolled class G airspace is not drawn, except for types that matter in G.
        let mattersInClassG: Set<AirspaceType> = [
            .restricted, .danger, .prohibited, .tra, .tsa, .cba, .lowFlyingArea, .glidingSector,
            .parachuting, .rmz, .tmz, .notam, .fir, .uir, .fisSector, .militaryCTR, .atz, .matz,
        ]

        switch type {
        case .ctr:
            switch airspaceClass {
            case .a, .b: return make(airspaceDarkBlueUI, fill: 0.10, width: 2.2)
            case .c, .d: return make(airspaceBlueUI, fill: 0.08, width: 2.0)
            case .e, .f: return make(airspaceBlueUI, fill: 0.05, width: 1.6, dash: dashed)
            case .g: return make(airspaceBlueUI, fill: 0.0, width: 1.0, dash: dashed, visible: false)
            case .unclassified: return make(airspaceBlueUI, fill: 0.06, width: 1.8)
            }
        case .militaryCTR:
            return make(militaryMagentaUI, fill: airspaceClass == .g ? 0.03 : 0.07, width: 2.0,
                        dash: airspaceClass == .g ? dashed : nil)
        case .tma, .cta:
            switch airspaceClass {
            case .a, .b: return make(airspaceDarkBlueUI, fill: 0.05, width: 1.8)
            case .c, .d: return make(airspaceBlueUI, fill: 0.04, width: 1.5)
            case .e, .f: return make(airspaceBlueUI, fill: 0.02, width: 1.2, dash: dashed)
            case .g: return make(airspaceBlueUI, fill: 0.0, width: 1.0, dash: dashed, visible: false)
            case .unclassified: return make(airspaceBlueUI, fill: 0.03, width: 1.4)
            }
        case .atz:
            return make(airspaceBlueUI, fill: 0.04, width: 1.0)
        case .matz:
            return make(militaryMagentaUI, fill: 0.03, width: 1.0, dash: dashed)
        case .rmz, .tmz:
            return make(mandatoryZoneGreyUI, fill: 0.03, width: 1.5, dash: dashed)
        case .restricted, .prohibited:
            return make(restrictedRedUI, fill: 0.06, width: 1.6, hatched: true)
        case .danger:
            return make(restrictedRedUI, fill: 0.05, width: 1.4, dash: dashed, hatched: true)
        case .tra, .tsa, .cba:
            return make(reservedOrangeUI, fill: 0.05, width: 1.5, dash: dashed)
        case .lowFlyingArea:
            return make(lowFlyingOrangeUI, fill: 0.03, width: 1.0, dash: fineDash)
        case .glidingSector, .parachuting:
            return make(sportYellowUI, fill: 0.08, width: 1.5)
        case .fisSector:
            return make(firGreyUI, fill: 0.0, width: 1.0, dash: fineDash)
        case .fir, .uir:
            return make(firGreyUI, fill: 0.0, width: 2.0, dash: longDash)
        case .airway:
            return make(otherGreyUI, fill: 0.02, width: 1.0, dash: fineDash,
                        visible: airspaceClass != .g)
        case .notam:
            return make(notamOrangeUI, fill: 0.10, width: 2.0, dash: [6, 4])
        case .other:
            let visible = airspaceClass != .g || mattersInClassG.contains(type)
            return make(otherGreyUI, fill: 0.03, width: 1.2, dash: dashed, visible: visible)
        }
    }
}
