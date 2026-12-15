import CoreLocation
import MapKit
import SkyCore
import UIKit

/// Category of a map annotation (drives z-order and label rules).
enum MapAnnotationKind: String, Hashable {
    case airport, navaid, reportingPoint, obstacle, userWaypoint, routeWaypoint, alternate, ownship, traffic, weather

    /// Prefix of the annotation keys of this kind ("apt:EBAW").
    var keyPrefix: String { rawValue + ":" }
}

/// Everything needed to display one annotation; compared to decide whether MapKit must
/// be told about a change.
struct AnnotationSpec: Equatable {
    /// Stable key, e.g. "airport:EBAW", "route:<uuid>".
    var key: String
    var kind: MapAnnotationKind
    var coordinate: Coordinate
    var title: String?
    var symbol: MapSymbol
    /// Label under the symbol (ident).
    var label: String?
    /// Second label line (traffic callsign, obstacle height).
    var secondaryLabel: String?
    /// Direction of the symbol, degrees true (runway, track); nil = never rotated.
    var rotationTrue: Double?
    var selection: MapSelection?
    /// MapKit display priority (0…1000); 1000 = always shown.
    var displayPriority: Float
    var zPriority: Float
    var isDraggable: Bool
    /// Labels are hidden below this approximate zoom level.
    var minimumLabelZoom: Double
    /// Animate coordinate changes (ownship, traffic).
    var animatesMovement: Bool
    /// Label colour override (traffic alert).
    var labelEmphasis: Bool

    init(key: String, kind: MapAnnotationKind, coordinate: Coordinate, title: String? = nil, symbol: MapSymbol,
         label: String? = nil, secondaryLabel: String? = nil, rotationTrue: Double? = nil,
         selection: MapSelection? = nil, displayPriority: Float = 500, zPriority: Float = 500,
         isDraggable: Bool = false, minimumLabelZoom: Double = 8, animatesMovement: Bool = false,
         labelEmphasis: Bool = false) {
        self.key = key
        self.kind = kind
        self.coordinate = coordinate
        self.title = title
        self.symbol = symbol
        self.label = label
        self.secondaryLabel = secondaryLabel
        self.rotationTrue = rotationTrue
        self.selection = selection
        self.displayPriority = displayPriority
        self.zPriority = zPriority
        self.isDraggable = isDraggable
        self.minimumLabelZoom = minimumLabelZoom
        self.animatesMovement = animatesMovement
        self.labelEmphasis = labelEmphasis
    }

    /// Equal apart from the coordinate.
    func looksSame(as other: AnnotationSpec) -> Bool {
        var copy = other
        copy.coordinate = coordinate
        return copy == self
    }
}

/// The MKAnnotation used for every SkyControl point. `coordinate` is KVO-observable
/// (`@objc dynamic`) so MapKit moves (and can animate) the view when it changes.
final class MapPointAnnotation: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var title: String?
    private(set) var spec: AnnotationSpec

    init(spec: AnnotationSpec) {
        self.spec = spec
        self.coordinate = spec.coordinate.clCoordinate
        self.title = spec.title
        super.init()
    }

    var key: String { spec.key }

    /// Replaces the description (the coordinate is updated by the caller).
    func update(spec newSpec: AnnotationSpec) {
        spec = newSpec
        title = newSpec.title
    }

    /// Records a coordinate changed by the user (drag) without touching MapKit.
    func syncSpecCoordinate() {
        spec.coordinate = Coordinate(coordinate)
    }
}

/// Annotation view: a symbol image (rotatable) with an ident label underneath that does
/// not rotate.
final class SymbolAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "SkyControl.SymbolAnnotationView"

    private let symbolView = UIImageView()
    private let labelView = UILabel()

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        backgroundColor = .clear
        clipsToBounds = false
        canShowCallout = false
        collisionMode = .circle
        symbolView.contentMode = .center
        addSubview(symbolView)
        labelView.textAlignment = .center
        labelView.numberOfLines = 2
        labelView.layer.shadowColor = UIColor.white.cgColor
        labelView.layer.shadowRadius = 1.6
        labelView.layer.shadowOpacity = 1
        labelView.layer.shadowOffset = .zero
        labelView.isUserInteractionEnabled = false
        addSubview(labelView)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        symbolView.transform = .identity
        labelView.text = nil
        labelView.isHidden = true
    }

    /// Applies image and label.
    func configure(image: UIImage, label: String?, secondaryLabel: String?, labelColor: UIColor,
                   haloColor: UIColor, labelScale: CGFloat, showsLabel: Bool) {
        let size = image.size
        bounds = CGRect(origin: .zero, size: size)
        centerOffset = .zero
        symbolView.image = image
        symbolView.bounds = CGRect(origin: .zero, size: size)
        symbolView.center = CGPoint(x: size.width / 2, y: size.height / 2)

        let lines = [label, secondaryLabel].compactMap { $0 }.filter { !$0.isEmpty }
        labelView.text = lines.joined(separator: "\n")
        labelView.font = .systemFont(ofSize: 10.5 * labelScale, weight: .semibold)
        labelView.textColor = labelColor
        labelView.layer.shadowColor = haloColor.cgColor
        let fitting = labelView.sizeThatFits(CGSize(width: 160, height: 60))
        labelView.bounds = CGRect(origin: .zero, size: CGSize(width: ceil(fitting.width) + 4, height: ceil(fitting.height)))
        labelView.center = CGPoint(x: size.width / 2, y: size.height + labelView.bounds.height / 2)
        labelView.isHidden = !showsLabel || lines.isEmpty
    }

    /// Shows or hides the label (zoom declutter).
    func setLabelVisible(_ visible: Bool) {
        labelView.isHidden = !visible || (labelView.text ?? "").isEmpty
    }

    /// Rotates the symbol (not the label) to `degrees` relative to the screen's up.
    func setSymbolRotation(degrees: Double?) {
        guard let degrees else {
            symbolView.transform = .identity
            return
        }
        symbolView.transform = CGAffineTransform(rotationAngle: CGFloat(degrees * .pi / 180))
    }
}
