import Foundation
import SkyCore

/// Turns a parsed flight plan back into a SkyCore `Route` by looking up its
/// aerodromes and points in an `AviationDatabase` — e.g. to show an imported
/// FPL on the map.
///
/// Designators are not globally unique, so each is resolved to the matching
/// object nearest to the previous resolved point. Bearing/distance points use
/// the navaid's published variation when available, otherwise the injected
/// magnetic model. ATS routes (airways) cannot be expanded and are reported as
/// unresolved.
public struct FPLRouteResolver: Sendable {
    public struct Resolution: Hashable, Sendable {
        public var route: Route
        /// Tokens or aerodromes that could not be resolved.
        public var unresolved: [String]
    }

    public var database: AviationDatabase
    public var magneticModel: any MagneticModel
    /// Date for the magnetic model.
    public var date: Date

    public init(database: AviationDatabase, magneticModel: any MagneticModel = MagneticVariation.defaultModel, date: Date = Date()) {
        self.database = database
        self.magneticModel = magneticModel
        self.date = date
    }

    public func resolve(_ plan: ICAOFlightPlan) -> Resolution {
        var unresolved: [String] = []
        var waypoints: [RouteWaypoint] = []
        var previous: Coordinate?

        func aerodrome(_ code: String, zzzz: String?) -> RouteWaypoint? {
            let c = FPLText.code(code)
            if c == "ZZZZ" || c == "AFIL" {
                guard let text = zzzz else { return nil }
                let tokens = FPLText.tokens(text)
                guard let pos = tokens.lazy.compactMap({ FPLSignificantPoint.parseCoordinate($0) }).first else { return nil }
                let name = tokens.filter { FPLSignificantPoint.parseCoordinate($0) == nil }.joined(separator: " ")
                return RouteWaypoint(name: name.isEmpty ? CoordinateFormat.icaoMinutes(pos) : name, kind: .coordinate, coordinate: pos)
            }
            guard let a = database.airports.first(where: { ($0.icao ?? "").uppercased() == c || $0.id.uppercased() == c }) else { return nil }
            return .airport(a)
        }

        func nearest<T>(_ items: [T], _ coordinate: (T) -> Coordinate) -> T? {
            guard let ref = previous else { return items.first }
            return items.min { Geodesy.distanceNM(ref, coordinate($0)) < Geodesy.distanceNM(ref, coordinate($1)) }
        }

        func point(_ p: FPLSignificantPoint) -> RouteWaypoint? {
            switch p {
            case .coordinate(let c, let t):
                return RouteWaypoint(name: t, kind: .coordinate, coordinate: c)
            case .designator(let d):
                if let n = nearest(database.navaids.filter { $0.ident.uppercased() == d }, \.coordinate) { return .navaid(n) }
                if let r = nearest(database.reportingPoints.filter { $0.ident.uppercased() == d }, \.coordinate) { return .reportingPoint(r) }
                if let a = database.airports.first(where: { ($0.icao ?? "").uppercased() == d }) { return .airport(a) }
                return nil
            case .bearingDistance(let ref, let bearing, let distance):
                guard let n = nearest(database.navaids.filter { $0.ident.uppercased() == ref }, \.coordinate) else { return nil }
                let variation = n.magneticVariation ?? magneticModel.variation(at: n.coordinate, date: date)
                let trueBearing = Geodesy.normalize(Double(bearing) + variation)
                let c = Geodesy.destination(from: n.coordinate, bearing: trueBearing, distanceNM: Double(distance))
                return RouteWaypoint(name: p.text, identifier: p.text, kind: .coordinate, coordinate: c)
            }
        }

        if let dep = aerodrome(plan.departureAerodrome, zzzz: plan.otherInformation(.dep)) {
            waypoints.append(dep)
            previous = dep.coordinate
        } else {
            unresolved.append(FPLText.code(plan.departureAerodrome))
        }

        for element in plan.routeElements {
            switch element {
            case .point(let p), .pointWithSpeedAndLevel(let p, _, _):
                guard var wp = point(p) else { unresolved.append(p.text); continue }
                if case .pointWithSpeedAndLevel(_, _, let level) = element, let ft = level.approximateAltitudeFt {
                    wp.legAltitudeFt = ft
                }
                waypoints.append(wp)
                previous = wp.coordinate
            case .atsRoute(let r), .unrecognized(let r), .cruiseClimb(let r):
                unresolved.append(r)
            case .direct, .changeToVFR, .changeToIFR, .truncation:
                break
            }
        }

        if let dest = aerodrome(plan.destinationAerodrome, zzzz: plan.otherInformation(.dest)) {
            waypoints.append(dest)
        } else {
            unresolved.append(FPLText.code(plan.destinationAerodrome))
        }

        var alternates: [RouteWaypoint] = []
        let altnTokens = FPLText.tokens(plan.otherInformation(.altn) ?? "")
        for alt in plan.alternateAerodromes {
            if FPLText.code(alt) == "ZZZZ" {
                // ALTN/ may list several "NAME POSITION" groups; take the next coordinate in order.
                let coords = altnTokens.compactMap(FPLSignificantPoint.parseCoordinate)
                let index = alternates.filter { $0.kind == .coordinate }.count
                if index < coords.count {
                    alternates.append(RouteWaypoint(name: CoordinateFormat.icaoMinutes(coords[index]), kind: .coordinate, coordinate: coords[index]))
                } else {
                    unresolved.append("ZZZZ")
                }
            } else if let a = aerodrome(alt, zzzz: nil) {
                alternates.append(a)
            } else {
                unresolved.append(FPLText.code(alt))
            }
        }

        let cruise = plan.cruisingLevel.approximateAltitudeFt ?? Route().cruiseAltitudeFt
        let departure = plan.departureDate
        let route = Route(name: "", waypoints: waypoints, cruiseAltitudeFt: cruise, alternates: alternates,
                          plannedDeparture: departure)
        return Resolution(route: route, unresolved: unresolved)
    }
}
