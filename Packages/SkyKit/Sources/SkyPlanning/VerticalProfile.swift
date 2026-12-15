import Foundation
import SkyCore

/// Options for `VerticalProfileBuilder`.
///
/// Default clearances follow the SERA.5005(f) minimum heights for VFR away from
/// congested areas (500 ft above the ground or water, and 500 ft above the highest
/// obstacle within 150 m). Over congested areas SERA requires 1000 ft above the
/// highest obstacle within 600 m — SkyControl cannot detect congested areas, so
/// raise the margins when flying over towns. The MSA (highest terrain/obstacle
/// within the corridor + 1000 ft, rounded up to 100 ft) is a planning figure,
/// not a regulatory minimum.
public struct VerticalProfileOptions: Codable, Hashable, Sendable {
    /// Distance between samples, NM (default 0.5).
    public var sampleSpacingNM: Double
    /// Half-width of the corridor in which obstacles are considered for the samples and conflicts, NM.
    public var obstacleCorridorNM: Double
    /// Required clearance above terrain, ft.
    public var terrainClearanceFt: Double
    /// Required clearance above obstacles, ft.
    public var obstacleClearanceFt: Double
    /// Half-width of the MSA corridor either side of each leg, NM (default 5).
    public var msaCorridorNM: Double
    /// Margin added to the highest terrain/obstacle for the MSA, ft (default 1000).
    public var msaMarginFt: Double
    /// Grid spacing used to search the terrain inside the MSA corridor, NM.
    public var msaTerrainSampleSpacingNM: Double
    /// Terrain/obstacle conflicts are not reported within this distance of the
    /// departure and destination (take-off and landing are exempt from SERA.5005(f)).
    public var terminalExemptionNM: Double
    /// QNH used to convert flight-level airspace limits (nil = 1013.25 hPa).
    public var qnhHPa: Double?
    /// Airspace types for which no slab is produced (FIR/UIR span the whole chart).
    public var excludedSlabTypes: Set<AirspaceType>
    /// Safety cap on the number of samples; the spacing grows for very long routes.
    public var maximumSamples: Int

    public init(sampleSpacingNM: Double = 0.5, obstacleCorridorNM: Double = 1.0, terrainClearanceFt: Double = 500,
                obstacleClearanceFt: Double = 500, msaCorridorNM: Double = 5, msaMarginFt: Double = 1000,
                msaTerrainSampleSpacingNM: Double = 1.0, terminalExemptionNM: Double = 2.0, qnhHPa: Double? = nil,
                excludedSlabTypes: Set<AirspaceType> = [.fir, .uir], maximumSamples: Int = 4000) {
        self.sampleSpacingNM = sampleSpacingNM
        self.obstacleCorridorNM = obstacleCorridorNM
        self.terrainClearanceFt = terrainClearanceFt
        self.obstacleClearanceFt = obstacleClearanceFt
        self.msaCorridorNM = msaCorridorNM
        self.msaMarginFt = msaMarginFt
        self.msaTerrainSampleSpacingNM = msaTerrainSampleSpacingNM
        self.terminalExemptionNM = terminalExemptionNM
        self.qnhHPa = qnhHPa
        self.excludedSlabTypes = excludedSlabTypes
        self.maximumSamples = maximumSamples
    }
}

/// One sample of the vertical profile.
public struct VerticalProfileSample: Codable, Hashable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var distanceNM: Double
    public var coordinate: Coordinate
    public var legIndex: Int
    /// Planned altitude (with climb and descent), ft AMSL.
    public var plannedAltitudeFt: Double
    /// Terrain elevation, ft AMSL, when an elevation provider is available.
    public var terrainFt: Double?
    /// Highest obstacle within the corridor around this sample's stretch of route.
    public var highestObstacle: Obstacle?

    public init(index: Int, distanceNM: Double, coordinate: Coordinate, legIndex: Int, plannedAltitudeFt: Double,
                terrainFt: Double?, highestObstacle: Obstacle?) {
        self.index = index
        self.distanceNM = distanceNM
        self.coordinate = coordinate
        self.legIndex = legIndex
        self.plannedAltitudeFt = plannedAltitudeFt
        self.terrainFt = terrainFt
        self.highestObstacle = highestObstacle
    }

    /// Planned altitude above the terrain, when known.
    public var heightAboveTerrainFt: Double? { terrainFt.map { plannedAltitudeFt - $0 } }
}

/// An airspace drawn on the profile: the stretch of route below/through it and its vertical limits.
public struct VerticalProfileAirspaceSlab: Codable, Hashable, Sendable, Identifiable {
    public var id: String { "\(airspace.id)@\(PlanningFormat.fixed(startDistanceNM, 3))" }
    public var airspace: Airspace
    public var startDistanceNM: Double
    public var endDistanceNM: Double
    public var startLegIndex: Int
    public var endLegIndex: Int
    /// Lower limit in ft AMSL (lowest value along the stretch for AGL/GND limits).
    public var lowerFt: Double
    /// Upper limit in ft AMSL (highest value along the stretch; `.infinity` for UNL).
    public var upperFt: Double
    /// Distance intervals where the planned altitude is inside the slab.
    public var penetrationIntervals: [ClosedRange<Double>]

    public init(airspace: Airspace, startDistanceNM: Double, endDistanceNM: Double, startLegIndex: Int, endLegIndex: Int,
                lowerFt: Double, upperFt: Double, penetrationIntervals: [ClosedRange<Double>]) {
        self.airspace = airspace
        self.startDistanceNM = startDistanceNM
        self.endDistanceNM = endDistanceNM
        self.startLegIndex = startLegIndex
        self.endLegIndex = endLegIndex
        self.lowerFt = lowerFt
        self.upperFt = upperFt
        self.penetrationIntervals = penetrationIntervals
    }

    public var isPenetrated: Bool { !penetrationIntervals.isEmpty }
    /// Upper limit clamped for drawing (UNL → `ceiling`).
    public func upperFtForDisplay(ceiling: Double) -> Double { upperFt.isFinite ? upperFt : ceiling }
    /// "EBBR CTR (D) 0 ft – 2500 ft".
    public var label: String { "\(airspace.title) \(airspace.lower) – \(airspace.upper)" }
}

/// A planned-altitude conflict found on the vertical profile.
public struct VerticalProfileConflict: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Inside an airspace that requires clearance/permission or is special-use.
        case airspace
        /// Below terrain + terrain clearance.
        case terrain
        /// Below obstacle + obstacle clearance.
        case obstacle
    }

    public var id: String { "\(kind.rawValue)-\(relatedID ?? "")-\(PlanningFormat.fixed(startDistanceNM, 3))" }
    public var kind: Kind
    public var startDistanceNM: Double
    public var endDistanceNM: Double
    public var legIndex: Int
    public var airspace: Airspace?
    public var obstacle: Obstacle?
    /// Lowest planned altitude within the conflict.
    public var plannedAltitudeFt: Double
    /// Minimum altitude that would clear the terrain/obstacle with the margin.
    public var requiredAltitudeFt: Double?
    public var message: String

    public init(kind: Kind, startDistanceNM: Double, endDistanceNM: Double, legIndex: Int, airspace: Airspace? = nil,
                obstacle: Obstacle? = nil, plannedAltitudeFt: Double, requiredAltitudeFt: Double? = nil, message: String) {
        self.kind = kind
        self.startDistanceNM = startDistanceNM
        self.endDistanceNM = endDistanceNM
        self.legIndex = legIndex
        self.airspace = airspace
        self.obstacle = obstacle
        self.plannedAltitudeFt = plannedAltitudeFt
        self.requiredAltitudeFt = requiredAltitudeFt
        self.message = message
    }

    public var relatedID: String? { airspace?.id ?? obstacle?.id }
    /// Feet missing to clear terrain/obstacle with the margin.
    public var shortfallFt: Double? { requiredAltitudeFt.map { max(0, $0 - plannedAltitudeFt) } }
}

/// Minimum safe altitude of one leg.
public struct VerticalProfileLegMSA: Codable, Hashable, Sendable, Identifiable {
    public var id: Int { legIndex }
    public var legIndex: Int
    /// Highest terrain/obstacle in the corridor + margin, rounded up to 100 ft; nil without data.
    public var msaFt: Double?
    public var highestTerrainFt: Double?
    public var highestObstacle: Obstacle?
    public var plannedAltitudeFt: Double

    public init(legIndex: Int, msaFt: Double?, highestTerrainFt: Double?, highestObstacle: Obstacle?, plannedAltitudeFt: Double) {
        self.legIndex = legIndex
        self.msaFt = msaFt
        self.highestTerrainFt = highestTerrainFt
        self.highestObstacle = highestObstacle
        self.plannedAltitudeFt = plannedAltitudeFt
    }

    public var isBelowMSA: Bool { msaFt.map { plannedAltitudeFt < $0 - 0.5 } ?? false }
    /// Whether the obstacle (rather than terrain) sets the MSA.
    public var isObstacleControlled: Bool {
        guard let o = highestObstacle else { return false }
        return o.elevationFt >= (highestTerrainFt ?? -.infinity)
    }
}

/// A waypoint position on the profile's distance axis.
public struct VerticalProfileWaypointMarker: Codable, Hashable, Sendable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var label: String
    public var distanceNM: Double

    public init(index: Int, label: String, distanceNM: Double) {
        self.index = index
        self.label = label
        self.distanceNM = distanceNM
    }
}

/// A vertical cross-section of the route: planned altitude, terrain, obstacles,
/// airspace slabs, conflicts and per-leg MSA.
public struct VerticalProfile: Codable, Hashable, Sendable {
    public var totalDistanceNM: Double
    public var samples: [VerticalProfileSample]
    public var slabs: [VerticalProfileAirspaceSlab]
    public var conflicts: [VerticalProfileConflict]
    public var legMSAs: [VerticalProfileLegMSA]
    public var waypointMarkers: [VerticalProfileWaypointMarker]
    public var altitudeProfile: NavLogAltitudeProfile

    public init(totalDistanceNM: Double, samples: [VerticalProfileSample], slabs: [VerticalProfileAirspaceSlab],
                conflicts: [VerticalProfileConflict], legMSAs: [VerticalProfileLegMSA],
                waypointMarkers: [VerticalProfileWaypointMarker], altitudeProfile: NavLogAltitudeProfile) {
        self.totalDistanceNM = totalDistanceNM
        self.samples = samples
        self.slabs = slabs
        self.conflicts = conflicts
        self.legMSAs = legMSAs
        self.waypointMarkers = waypointMarkers
        self.altitudeProfile = altitudeProfile
    }

    public var highestTerrainFt: Double? { samples.compactMap(\.terrainFt).max() }
    public var highestObstacle: Obstacle? {
        samples.compactMap(\.highestObstacle).max { $0.elevationFt < $1.elevationFt }
    }
    public var hasConflicts: Bool { !conflicts.isEmpty }
    public func conflicts(of kind: VerticalProfileConflict.Kind) -> [VerticalProfileConflict] {
        conflicts.filter { $0.kind == kind }
    }

    /// A sensible top for a chart: everything of interest + 1000 ft, rounded up to 500 ft.
    public var suggestedChartCeilingFt: Double {
        var top = altitudeProfile.maximumAltitudeFt ?? 0
        top = max(top, highestTerrainFt ?? 0, highestObstacle?.elevationFt ?? 0)
        for slab in slabs where slab.lowerFt.isFinite { top = max(top, min(slab.lowerFt, top + 3000)) }
        return PlanningMath.roundUp(top + 1000, to: 500)
    }
}

/// Builds a `VerticalProfile` for a route.
public struct VerticalProfileBuilder: Sendable {
    public var options: VerticalProfileOptions

    public init(options: VerticalProfileOptions = VerticalProfileOptions()) {
        self.options = options
    }

    /// Whether planned altitude inside `airspace` is a conflict: it requires a
    /// clearance/permission, or it is special-use (prohibited, restricted, danger,
    /// TRA/TSA/CBA… whose activation must be checked).
    public static func isConflictAirspace(_ airspace: Airspace) -> Bool {
        airspace.requiresPermission || airspace.type.isSpecialUse || airspace.type == .prohibited
    }

    /// Builds the profile.
    /// - Parameters:
    ///   - navLog: when given, its climb/descent profile is used; otherwise each leg is level at its planned altitude.
    ///   - elevationProvider: terrain source (optional).
    ///   - obstacles: obstacles to consider (any area; filtered to the route corridor).
    ///   - airspaces: airspaces to draw and check (any area; filtered laterally).
    public func build(route: Route, navLog: NavLog? = nil, elevationProvider: (any ElevationProvider)? = nil,
                      obstacles: [Obstacle] = [], airspaces: [Airspace] = []) -> VerticalProfile {
        let geo = PlanningRouteGeometry(route: route)
        let profile = navLog?.altitudeProfile ?? NavLogAltitudeProfile.flat(route: route)
        let total = geo.totalDistanceNM
        let markers = zip(geo.waypoints.indices, geo.waypointDistances).map { i, d in
            VerticalProfileWaypointMarker(index: i, label: geo.waypoints[i].label, distanceNM: d)
        }
        guard !geo.waypoints.isEmpty else {
            return VerticalProfile(totalDistanceNM: 0, samples: [], slabs: [], conflicts: [], legMSAs: [],
                                   waypointMarkers: [], altitudeProfile: profile)
        }
        let qnh = options.qnhHPa
        func terrain(_ c: Coordinate) -> Double? {
            guard let e = elevationProvider?.elevationFt(at: c), e.isFinite else { return nil }
            return e
        }

        // MARK: Samples
        var spacing = max(0.05, options.sampleSpacingNM.isFinite ? options.sampleSpacingNM : 0.5)
        let cap = max(2, options.maximumSamples)
        if total / spacing + 1 > Double(cap) { spacing = total / Double(cap - 1) }
        var distances: [Double] = []
        if total <= 0 {
            distances = [0]
        } else {
            let count = Int((total / spacing).rounded(.down))
            distances = (0...count).map { Double($0) * spacing }
            if let last = distances.last, total - last > 1e-6 { distances.append(total) }
        }
        var samples: [VerticalProfileSample] = distances.enumerated().map { i, s in
            let pos = geo.position(atDistanceNM: s)
            return VerticalProfileSample(index: i, distanceNM: s, coordinate: pos.coordinate, legIndex: pos.legIndex,
                                         plannedAltitudeFt: profile.altitude(atDistanceNM: s),
                                         terrainFt: terrain(pos.coordinate), highestObstacle: nil)
        }

        // MARK: Obstacles near the route
        let obstacleCorridor = max(0, options.obstacleCorridorNM.isFinite ? options.obstacleCorridorNM : 1)
        let msaCorridor = max(0, options.msaCorridorNM.isFinite ? options.msaCorridorNM : 5)
        let searchBox = geo.boundingBox?.expanded(byNM: max(obstacleCorridor, msaCorridor) + 0.5)
        let candidateObstacles = obstacles.filter { o in
            o.coordinate.isValid && o.elevationFt.isFinite && (searchBox?.contains(o.coordinate) ?? false)
        }
        var projectedObstacles: [(obstacle: Obstacle, projection: RouteProjection)] = []
        for o in candidateObstacles {
            if let p = geo.project(o.coordinate), p.distanceNM <= obstacleCorridor { projectedObstacles.append((o, p)) }
        }
        for (o, p) in projectedObstacles where !samples.isEmpty {
            let idx = nearestSampleIndex(distances, p.alongNM)
            if let current = samples[idx].highestObstacle, current.elevationFt >= o.elevationFt { continue }
            samples[idx].highestObstacle = o
        }

        var conflicts: [VerticalProfileConflict] = []
        let exempt = max(0, options.terminalExemptionNM.isFinite ? options.terminalExemptionNM : 0)
        func isExempt(_ s: Double) -> Bool { s < exempt || s > total - exempt }

        // MARK: Terrain conflicts (runs of consecutive samples)
        let terrainMargin = options.terrainClearanceFt.isFinite ? options.terrainClearanceFt : 500
        var run: [VerticalProfileSample] = []
        func flushTerrainRun() {
            guard let first = run.first, let last = run.last else { return }
            let worst = run.max { a, b in
                ((a.terrainFt ?? 0) + terrainMargin - a.plannedAltitudeFt) < ((b.terrainFt ?? 0) + terrainMargin - b.plannedAltitudeFt)
            } ?? first
            let highest = run.compactMap(\.terrainFt).max() ?? 0
            let minPlanned = run.map(\.plannedAltitudeFt).min() ?? first.plannedAltitudeFt
            conflicts.append(VerticalProfileConflict(
                kind: .terrain, startDistanceNM: first.distanceNM, endDistanceNM: last.distanceNM, legIndex: worst.legIndex,
                plannedAltitudeFt: minPlanned, requiredAltitudeFt: highest + terrainMargin,
                message: "Planned altitude \(PlanningFormat.int(minPlanned)) ft is less than \(PlanningFormat.int(terrainMargin)) ft above terrain of \(PlanningFormat.int(highest)) ft between \(PlanningFormat.fixed(first.distanceNM, 1)) and \(PlanningFormat.fixed(last.distanceNM, 1)) NM."))
            run.removeAll()
        }
        for sample in samples {
            if let t = sample.terrainFt, !isExempt(sample.distanceNM), sample.plannedAltitudeFt < t + terrainMargin - 1e-6 {
                run.append(sample)
            } else {
                flushTerrainRun()
            }
        }
        flushTerrainRun()

        // MARK: Obstacle conflicts (merged when closer than 0.5 NM)
        let obstacleMargin = options.obstacleClearanceFt.isFinite ? options.obstacleClearanceFt : 500
        var obstacleHits: [(obstacle: Obstacle, along: Double, leg: Int, planned: Double)] = []
        for (o, p) in projectedObstacles where !isExempt(p.alongNM) {
            let planned = profile.altitude(atDistanceNM: p.alongNM)
            if planned < o.elevationFt + obstacleMargin - 1e-6 {
                obstacleHits.append((o, p.alongNM, p.legIndex, planned))
            }
        }
        obstacleHits.sort { $0.along < $1.along }
        var groupIndex = 0
        while groupIndex < obstacleHits.count {
            var group = [obstacleHits[groupIndex]]
            var j = groupIndex + 1
            while j < obstacleHits.count, let last = group.last, obstacleHits[j].along - last.along <= 0.5 {
                group.append(obstacleHits[j]); j += 1
            }
            let top = group.max { $0.obstacle.elevationFt < $1.obstacle.elevationFt } ?? group[0]
            let minPlanned = group.map(\.planned).min() ?? top.planned
            let name = top.obstacle.name.map { " (\($0))" } ?? ""
            conflicts.append(VerticalProfileConflict(
                kind: .obstacle, startDistanceNM: group.first?.along ?? top.along, endDistanceNM: group.last?.along ?? top.along,
                legIndex: top.leg, obstacle: top.obstacle, plannedAltitudeFt: minPlanned,
                requiredAltitudeFt: top.obstacle.elevationFt + obstacleMargin,
                message: "Planned altitude \(PlanningFormat.int(minPlanned)) ft is less than \(PlanningFormat.int(obstacleMargin)) ft above the \(top.obstacle.type.rawValue)\(name) of \(PlanningFormat.int(top.obstacle.elevationFt)) ft AMSL at \(PlanningFormat.fixed(top.along, 1)) NM" + (group.count > 1 ? " (\(group.count) obstacles)." : ".")))
            groupIndex = j
        }

        // MARK: Airspace slabs
        var slabs: [VerticalProfileAirspaceSlab] = []
        let routeBox = geo.boundingBox
        for airspace in airspaces where !options.excludedSlabTypes.contains(airspace.type) {
            guard let box = airspace.boundingBox, let rb = routeBox, box.intersects(rb) else { continue }
            let intervals = Self.routeIntervals(inside: airspace, geometry: geo)
            for interval in intervals {
                var lowers: [Double] = [], uppers: [Double] = []
                let inSamples = samples.filter { $0.distanceNM >= interval.lowerBound - 1e-9 && $0.distanceNM <= interval.upperBound + 1e-9 }
                var grounds: [Double?] = inSamples.map(\.terrainFt)
                if elevationProvider != nil {
                    grounds.append(terrain(geo.position(atDistanceNM: interval.lowerBound).coordinate))
                    grounds.append(terrain(geo.position(atDistanceNM: interval.upperBound).coordinate))
                }
                let knownGrounds = grounds.compactMap { $0 }
                if knownGrounds.isEmpty {
                    lowers.append(airspace.lower.altitudeFt(groundElevationFt: nil, qnh: qnh))
                    uppers.append(airspace.upper.altitudeFt(groundElevationFt: nil, qnh: qnh))
                } else {
                    for g in knownGrounds {
                        lowers.append(airspace.lower.altitudeFt(groundElevationFt: g, qnh: qnh))
                        uppers.append(airspace.upper.altitudeFt(groundElevationFt: g, qnh: qnh))
                    }
                }
                let lower = lowers.min() ?? 0
                let upper = uppers.max() ?? .infinity
                let inside = profile.intervals(withinLowerFt: lower, upperFt: upper,
                                               fromNM: interval.lowerBound, toNM: interval.upperBound)
                let slab = VerticalProfileAirspaceSlab(
                    airspace: airspace, startDistanceNM: interval.lowerBound, endDistanceNM: interval.upperBound,
                    startLegIndex: geo.legIndex(atDistanceNM: interval.lowerBound),
                    endLegIndex: geo.legIndex(atDistanceNM: max(interval.lowerBound, interval.upperBound - 1e-9)),
                    lowerFt: lower, upperFt: upper, penetrationIntervals: inside)
                slabs.append(slab)
                if Self.isConflictAirspace(airspace) {
                    for r in inside {
                        let range = profile.altitudeRange(fromNM: r.lowerBound, toNM: r.upperBound)
                        conflicts.append(VerticalProfileConflict(
                            kind: .airspace, startDistanceNM: r.lowerBound, endDistanceNM: r.upperBound,
                            legIndex: geo.legIndex(atDistanceNM: r.lowerBound), airspace: airspace,
                            plannedAltitudeFt: range.lowerBound,
                            message: "Planned altitude inside \(airspace.title) (\(airspace.lower) – \(airspace.upper)) from \(PlanningFormat.fixed(r.lowerBound, 1)) to \(PlanningFormat.fixed(r.upperBound, 1)) NM" + (airspace.requiresPermission ? ": clearance/permission required." : ": check activation.")))
                    }
                }
            }
        }
        slabs.sort { $0.startDistanceNM != $1.startDistanceNM ? $0.startDistanceNM < $1.startDistanceNM : $0.airspace.id < $1.airspace.id }
        conflicts.sort { $0.startDistanceNM != $1.startDistanceNM ? $0.startDistanceNM < $1.startDistanceNM : $0.kind.rawValue < $1.kind.rawValue }

        // MARK: MSA per leg
        var msas: [VerticalProfileLegMSA] = []
        for (k, leg) in geo.legs.enumerated() {
            let corridorObstacles = candidateObstacles.filter {
                Geodesy.distanceToSegmentNM($0.coordinate, leg.from.coordinate, leg.to.coordinate) <= msaCorridor + 1e-9
            }
            let topObstacle = corridorObstacles.max { $0.elevationFt < $1.elevationFt }
            let topTerrain = elevationProvider == nil ? nil : highestTerrain(leg: leg, length: geo.legLength(k),
                                                                             corridorNM: msaCorridor, terrain: terrain)
            let highest = [topTerrain, topObstacle?.elevationFt].compactMap { $0 }.max()
            let margin = options.msaMarginFt.isFinite ? options.msaMarginFt : 1000
            msas.append(VerticalProfileLegMSA(legIndex: k, msaFt: highest.map { PlanningMath.roundUp($0 + margin, to: 100) },
                                              highestTerrainFt: topTerrain, highestObstacle: topObstacle,
                                              plannedAltitudeFt: leg.altitudeFt))
        }

        return VerticalProfile(totalDistanceNM: total, samples: samples, slabs: slabs, conflicts: conflicts,
                               legMSAs: msas, waypointMarkers: markers, altitudeProfile: profile)
    }

    // MARK: - Helpers

    /// Distance intervals (from departure) where the route is laterally inside `airspace`.
    static func routeIntervals(inside airspace: Airspace, geometry geo: PlanningRouteGeometry) -> [ClosedRange<Double>] {
        var raw: [ClosedRange<Double>] = []
        for ring in airspace.polygons where ring.count >= 3 {
            guard let ringBox = BoundingBox(containing: ring) else { continue }
            for (k, leg) in geo.legs.enumerated() {
                let length = geo.legLength(k)
                guard let legBox = BoundingBox(containing: [leg.from.coordinate, leg.to.coordinate]),
                      legBox.expanded(byNM: 0.1).intersects(ringBox) else { continue }
                if length < 1e-9 { continue }
                for f in PolygonMath.insideIntervals(ring: ring, from: leg.from.coordinate, to: leg.to.coordinate) {
                    let a = geo.starts[k] + max(0, min(1, f.lowerBound)) * length
                    let b = geo.starts[k] + max(0, min(1, f.upperBound)) * length
                    if b > a { raw.append(a...b) }
                }
            }
        }
        return PlanningMath.merge(raw, gap: 1e-6).filter { $0.upperBound - $0.lowerBound > 1e-6 }
    }

    private func nearestSampleIndex(_ distances: [Double], _ s: Double) -> Int {
        guard !distances.isEmpty else { return 0 }
        var lo = 0, hi = distances.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if distances[mid] < s { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0, abs(distances[lo - 1] - s) <= abs(distances[lo] - s) { return lo - 1 }
        return lo
    }

    /// Highest terrain inside the corridor (segment ± corridor, including the rounded ends).
    private func highestTerrain(leg: RouteLeg, length: Double, corridorNM w: Double,
                                terrain: (Coordinate) -> Double?) -> Double? {
        let step = max(0.1, options.msaTerrainSampleSpacingNM.isFinite ? options.msaTerrainSampleSpacingNM : 1)
        let span = length + 2 * w
        let alongSteps = max(1, min(4000, Int((span / step).rounded(.up))))
        let crossSteps = max(0, min(200, Int((w / step).rounded(.up))))
        let tc = leg.trueCourse.isFinite ? leg.trueCourse : 0
        let back = Geodesy.normalize(tc + 180)
        let outbound = length > 1e-9 ? Geodesy.finalBearing(leg.from.coordinate, leg.to.coordinate) : tc
        var best: Double?
        for i in 0...alongSteps {
            let along = -w + span * Double(i) / Double(alongSteps)
            let base: Coordinate
            if along < 0 {
                base = Geodesy.destination(from: leg.from.coordinate, bearing: back, distanceNM: -along)
            } else if along > length {
                base = Geodesy.destination(from: leg.to.coordinate, bearing: outbound, distanceNM: along - length)
            } else {
                base = length > 1e-9 ? Geodesy.interpolate(leg.from.coordinate, leg.to.coordinate, fraction: along / length) : leg.from.coordinate
            }
            let range = crossSteps == 0 ? 0...0 : -crossSteps...crossSteps
            for j in range {
                let offset = crossSteps == 0 ? 0 : w * Double(j) / Double(crossSteps)
                let p = offset == 0 ? base
                    : Geodesy.destination(from: base, bearing: tc + (offset > 0 ? 90 : -90), distanceNM: abs(offset))
                if along < 0 || along > length {
                    if Geodesy.distanceToSegmentNM(p, leg.from.coordinate, leg.to.coordinate) > w + 1e-6 { continue }
                }
                if let e = terrain(p) { best = max(best ?? e, e) }
            }
        }
        return best
    }
}
