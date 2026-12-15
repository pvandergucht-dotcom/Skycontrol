import CoreLocation
import MapKit
import SkyCore
import UIKit

// Diffing of `MapContent` / `MapPresentation` into MapKit overlays and annotations.
// Every layer is only re-synchronised when its inputs changed, and within a layer only
// the overlays/annotations whose geometry or look changed are touched.

extension MapCoordinator {
    // MARK: - Entry point

    /// Brings the map in line with the representable's inputs.
    func apply(_ view: AviationMapView, to mapView: MKMapView) {
        parent = view
        let content = view.content
        let presentation = view.presentation
        let oldContent = lastContent
        let oldPresentation = lastPresentation
        lastContent = content
        lastPresentation = presentation

        let firstRun = oldPresentation == nil
        let nightChanged = oldPresentation?.isNight != presentation.isNight
        let mapSettingsChanged = oldPresentation?.map != presentation.map
        let styleChanged = firstRun || nightChanged || mapSettingsChanged
            || oldPresentation?.militaryCTRsActive != presentation.militaryCTRsActive
        let highlightChanged = oldContent?.highlightedAirspaceIDs != content.highlightedAirspaceIDs

        if firstRun || nightChanged {
            mapView.overrideUserInterfaceStyle = presentation.isNight ? .dark : .unspecified
        }
        if firstRun || oldPresentation?.map.baseLayer != presentation.map.baseLayer
            || oldPresentation?.openAIPTileTemplate != presentation.openAIPTileTemplate {
            applyBaseLayer(presentation, in: mapView)
        }
        if firstRun || oldPresentation?.map.showRainRadar != presentation.map.showRainRadar
            || oldPresentation?.radarTileTemplate != presentation.radarTileTemplate
            || oldPresentation?.radarFrameID != presentation.radarFrameID
            || oldPresentation?.radarMaximumZoom != presentation.radarMaximumZoom {
            applyRadar(presentation, in: mapView)
        }

        if firstRun || oldContent?.airspaces != content.airspaces || oldContent?.notamAreas != content.notamAreas {
            var index: [(airspace: Airspace, box: BoundingBox)] = []
            for airspace in content.airspaces + content.notamAreas {
                if let box = airspace.boundingBox { index.append((airspace: airspace, box: box)) }
            }
            hitTestAirspaces = index
        }
        if styleChanged || highlightChanged || oldContent?.airspaces != content.airspaces {
            syncAirspaces(content: content, presentation: presentation, in: mapView)
        }
        if styleChanged || highlightChanged || oldContent?.notamAreas != content.notamAreas {
            syncNotamAreas(content: content, presentation: presentation, in: mapView)
        }

        let routeChanged = oldContent?.route != content.route || oldContent?.alternates != content.alternates
            || oldContent?.activeLegIndex != content.activeLegIndex
            || oldPresentation?.isRouteEditable != presentation.isRouteEditable
        if styleChanged || routeChanged {
            syncRouteOverlays(content: content, presentation: presentation, in: mapView)
            syncRouteAnnotations(content: content, presentation: presentation, in: mapView, forceMove: false)
        }
        if styleChanged || oldContent?.breadcrumbs != content.breadcrumbs {
            syncBreadcrumbs(content: content, presentation: presentation, in: mapView)
        }
        if styleChanged || oldContent?.glideRange != content.glideRange
            || oldContent?.rangeRingCenter != content.rangeRingCenter
            || oldContent?.rangeRingRadiiNM != content.rangeRingRadiiNM
            || oldContent?.trackVectorEnd != content.trackVectorEnd
            || oldContent?.ownship != content.ownship
            || oldContent?.runwayCenterlines != content.runwayCenterlines
            || oldContent?.measureLine != content.measureLine {
            syncAuxiliaryOverlays(content: content, presentation: presentation, in: mapView)
        }

        if styleChanged || oldContent?.airports != content.airports {
            syncAnnotations(kind: .airport, specs: airportSpecs(content, presentation), in: mapView)
        }
        if styleChanged || oldContent?.navaids != content.navaids {
            syncAnnotations(kind: .navaid, specs: navaidSpecs(content, presentation), in: mapView)
        }
        if styleChanged || oldContent?.reportingPoints != content.reportingPoints {
            syncAnnotations(kind: .reportingPoint, specs: reportingPointSpecs(content, presentation), in: mapView)
        }
        if styleChanged || oldContent?.obstacles != content.obstacles {
            syncAnnotations(kind: .obstacle, specs: obstacleSpecs(content, presentation), in: mapView)
        }
        if styleChanged || oldContent?.userWaypoints != content.userWaypoints {
            syncAnnotations(kind: .userWaypoint, specs: userWaypointSpecs(content, presentation), in: mapView)
        }
        if styleChanged || oldContent?.weatherDots != content.weatherDots {
            syncAnnotations(kind: .weather, specs: weatherSpecs(content, presentation), in: mapView)
        }
        if styleChanged || oldContent?.ownship != content.ownship {
            syncAnnotations(kind: .ownship, specs: ownshipSpecs(content), in: mapView)
        }
        if styleChanged || oldContent?.traffic != content.traffic {
            syncAnnotations(kind: .traffic, specs: trafficSpecs(content), in: mapView)
        }
        if nightChanged || oldPresentation?.map.labelScale != presentation.map.labelScale {
            refreshVisibleAnnotationViews(in: mapView)
        }

        let cameraInputsChanged = oldPresentation?.followOwnship != presentation.followOwnship
            || oldPresentation?.orientation != presentation.orientation
        if firstRun || cameraInputsChanged || oldContent?.ownship != content.ownship {
            updateCamera(in: mapView, force: cameraInputsChanged)
        }
    }

    // MARK: - Generic overlay diffing

    /// Makes the overlays whose key starts with `prefix` match `specs`.
    func syncOverlays(prefix: String, specs: [OverlaySpec], in mapView: MKMapView) {
        var desired = Set<String>()
        var additions: [OverlaySpec] = []
        for spec in specs {
            desired.insert(spec.key)
            if let existing = overlaysByKey[spec.key] {
                if existing.signature == spec.signature, existing.rank == spec.rank,
                   existing.style.needsSameRenderer(as: spec.style) {
                    if existing.style != spec.style { restyleOverlay(key: spec.key, style: spec.style, in: mapView) }
                    continue
                }
                removeOverlay(key: spec.key, from: mapView)
            }
            additions.append(spec)
        }
        let stale = overlaysByKey.keys.filter { $0.hasPrefix(prefix) && !desired.contains($0) }
        for key in stale { removeOverlay(key: key, from: mapView) }
        insertOverlays(additions, into: mapView)
    }

    /// Adds overlays keeping the global rank order (batch per rank: one anchor lookup).
    private func insertOverlays(_ specs: [OverlaySpec], into mapView: MKMapView) {
        guard !specs.isEmpty else { return }
        let byRank = Dictionary(grouping: specs, by: \.rank)
        for rank in byRank.keys.sorted() {
            guard let group = byRank[rank] else { continue }
            let anchor = mapView.overlays(in: .aboveLabels).first { overlay in
                guard let key = keyByOverlay[ObjectIdentifier(overlay)], let managed = overlaysByKey[key] else { return false }
                return managed.rank > rank
            }
            for spec in group {
                let overlay = spec.make()
                overlaysByKey[spec.key] = ManagedOverlay(key: spec.key, overlay: overlay, rank: spec.rank,
                                                         style: spec.style, signature: spec.signature)
                keyByOverlay[ObjectIdentifier(overlay)] = spec.key
                if let anchor {
                    mapView.insertOverlay(overlay, below: anchor)
                } else {
                    mapView.addOverlay(overlay, level: .aboveLabels)
                }
            }
        }
    }

    private func removeOverlay(key: String, from mapView: MKMapView) {
        guard let managed = overlaysByKey.removeValue(forKey: key) else { return }
        keyByOverlay[ObjectIdentifier(managed.overlay)] = nil
        mapView.removeOverlay(managed.overlay)
    }

    private func restyleOverlay(key: String, style: OverlayStyle, in mapView: MKMapView) {
        guard var managed = overlaysByKey[key] else { return }
        managed.style = style
        overlaysByKey[key] = managed
        if let renderer = mapView.renderer(for: managed.overlay) {
            applyStyle(style, to: renderer)
            renderer.setNeedsDisplay()
        }
    }

    // MARK: - Renderers

    /// Creates the renderer for an overlay with the given style.
    func makeRenderer(for overlay: any MKOverlay, style: OverlayStyle) -> MKOverlayRenderer {
        switch style {
        case .tiles:
            if let tiles = overlay as? MKTileOverlay {
                let renderer = MKTileOverlayRenderer(tileOverlay: tiles)
                applyStyle(style, to: renderer)
                return renderer
            }
        case .airspace(let airspaceStyle):
            if let polygon = overlay as? MKPolygon {
                let renderer: MKPolygonRenderer = airspaceStyle.hatched
                    ? HatchedPolygonRenderer(polygon: polygon)
                    : MKPolygonRenderer(polygon: polygon)
                applyStyle(style, to: renderer)
                return renderer
            }
        case .shape:
            let renderer: MKOverlayPathRenderer?
            if let polygon = overlay as? MKPolygon {
                renderer = MKPolygonRenderer(polygon: polygon)
            } else if let circle = overlay as? MKCircle {
                renderer = MKCircleRenderer(circle: circle)
            } else if let polyline = overlay as? MKPolyline {
                renderer = MKPolylineRenderer(polyline: polyline)
            } else {
                renderer = nil
            }
            if let renderer {
                applyStyle(style, to: renderer)
                return renderer
            }
        }
        return MKOverlayRenderer(overlay: overlay)
    }

    /// Applies a style to an existing renderer.
    func applyStyle(_ style: OverlayStyle, to renderer: MKOverlayRenderer) {
        switch style {
        case .tiles(let alpha):
            renderer.alpha = alpha
        case .airspace(let s):
            guard let path = renderer as? MKOverlayPathRenderer else { return }
            path.strokeColor = s.strokeColor
            path.fillColor = s.fillColor
            path.lineWidth = s.lineWidth
            path.lineDashPattern = s.dashPattern
            path.lineJoin = .round
            if let hatched = renderer as? HatchedPolygonRenderer {
                hatched.hatchColor = s.strokeColor.withAlphaComponent(0.55)
            }
        case .shape(let s):
            guard let path = renderer as? MKOverlayPathRenderer else { return }
            path.strokeColor = s.stroke
            path.fillColor = s.fill
            path.lineWidth = s.lineWidth
            path.lineDashPattern = s.dash
            path.lineCap = s.lineCap
            path.lineJoin = .round
        }
    }

    // MARK: - Layers

    private func applyBaseLayer(_ presentation: MapPresentation, in mapView: MKMapView) {
        switch presentation.map.baseLayer {
        case .appleStandard, .openStreetMap, .openTopoMap, .openAIP:
            let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            configuration.pointOfInterestFilter = MKPointOfInterestFilter.excludingAll
            configuration.showsTraffic = false
            mapView.preferredConfiguration = configuration
        case .appleSatellite:
            mapView.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
        case .appleHybrid:
            let configuration = MKHybridMapConfiguration(elevationStyle: .flat)
            configuration.pointOfInterestFilter = MKPointOfInterestFilter.excludingAll
            configuration.showsTraffic = false
            mapView.preferredConfiguration = configuration
        }

        var specs: [OverlaySpec] = []
        switch presentation.map.baseLayer {
        case .openStreetMap:
            specs.append(tileSpec(key: "tiles:base", template: TileTemplates.openStreetMap, layerID: "osm",
                                  maxZ: 19, replaces: true, rank: .baseTiles, alpha: 1))
        case .openTopoMap:
            specs.append(tileSpec(key: "tiles:base", template: TileTemplates.openTopoMap, layerID: "opentopomap",
                                  maxZ: 17, replaces: true, rank: .baseTiles, alpha: 1))
        case .openAIP:
            if let template = presentation.openAIPTileTemplate {
                specs.append(tileSpec(key: "tiles:base", template: template, layerID: "openaip",
                                      maxZ: 14, replaces: false, rank: .aeroTiles, alpha: 1))
            }
        case .appleStandard, .appleSatellite, .appleHybrid:
            break
        }
        syncOverlays(prefix: "tiles:base", specs: specs, in: mapView)
    }

    private func applyRadar(_ presentation: MapPresentation, in mapView: MKMapView) {
        var specs: [OverlaySpec] = []
        if presentation.map.showRainRadar, let template = presentation.radarTileTemplate {
            var spec = tileSpec(key: "tiles:radar", template: template, layerID: "radar",
                                maxZ: presentation.radarMaximumZoom, replaces: false, rank: .radar, alpha: 0.6)
            var hasher = Hasher()
            hasher.combine(template)
            hasher.combine(presentation.radarFrameID)
            hasher.combine(presentation.radarMaximumZoom)
            spec.signature = hasher.finalize()
            specs.append(spec)
        }
        syncOverlays(prefix: "tiles:radar", specs: specs, in: mapView)
    }

    private func tileSpec(key: String, template: String, layerID: String, maxZ: Int, replaces: Bool,
                          rank: OverlayRank, alpha: CGFloat) -> OverlaySpec {
        OverlaySpec(key: key, rank: rank, style: .tiles(alpha: alpha), signature: template.hashValue) {
            CachingTileOverlay(template: template, layerID: layerID, nativeMaximumZ: maxZ, replacesMapContent: replaces)
        }
    }

    private func syncAirspaces(content: MapContent, presentation: MapPresentation, in mapView: MKMapView) {
        var specs: [OverlaySpec] = []
        for airspace in content.airspaces where airspace.type != .notam && presentation.map.shows(airspace) {
            var style = Palette.airspaceStyle(for: airspace, night: presentation.isNight,
                                              highlighted: content.highlightedAirspaceIDs.contains(airspace.id))
            guard style.isVisible else { continue }
            if airspace.type == .militaryCTR, !presentation.militaryCTRsActive,
               !content.highlightedAirspaceIDs.contains(airspace.id) {
                // MIL OFF: outline only.
                style.fillColor = .clear
                style.dashPattern = [6, 6]
            }
            let rank: OverlayRank = [.fir, .uir, .fisSector].contains(airspace.type) ? .fir : .airspace
            specs.append(contentsOf: polygonSpecs(prefix: "airspace:", id: airspace.id, rings: airspace.polygons,
                                                  rank: rank, style: .airspace(style)))
        }
        syncOverlays(prefix: "airspace:", specs: specs, in: mapView)
    }

    private func syncNotamAreas(content: MapContent, presentation: MapPresentation, in mapView: MKMapView) {
        var specs: [OverlaySpec] = []
        if presentation.map.showNOTAMAreas {
            for area in content.notamAreas {
                let style = Palette.airspaceStyle(type: .notam, airspaceClass: area.airspaceClass, night: presentation.isNight,
                                                  highlighted: content.highlightedAirspaceIDs.contains(area.id))
                specs.append(contentsOf: polygonSpecs(prefix: "notam:", id: area.id, rings: area.polygons,
                                                      rank: .notam, style: .airspace(style)))
            }
        }
        syncOverlays(prefix: "notam:", specs: specs, in: mapView)
    }

    private func polygonSpecs(prefix: String, id: String, rings: [[Coordinate]], rank: OverlayRank,
                              style: OverlayStyle) -> [OverlaySpec] {
        rings.enumerated().compactMap { (pair) -> OverlaySpec? in
            let (index, ring) = pair
            guard ring.count >= 3 else { return nil }
            return OverlaySpec(key: "\(prefix)\(id)#\(index)", rank: rank, style: style, signature: ring.hashValue) {
                let coordinates = ring.map(\.clCoordinate)
                return MKPolygon(coordinates: coordinates, count: coordinates.count)
            }
        }
    }

    private func syncRouteOverlays(content: MapContent, presentation: MapPresentation, in mapView: MKMapView) {
        let night = presentation.isNight
        var specs: [OverlaySpec] = []
        if let route = content.route, route.waypoints.count >= 2 {
            let coordinates = route.waypoints.map(\.coordinate)
            let signature = coordinates.hashValue
            let casing = MapShapeStyle(stroke: night ? Palette.ui(0x2C2C2E) : Palette.routeCasingUI, lineWidth: 8.5)
            let line = MapShapeStyle(stroke: Palette.adjusted(Palette.routeMagentaUI, night: night), lineWidth: 4.5)
            specs.append(OverlaySpec(key: "route:casing", rank: .routeCasing, style: .shape(casing), signature: signature) {
                Self.geodesicLine(coordinates)
            })
            specs.append(OverlaySpec(key: "route:line", rank: .route, style: .shape(line), signature: signature) {
                Self.geodesicLine(coordinates)
            })
            if let active = content.activeLegIndex, active >= 0, active < coordinates.count - 1 {
                let leg = [coordinates[active], coordinates[active + 1]]
                let activeStyle = MapShapeStyle(stroke: Palette.adjusted(Palette.routeActiveUI, night: night), lineWidth: 6.5)
                specs.append(OverlaySpec(key: "route:active", rank: .activeLeg, style: .shape(activeStyle),
                                         signature: leg.hashValue) {
                    Self.geodesicLine(leg)
                })
            }
            if let destination = route.destination {
                let alternateStyle = MapShapeStyle(stroke: Palette.adjusted(Palette.routeMagentaUI, night: night),
                                                   lineWidth: 2.5, dash: [8, 6])
                for alternate in content.alternates {
                    let leg = [destination.coordinate, alternate.coordinate]
                    specs.append(OverlaySpec(key: "route:alternate:\(alternate.id.uuidString)", rank: .alternate,
                                             style: .shape(alternateStyle), signature: leg.hashValue) {
                        Self.geodesicLine(leg)
                    })
                }
            }
        }
        syncOverlays(prefix: "route:", specs: specs, in: mapView)
    }

    private func syncBreadcrumbs(content: MapContent, presentation: MapPresentation, in mapView: MKMapView) {
        var specs: [OverlaySpec] = []
        let crumbs = content.breadcrumbs
        if crumbs.count >= 2 {
            var hasher = Hasher()
            hasher.combine(crumbs.count)
            hasher.combine(crumbs.first)
            hasher.combine(crumbs.last)
            let style = MapShapeStyle(stroke: Palette.adjusted(Palette.breadcrumbUI, night: presentation.isNight), lineWidth: 3)
            specs.append(OverlaySpec(key: "track:line", rank: .breadcrumbs, style: .shape(style), signature: hasher.finalize()) {
                let coordinates = crumbs.map(\.clCoordinate)
                return MKPolyline(coordinates: coordinates, count: coordinates.count)
            })
        }
        syncOverlays(prefix: "track:", specs: specs, in: mapView)
    }

    /// Glide range, range rings, track vector, runway centre-lines, measure line, GPS accuracy.
    private func syncAuxiliaryOverlays(content: MapContent, presentation: MapPresentation, in mapView: MKMapView) {
        let night = presentation.isNight
        let map = presentation.map

        var glide: [OverlaySpec] = []
        if map.showGlideRange, let ring = content.glideRange, ring.count >= 3 {
            let style = MapShapeStyle(stroke: Palette.adjusted(Palette.glideRangeUI, night: night),
                                      fill: Palette.glideRangeUI.withAlphaComponent(0.06), lineWidth: 2, dash: [6, 4])
            glide.append(OverlaySpec(key: "glide:area", rank: .glide, style: .shape(style), signature: ring.hashValue) {
                let coordinates = ring.map(\.clCoordinate)
                return MKPolygon(coordinates: coordinates, count: coordinates.count)
            })
        }
        syncOverlays(prefix: "glide:", specs: glide, in: mapView)

        var rings: [OverlaySpec] = []
        if map.showRangeRings, let center = content.rangeRingCenter {
            let style = MapShapeStyle(stroke: Palette.adjusted(night ? Palette.ui(0xA1A1A6) : Palette.rangeRingUI, night: night),
                                      lineWidth: 1, dash: [4, 4])
            for (index, radius) in content.rangeRingRadiiNM.enumerated() where radius > 0 {
                var hasher = Hasher()
                hasher.combine(center)
                hasher.combine(radius)
                rings.append(OverlaySpec(key: "ring:\(index)", rank: .rangeRing, style: .shape(style), signature: hasher.finalize()) {
                    MKCircle(center: center.clCoordinate, radius: radius * UnitConversion.metersPerNM)
                })
            }
        }
        syncOverlays(prefix: "ring:", specs: rings, in: mapView)

        var vector: [OverlaySpec] = []
        if map.trackVectorMinutes > 0, let start = content.ownship?.coordinate, let end = content.trackVectorEnd {
            let style = MapShapeStyle(stroke: night ? Palette.ui(0xC7C7CC) : Palette.trackVectorUI, lineWidth: 2.5)
            let line = [start, end]
            vector.append(OverlaySpec(key: "vector:line", rank: .trackVector, style: .shape(style), signature: line.hashValue) {
                let coordinates = line.map(\.clCoordinate)
                return MKPolyline(coordinates: coordinates, count: coordinates.count)
            })
        }
        syncOverlays(prefix: "vector:", specs: vector, in: mapView)

        var centerlines: [OverlaySpec] = []
        if map.showRunwayCenterlines {
            let style = MapShapeStyle(stroke: Palette.adjusted(Palette.centerlineUI, night: night), lineWidth: 1.2, dash: [6, 4])
            for (index, line) in content.runwayCenterlines.enumerated() where line.count >= 2 {
                centerlines.append(OverlaySpec(key: "centerline:\(index)", rank: .centerline, style: .shape(style),
                                               signature: line.hashValue) {
                    let coordinates = line.map(\.clCoordinate)
                    return MKPolyline(coordinates: coordinates, count: coordinates.count)
                })
            }
        }
        syncOverlays(prefix: "centerline:", specs: centerlines, in: mapView)

        var measure: [OverlaySpec] = []
        if let line = content.measureLine {
            let style = MapShapeStyle(stroke: Palette.measureUI, lineWidth: 3, dash: [10, 6])
            let points = [line.from, line.to]
            measure.append(OverlaySpec(key: "measure:line", rank: .measure, style: .shape(style), signature: points.hashValue) {
                Self.geodesicLine(points)
            })
        }
        syncOverlays(prefix: "measure:", specs: measure, in: mapView)

        var accuracy: [OverlaySpec] = []
        if let fix = content.ownship, let meters = fix.horizontalAccuracyM, meters > 30 {
            let center = fix.coordinate
            let quantizedRadius = (meters / 10).rounded() * 10
            var hasher = Hasher()
            hasher.combine((center.latitude * 10_000).rounded())
            hasher.combine((center.longitude * 10_000).rounded())
            hasher.combine(quantizedRadius)
            let style = MapShapeStyle(stroke: Palette.ownshipUI.withAlphaComponent(0.5),
                                      fill: Palette.ownshipUI.withAlphaComponent(0.12), lineWidth: 1)
            accuracy.append(OverlaySpec(key: "accuracy:circle", rank: .accuracy, style: .shape(style), signature: hasher.finalize()) {
                MKCircle(center: center.clCoordinate, radius: quantizedRadius)
            })
        }
        syncOverlays(prefix: "accuracy:", specs: accuracy, in: mapView)
    }

    /// A great-circle polyline through the coordinates.
    static func geodesicLine(_ coordinates: [Coordinate]) -> MKPolyline {
        let points = coordinates.map(\.clCoordinate)
        return MKGeodesicPolyline(coordinates: points, count: points.count)
    }

    // MARK: - Generic annotation diffing

    /// Makes the annotations of `kind` match `specs`.
    func syncAnnotations(kind: MapAnnotationKind, specs: [AnnotationSpec], in mapView: MKMapView, forceMove: Bool = false) {
        let prefix = kind.keyPrefix
        var desired = Set<String>()
        var additions: [MapPointAnnotation] = []
        for spec in specs {
            guard !desired.contains(spec.key) else { continue }
            desired.insert(spec.key)
            if let existing = annotationsByKey[spec.key] {
                let currentCoordinate = Coordinate(existing.coordinate)
                if existing.spec == spec && (!forceMove || currentCoordinate == spec.coordinate) { continue }
                let looksSame = existing.spec.looksSame(as: spec)
                existing.update(spec: spec)
                if currentCoordinate != spec.coordinate {
                    move(existing, to: spec.coordinate, animated: spec.animatesMovement)
                }
                if !looksSame, let view = mapView.view(for: existing) as? SymbolAnnotationView {
                    configure(view, for: existing)
                }
            } else {
                let annotation = MapPointAnnotation(spec: spec)
                annotationsByKey[spec.key] = annotation
                additions.append(annotation)
            }
        }
        let staleKeys = annotationsByKey.keys.filter { $0.hasPrefix(prefix) && !desired.contains($0) }
        let removals = staleKeys.compactMap { annotationsByKey.removeValue(forKey: $0) }
        if !removals.isEmpty { mapView.removeAnnotations(removals) }
        if !additions.isEmpty { mapView.addAnnotations(additions) }
    }

    private func move(_ annotation: MapPointAnnotation, to coordinate: Coordinate, animated: Bool) {
        if animated {
            UIView.animate(withDuration: 0.9, delay: 0, options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction]) {
                annotation.coordinate = coordinate.clCoordinate
            }
        } else {
            annotation.coordinate = coordinate.clCoordinate
        }
    }

    /// Route waypoints and alternates.
    func syncRouteAnnotations(content: MapContent, presentation: MapPresentation, in mapView: MKMapView, forceMove: Bool) {
        var waypointSpecs: [AnnotationSpec] = []
        var alternateSpecs: [AnnotationSpec] = []
        if let route = content.route {
            var usedKeys = Set<String>()
            for (index, waypoint) in route.waypoints.enumerated() {
                var key = MapAnnotationKind.routeWaypoint.keyPrefix + waypoint.id.uuidString
                if usedKeys.contains(key) { key += "#\(index)" }
                usedKeys.insert(key)
                let state: RouteWaypointSymbolState
                if let active = content.activeLegIndex {
                    state = index <= active ? .passed : (index == active + 1 ? .active : .upcoming)
                } else {
                    state = .upcoming
                }
                waypointSpecs.append(AnnotationSpec(
                    key: key, kind: .routeWaypoint, coordinate: waypoint.coordinate, title: waypoint.name,
                    symbol: .routeWaypoint(number: index + 1, state: state), label: waypoint.label,
                    selection: .routeWaypoint(id: waypoint.id), displayPriority: 1000, zPriority: 900,
                    isDraggable: presentation.isRouteEditable, minimumLabelZoom: 0))
            }
            for alternate in content.alternates {
                alternateSpecs.append(AnnotationSpec(
                    key: MapAnnotationKind.alternate.keyPrefix + alternate.id.uuidString, kind: .alternate,
                    coordinate: alternate.coordinate, title: alternate.name, symbol: .alternate, label: alternate.label,
                    selection: alternate.referenceID.map { MapSelection.airport(id: $0) }, displayPriority: 900, zPriority: 850,
                    minimumLabelZoom: 0))
            }
        }
        syncAnnotations(kind: .routeWaypoint, specs: waypointSpecs, in: mapView, forceMove: forceMove)
        syncAnnotations(kind: .alternate, specs: alternateSpecs, in: mapView, forceMove: forceMove)
    }

    // MARK: - Annotation specs

    func airportSpecs(_ content: MapContent, _ presentation: MapPresentation) -> [AnnotationSpec] {
        content.airports.compactMap { (airport) -> AnnotationSpec? in
            guard presentation.map.shows(airport) else { return nil }
            let heading = Self.mainRunwayHeading(airport)
            let barTypes: Set<AirportType> = [.international, .regional, .airfield, .military, .privateStrip, .water]
            let hasBar = heading != nil && barTypes.contains(airport.type)
            let priority: Float
            let labelZoom: Double
            switch airport.type {
            case .international: priority = 950; labelZoom = 6.5
            case .regional: priority = 900; labelZoom = 7
            case .military: priority = 800; labelZoom = 7.5
            case .airfield: priority = 750; labelZoom = 8
            case .ulm, .glider: priority = 500; labelZoom = 9
            case .heliport, .privateStrip, .water: priority = 400; labelZoom = 9.5
            case .closed: priority = 250; labelZoom = 10
            }
            return AnnotationSpec(key: MapAnnotationKind.airport.keyPrefix + airport.id, kind: .airport,
                                  coordinate: airport.coordinate, title: airport.name,
                                  symbol: .airport(airport.type, runwayBar: hasBar), label: airport.displayIdent,
                                  rotationTrue: hasBar ? heading : nil, selection: .airport(id: airport.id),
                                  displayPriority: priority, zPriority: 400, minimumLabelZoom: labelZoom)
        }
    }

    func navaidSpecs(_ content: MapContent, _ presentation: MapPresentation) -> [AnnotationSpec] {
        guard presentation.map.showNavaids else { return [] }
        return content.navaids.map { navaid in
            AnnotationSpec(key: MapAnnotationKind.navaid.keyPrefix + navaid.id, kind: .navaid,
                           coordinate: navaid.coordinate, title: "\(navaid.ident) \(navaid.name)",
                           symbol: .navaid(navaid.type), label: navaid.ident, selection: .navaid(id: navaid.id),
                           displayPriority: 650, zPriority: 350, minimumLabelZoom: 8.5)
        }
    }

    func reportingPointSpecs(_ content: MapContent, _ presentation: MapPresentation) -> [AnnotationSpec] {
        guard presentation.map.showReportingPoints else { return [] }
        return content.reportingPoints.map { point in
            AnnotationSpec(key: MapAnnotationKind.reportingPoint.keyPrefix + point.id, kind: .reportingPoint,
                           coordinate: point.coordinate, title: point.name,
                           symbol: .reportingPoint(compulsory: point.compulsory), label: point.ident,
                           selection: .reportingPoint(id: point.id),
                           displayPriority: point.compulsory ? 550 : 450, zPriority: 300, minimumLabelZoom: 9.5)
        }
    }

    func obstacleSpecs(_ content: MapContent, _ presentation: MapPresentation) -> [AnnotationSpec] {
        guard presentation.map.showObstacles else { return [] }
        return content.obstacles.map { (obstacle) -> AnnotationSpec in
            let prominent = obstacle.lighted || obstacle.heightAGLFt >= 300
            return AnnotationSpec(key: MapAnnotationKind.obstacle.keyPrefix + obstacle.id, kind: .obstacle,
                                  coordinate: obstacle.coordinate, title: obstacle.name ?? obstacle.type.rawValue,
                                  symbol: .obstacle(prominent: prominent),
                                  label: String(format: "%.0f", obstacle.elevationFt),
                                  selection: .obstacle(id: obstacle.id),
                                  displayPriority: prominent ? 350 : 250, zPriority: 200, minimumLabelZoom: 11)
        }
    }

    func userWaypointSpecs(_ content: MapContent, _ presentation: MapPresentation) -> [AnnotationSpec] {
        guard presentation.map.showUserWaypoints else { return [] }
        return content.userWaypoints.map { waypoint in
            AnnotationSpec(key: MapAnnotationKind.userWaypoint.keyPrefix + waypoint.id.uuidString, kind: .userWaypoint,
                           coordinate: waypoint.coordinate, title: waypoint.name, symbol: .userWaypoint,
                           label: waypoint.name, selection: .userWaypoint(id: waypoint.id),
                           displayPriority: 600, zPriority: 450, minimumLabelZoom: 8)
        }
    }

    func weatherSpecs(_ content: MapContent, _ presentation: MapPresentation) -> [AnnotationSpec] {
        guard presentation.map.showMETARDots else { return [] }
        return content.weatherDots.map { dot in
            AnnotationSpec(key: MapAnnotationKind.weather.keyPrefix + dot.id, kind: .weather,
                           coordinate: dot.coordinate, title: "\(dot.id) \(dot.category.rawValue)",
                           symbol: .weather(dot.category), selection: .weatherStation(id: dot.id),
                           displayPriority: 300, zPriority: 250, minimumLabelZoom: 99)
        }
    }

    func ownshipSpecs(_ content: MapContent) -> [AnnotationSpec] {
        guard let fix = content.ownship, fix.coordinate.isValid else { return [] }
        let stale = fix.age() > 10
        let moving = (fix.groundSpeedKt ?? 0) > 3
        return [AnnotationSpec(key: MapAnnotationKind.ownship.keyPrefix + "self", kind: .ownship,
                               coordinate: fix.coordinate, title: String(localized: "Own aircraft"),
                               symbol: .ownship(stale: stale), rotationTrue: moving ? (fix.trackTrue ?? 0) : 0,
                               displayPriority: 1000, zPriority: 1000, minimumLabelZoom: 99, animatesMovement: true)]
    }

    func trafficSpecs(_ content: MapContent) -> [AnnotationSpec] {
        content.traffic.map { target in
            AnnotationSpec(key: MapAnnotationKind.traffic.keyPrefix + target.id, kind: .traffic,
                           coordinate: target.coordinate, title: target.callsign ?? target.id,
                           symbol: .traffic(alert: target.isAlert), label: target.relativeAltitudeLabel,
                           secondaryLabel: target.callsign, rotationTrue: target.track ?? 0,
                           selection: .traffic(id: target.id), displayPriority: 1000,
                           zPriority: target.isAlert ? 980 : 950, minimumLabelZoom: 0,
                           animatesMovement: true, labelEmphasis: target.isAlert)
        }
    }

    /// True heading of the longest runway (designator-based when not published).
    static func mainRunwayHeading(_ airport: Airport) -> Double? {
        let runway = airport.runways.max { ($0.lengthM ?? 0) < ($1.lengthM ?? 0) }
        guard let end = runway?.ends.first else { return nil }
        if let trueHeading = end.trueHeading { return trueHeading }
        if let magnetic = end.nominalMagneticHeading {
            return MagneticVariation.trueDirection(fromMagnetic: magnetic, at: airport.coordinate)
        }
        return nil
    }
}
