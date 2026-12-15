import CoreLocation
import MapKit
import SkyCore
import SwiftUI
import UIKit

/// The SkyControl moving map: an `MKMapView` wrapped for SwiftUI.
///
/// Feed it value types — `MapContent` (what), `MapPresentation` (how) and an optional
/// `MapCameraCommand` (one-shot camera move, executed once per token) — and react to the
/// callbacks. Overlays and annotations are diffed by stable id, so rebuilding the inputs
/// on every SwiftUI update is cheap.
///
/// ```swift
/// AviationMapView(content: content, presentation: presentation, cameraCommand: router.cameraCommand,
///                 onSelect: { router.select($0) },
///                 onUserInteractedWithCamera: { router.followOwnship = false })
/// ```
struct AviationMapView: UIViewRepresentable {
    var content: MapContent
    var presentation: MapPresentation
    var cameraCommand: MapCameraCommand?

    /// Tap on the map (not on a symbol). Called before `onSelect(.airspaceStack…)`.
    var onTap: (Coordinate) -> Void = { _ in }
    /// Long press away from the route.
    var onLongPress: (Coordinate) -> Void = { _ in }
    /// A symbol was tapped, or airspace exists under a tap ("What's here?").
    var onSelect: (MapSelection) -> Void = { _ in }
    /// A route waypoint was dragged to a new position (Plan mode).
    var onRouteWaypointMoved: (UUID, Coordinate) -> Void = { _, _ in }
    /// Long press near a route leg: insert a point into leg `legIndex` (rubber-banding).
    var onRouteLegLongPress: (Int, Coordinate) -> Void = { _, _ in }
    /// The visible region settled (box and approximate zoom level, 0…20).
    var onVisibleRegionChange: (BoundingBox, Double) -> Void = { _, _ in }
    /// The pilot panned, pinched or rotated (use it to stop following ownship).
    var onUserInteractedWithCamera: () -> Void = {}

    func makeCoordinator() -> MapCoordinator {
        MapCoordinator(parent: self)
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.showsUserLocation = false
        mapView.showsCompass = true
        mapView.showsScale = true
        mapView.isPitchEnabled = false
        mapView.isRotateEnabled = false
        mapView.pointOfInterestFilter = MKPointOfInterestFilter.excludingAll
        mapView.register(SymbolAnnotationView.self,
                         forAnnotationViewWithReuseIdentifier: SymbolAnnotationView.reuseIdentifier)
        if let range = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 300,
                                                 maxCenterCoordinateDistance: 4_000_000) {
            mapView.setCameraZoomRange(range, animated: false)
        }
        mapView.setRegion(BoundingBox.belgium.coordinateRegion, animated: false)
        context.coordinator.install(on: mapView)
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.apply(self, to: mapView)
        if let cameraCommand {
            coordinator.handle(cameraCommand, in: mapView)
        }
    }

    static func dismantleUIView(_ mapView: MKMapView, coordinator: MapCoordinator) {
        mapView.delegate = nil
        mapView.removeOverlays(mapView.overlays)
        mapView.removeAnnotations(mapView.annotations)
    }
}

// MARK: - Overlay bookkeeping types

/// Z-order of overlay groups (all overlays live in `.aboveLabels`, ordered by rank).
enum OverlayRank: Int, Comparable {
    case baseTiles = 0
    case aeroTiles = 10
    case radar = 20
    case fir = 30
    case airspace = 40
    case notam = 50
    case centerline = 60
    case glide = 70
    case rangeRing = 80
    case breadcrumbs = 90
    case alternate = 100
    case routeCasing = 110
    case route = 120
    case activeLeg = 130
    case measure = 140
    case trackVector = 150
    case accuracy = 160

    static func < (lhs: OverlayRank, rhs: OverlayRank) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Stroke/fill of a generic overlay (lines, circles, polygons).
struct MapShapeStyle: Equatable {
    var stroke: UIColor?
    var fill: UIColor?
    var lineWidth: CGFloat
    var dash: [NSNumber]?
    var lineCap: CGLineCap = .round

    init(stroke: UIColor?, fill: UIColor? = nil, lineWidth: CGFloat, dash: [NSNumber]? = nil, lineCap: CGLineCap = .round) {
        self.stroke = stroke
        self.fill = fill
        self.lineWidth = lineWidth
        self.dash = dash
        self.lineCap = lineCap
    }
}

/// How an overlay is rendered.
enum OverlayStyle: Equatable {
    case tiles(alpha: CGFloat)
    case airspace(AirspaceStyle)
    case shape(MapShapeStyle)

    /// Styles that need a different renderer class cannot be restyled in place.
    func needsSameRenderer(as other: OverlayStyle) -> Bool {
        switch (self, other) {
        case (.tiles, .tiles), (.shape, .shape): return true
        case (.airspace(let a), .airspace(let b)): return a.hatched == b.hatched
        default: return false
        }
    }
}

/// An overlay to display, produced by the sync functions.
struct OverlaySpec {
    var key: String
    var rank: OverlayRank
    var style: OverlayStyle
    /// Geometry signature; a change recreates the overlay.
    var signature: Int
    /// Builds the MapKit overlay (only called when needed).
    var make: () -> any MKOverlay
}

/// An overlay currently on the map.
struct ManagedOverlay {
    var key: String
    var overlay: any MKOverlay
    var rank: OverlayRank
    var style: OverlayStyle
    var signature: Int
}

// MARK: - Coordinator

/// MKMapView delegate, gesture handler and diffing engine of `AviationMapView`.
final class MapCoordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
    var parent: AviationMapView
    weak var mapView: MKMapView?

    var overlaysByKey: [String: ManagedOverlay] = [:]
    var keyByOverlay: [ObjectIdentifier: String] = [:]
    var annotationsByKey: [String: MapPointAnnotation] = [:]

    var lastContent: MapContent?
    var lastPresentation: MapPresentation?
    var lastCameraToken: UUID?
    /// Airspaces (incl. NOTAM areas) with their bounding boxes, for "What's here?".
    var hitTestAirspaces: [(airspace: Airspace, box: BoundingBox)] = []

    var currentZoom: Double = 8
    var currentHeading: Double = 0
    var lastRotationHeading: Double = 0
    var lastLabelZoom: Double = -1

    let symbols = MapSymbolRenderer.shared

    init(parent: AviationMapView) {
        self.parent = parent
        super.init()
    }

    // MARK: Setup

    func install(on mapView: MKMapView) {
        self.mapView = mapView

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = self
        doubleTap.cancelsTouchesInView = false
        mapView.addGestureRecognizer(doubleTap)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        tap.require(toFail: doubleTap)
        mapView.addGestureRecognizer(tap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.5
        longPress.delegate = self
        longPress.cancelsTouchesInView = false
        mapView.addGestureRecognizer(longPress)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleCameraGesture(_:)))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handleCameraGesture(_:)))
        let rotation = UIRotationGestureRecognizer(target: self, action: #selector(handleCameraGesture(_:)))
        for recognizer in [pan, pinch, rotation] as [UIGestureRecognizer] {
            recognizer.delegate = self
            recognizer.cancelsTouchesInView = false
            mapView.addGestureRecognizer(recognizer)
        }
        currentZoom = Self.zoomLevel(of: mapView)
    }

    // MARK: Gestures

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        // Exists only so single taps wait for double-tap-to-zoom to fail.
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended, let mapView else { return }
        let point = recognizer.location(in: mapView)
        let coordinate = Coordinate(mapView.convert(point, toCoordinateFrom: mapView))
        parent.onTap(coordinate)
        let ids = airspaceIDs(at: coordinate)
        if !ids.isEmpty {
            parent.onSelect(.airspaceStack(ids: ids, coordinate: coordinate))
        }
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began, let mapView else { return }
        let point = recognizer.location(in: mapView)
        let coordinate = Coordinate(mapView.convert(point, toCoordinateFrom: mapView))
        if parent.presentation.isRouteEditable, let leg = routeLegIndex(near: point, in: mapView, tolerance: 22) {
            parent.onRouteLegLongPress(leg, coordinate)
        } else {
            parent.onLongPress(coordinate)
        }
    }

    @objc private func handleCameraGesture(_ recognizer: UIGestureRecognizer) {
        if recognizer.state == .began {
            parent.onUserInteractedWithCamera()
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // Symbols handle their own taps and drags.
        var view: UIView? = touch.view
        while let current = view {
            if current is MKAnnotationView { return false }
            view = current.superview
        }
        return true
    }

    /// Ids of every airspace containing `coordinate`, bottom-up.
    func airspaceIDs(at coordinate: Coordinate) -> [String] {
        hitTestAirspaces
            .filter { $0.box.contains(coordinate) && $0.airspace.contains(coordinate) }
            .sorted { $0.airspace.lower.altitudeFt() < $1.airspace.lower.altitudeFt() }
            .map { $0.airspace.id }
    }

    /// The route leg passing within `tolerance` screen points of `point`.
    func routeLegIndex(near point: CGPoint, in mapView: MKMapView, tolerance: CGFloat) -> Int? {
        guard let route = lastContent?.route, route.waypoints.count >= 2 else { return nil }
        let points = route.waypoints.map { mapView.convert($0.coordinate.clCoordinate, toPointTo: mapView) }
        var best: (index: Int, distance: CGFloat)?
        for i in 0..<(points.count - 1) {
            let d = Self.distance(from: point, toSegment: points[i], points[i + 1])
            if d <= tolerance, d < (best?.distance ?? .greatestFiniteMagnitude) {
                best = (i, d)
            }
        }
        return best?.index
    }

    static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    /// Approximate slippy-map zoom level of the visible region.
    static func zoomLevel(of mapView: MKMapView) -> Double {
        let width = max(1, Double(mapView.bounds.width))
        let longitudeDelta = max(1e-6, mapView.region.span.longitudeDelta)
        return max(0, min(22, log2(360 * width / 256 / longitudeDelta)))
    }

    // MARK: Camera

    /// Executes a camera command once per token.
    func handle(_ command: MapCameraCommand, in mapView: MKMapView) {
        guard command.token != lastCameraToken else { return }
        lastCameraToken = command.token
        let padding = UIEdgeInsets(top: 80, left: 50, bottom: 140, right: 50)
        switch command.action {
        case .center(let coordinate, let radiusNM):
            if let radiusNM {
                let meters = max(500, radiusNM * UnitConversion.metersPerNM * 2)
                let region = MKCoordinateRegion(center: coordinate.clCoordinate, latitudinalMeters: meters, longitudinalMeters: meters)
                mapView.setRegion(region, animated: true)
            } else {
                mapView.setCenter(coordinate.clCoordinate, animated: true)
            }
        case .region(let box):
            mapView.setVisibleMapRect(box.mapRect, edgePadding: padding, animated: true)
        case .route:
            guard let route = lastContent?.route else { return }
            let coordinates = route.waypoints.map(\.coordinate) + route.alternates.map(\.coordinate)
            let rect = MKMapRect(coordinates: coordinates)
            guard !rect.isNull else { return }
            // Never zoom closer than ~20 km of map points, keeping the route centred.
            let width = max(rect.width, 20_000)
            let height = max(rect.height, 20_000)
            let minimum = MKMapRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
            mapView.setVisibleMapRect(minimum, edgePadding: padding, animated: true)
        case .ownship:
            guard let fix = lastContent?.ownship else { return }
            mapView.setCenter(fix.coordinate.clCoordinate, animated: true)
        case .zoomIn, .zoomOut:
            let camera = mapView.camera
            let factor = command.action == .zoomIn ? 0.5 : 2.0
            let newCamera = MKMapCamera(lookingAtCenter: camera.centerCoordinate,
                                        fromDistance: camera.centerCoordinateDistance * factor,
                                        pitch: 0, heading: camera.heading)
            mapView.setCamera(newCamera, animated: true)
        case .resetNorth:
            let camera = mapView.camera
            let newCamera = MKMapCamera(lookingAtCenter: camera.centerCoordinate,
                                        fromDistance: camera.centerCoordinateDistance, pitch: 0, heading: 0)
            mapView.setCamera(newCamera, animated: true)
        }
    }

    /// Follows ownship and applies track-up rotation.
    func updateCamera(in mapView: MKMapView, force: Bool) {
        guard let presentation = lastPresentation else { return }
        let trackUp = presentation.orientation == .trackUp
        let camera = mapView.camera
        var heading = camera.heading
        var center = camera.centerCoordinate

        let fix = lastContent?.ownship
        if trackUp {
            if let fix, (fix.groundSpeedKt ?? 0) > 3, let track = fix.trackTrue { heading = track }
        } else {
            heading = 0
        }
        if presentation.followOwnship, let fix {
            var target = fix.coordinate
            if trackUp {
                // Push ownship towards the bottom so more of the route ahead is visible.
                let bounds = mapView.bounds
                if bounds.height > 0 {
                    let mid = mapView.convert(CGPoint(x: bounds.midX, y: bounds.midY), toCoordinateFrom: mapView)
                    let up = mapView.convert(CGPoint(x: bounds.midX, y: bounds.midY - bounds.height * 0.25), toCoordinateFrom: mapView)
                    let offsetNM = Geodesy.distanceNM(Coordinate(mid), Coordinate(up))
                    target = Geodesy.destination(from: fix.coordinate, bearing: heading, distanceNM: offsetNM)
                }
            }
            center = target.clCoordinate
        }

        let headingChanged = abs(Geodesy.angleDifference(camera.heading, heading)) > 1
        let centerChanged = presentation.followOwnship &&
            Geodesy.distanceNM(Coordinate(camera.centerCoordinate), Coordinate(center)) > 0.005
        guard force || headingChanged || centerChanged else { return }
        let newCamera = MKMapCamera(lookingAtCenter: center, fromDistance: camera.centerCoordinateDistance,
                                    pitch: 0, heading: heading)
        mapView.setCamera(newCamera, animated: true)
    }

    // MARK: MKMapViewDelegate

    func mapView(_ mapView: MKMapView, rendererFor overlay: any MKOverlay) -> MKOverlayRenderer {
        guard let key = keyByOverlay[ObjectIdentifier(overlay)], let managed = overlaysByKey[key] else {
            return MKOverlayRenderer(overlay: overlay)
        }
        return makeRenderer(for: overlay, style: managed.style)
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: any MKAnnotation) -> MKAnnotationView? {
        guard let point = annotation as? MapPointAnnotation else { return nil }
        let view = mapView.dequeueReusableAnnotationView(withIdentifier: SymbolAnnotationView.reuseIdentifier, for: point)
        guard let symbolView = view as? SymbolAnnotationView else { return view }
        configure(symbolView, for: point)
        return symbolView
    }

    func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
        guard let point = view.annotation as? MapPointAnnotation else { return }
        if let selection = point.spec.selection {
            parent.onSelect(selection)
        }
        // Keep route waypoints selected (MapKit drags selected views); release the rest so
        // they can be tapped again.
        if point.spec.kind != .routeWaypoint {
            Task { @MainActor in
                mapView.deselectAnnotation(point, animated: false)
            }
        }
    }

    func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView,
                 didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState) {
        switch newState {
        case .starting:
            view.setDragState(.dragging, animated: true)
        case .ending, .canceling:
            view.setDragState(.none, animated: true)
            guard newState == .ending, let point = view.annotation as? MapPointAnnotation,
                  case .routeWaypoint(id: let id)? = point.spec.selection else { return }
            parent.onRouteWaypointMoved(id, Coordinate(point.coordinate))
            scheduleRouteResync()
        case .none, .dragging:
            break
        @unknown default:
            break
        }
    }

    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        currentHeading = mapView.camera.heading
        currentZoom = Self.zoomLevel(of: mapView)
        if abs(currentZoom - lastLabelZoom) > 0.2 {
            lastLabelZoom = currentZoom
            updateLabelVisibility(in: mapView)
        }
        updateSymbolRotations(in: mapView)
        let box = BoundingBox(mapView.visibleMapRect)
        let zoom = currentZoom
        let callback = parent.onVisibleRegionChange
        Task { @MainActor in
            callback(box, zoom)
        }
    }

    func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
        currentHeading = mapView.camera.heading
        if abs(Geodesy.angleDifference(lastRotationHeading, currentHeading)) > 1 {
            updateSymbolRotations(in: mapView)
        }
    }

    // MARK: Annotation views

    /// Applies an annotation's spec to its view.
    func configure(_ view: SymbolAnnotationView, for annotation: MapPointAnnotation) {
        let spec = annotation.spec
        let night = lastPresentation?.isNight ?? false
        let labelScale = CGFloat(lastPresentation?.map.labelScale ?? 1)
        let labelColor: UIColor
        if spec.labelEmphasis {
            labelColor = Palette.trafficAlertUI
        } else {
            labelColor = night ? Palette.ui(0xE6C4C0) : Palette.ui(0x1C1C1E)
        }
        view.configure(image: symbols.image(for: spec.symbol, night: night),
                       label: spec.label, secondaryLabel: spec.secondaryLabel,
                       labelColor: labelColor, haloColor: night ? .black : .white,
                       labelScale: labelScale, showsLabel: currentZoom >= spec.minimumLabelZoom)
        view.displayPriority = MKFeatureDisplayPriority(rawValue: spec.displayPriority)
        view.zPriority = MKAnnotationViewZPriority(rawValue: spec.zPriority)
        view.isDraggable = spec.isDraggable
        view.setSymbolRotation(degrees: spec.rotationTrue.map { $0 - currentHeading })
        view.accessibilityLabel = spec.title ?? spec.label
        view.isAccessibilityElement = true
    }

    /// Re-applies specs to every visible annotation view (night mode, label scale).
    func refreshVisibleAnnotationViews(in mapView: MKMapView) {
        for case let point as MapPointAnnotation in mapView.annotations(in: mapView.visibleMapRect).map(\.base) {
            if let view = mapView.view(for: point) as? SymbolAnnotationView {
                configure(view, for: point)
            }
        }
    }

    private func updateLabelVisibility(in mapView: MKMapView) {
        for case let point as MapPointAnnotation in mapView.annotations(in: mapView.visibleMapRect).map(\.base) {
            if let view = mapView.view(for: point) as? SymbolAnnotationView {
                view.setLabelVisible(currentZoom >= point.spec.minimumLabelZoom)
            }
        }
    }

    private func updateSymbolRotations(in mapView: MKMapView) {
        lastRotationHeading = currentHeading
        for case let point as MapPointAnnotation in mapView.annotations(in: mapView.visibleMapRect).map(\.base) {
            guard let rotation = point.spec.rotationTrue,
                  let view = mapView.view(for: point) as? SymbolAnnotationView else { continue }
            view.setSymbolRotation(degrees: rotation - currentHeading)
        }
    }

    /// After a drag, re-apply the route from the latest content (the parent may have
    /// accepted the move, or not).
    private func scheduleRouteResync() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, let mapView = self.mapView, let content = self.lastContent,
                  let presentation = self.lastPresentation else { return }
            self.syncRouteAnnotations(content: content, presentation: presentation, in: mapView, forceMove: true)
        }
    }
}
