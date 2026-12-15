import SkyCore
import UIKit

/// State of a route waypoint symbol.
enum RouteWaypointSymbolState: Hashable {
    case upcoming
    /// The waypoint the aircraft is flying to.
    case active
    case passed
}

/// Every map symbol SkyControl draws. Symbols are drawn north-up; the annotation view
/// rotates the ones that carry a direction (runway bar, ownship, traffic).
enum MapSymbol: Hashable {
    case airport(AirportType, runwayBar: Bool)
    case navaid(NavaidType)
    case reportingPoint(compulsory: Bool)
    case obstacle(prominent: Bool)
    case userWaypoint
    case routeWaypoint(number: Int, state: RouteWaypointSymbolState)
    case alternate
    case ownship(stale: Bool)
    case traffic(alert: Bool)
    case weather(MapFlightCategory)
}

/// Draws map symbols with `UIGraphicsImageRenderer` and caches them by symbol and
/// night mode, so thousands of annotations share a handful of images.
final class MapSymbolRenderer {
    /// Shared instance (main actor).
    static let shared = MapSymbolRenderer()

    private struct Key: Hashable {
        var symbol: MapSymbol
        var night: Bool
    }

    private var cache: [Key: UIImage] = [:]

    init() {}

    /// The image for a symbol (cached).
    func image(for symbol: MapSymbol, night: Bool) -> UIImage {
        let key = Key(symbol: symbol, night: night)
        if let cached = cache[key] { return cached }
        let image = draw(symbol, night: night)
        if cache.count > 400 { cache.removeAll(keepingCapacity: true) }
        cache[key] = image
        return image
    }

    /// Drops all cached images (memory warning).
    func purge() { cache.removeAll() }

    // MARK: Drawing

    private func draw(_ symbol: MapSymbol, night: Bool) -> UIImage {
        func c(_ color: UIColor) -> UIColor { Palette.adjusted(color, night: night) }
        let paper = night ? Palette.ui(0x1C1C1E) : UIColor.white

        switch symbol {
        case .airport(let type, let runwayBar):
            return drawAirport(type, runwayBar: runwayBar, paper: paper, tint: c)
        case .navaid(let type):
            return drawNavaid(type, paper: paper, tint: c)
        case .reportingPoint(let compulsory):
            return render(CGSize(width: 18, height: 18)) { ctx, size in
                let path = UIBezierPath()
                path.move(to: CGPoint(x: size.width / 2, y: 2))
                path.addLine(to: CGPoint(x: size.width - 2, y: size.height - 3))
                path.addLine(to: CGPoint(x: 2, y: size.height - 3))
                path.close()
                path.lineWidth = 1.8
                if compulsory {
                    c(Palette.reportingPointUI).setFill()
                    path.fill()
                } else {
                    paper.withAlphaComponent(0.9).setFill()
                    path.fill()
                }
                c(Palette.reportingPointUI).setStroke()
                path.stroke()
            }
        case .obstacle(let prominent):
            let color = c(prominent ? Palette.obstacleProminentUI : Palette.obstacleUI)
            return render(CGSize(width: 16, height: 20)) { ctx, size in
                let halo = UIBezierPath()
                halo.move(to: CGPoint(x: 3, y: size.height - 3))
                halo.addLine(to: CGPoint(x: size.width / 2, y: 3))
                halo.addLine(to: CGPoint(x: size.width - 3, y: size.height - 3))
                halo.lineWidth = 3.6
                halo.lineJoin = .round
                halo.lineCapStyle = .round
                paper.withAlphaComponent(0.8).setStroke()
                halo.stroke()
                halo.lineWidth = 1.8
                color.setStroke()
                halo.stroke()
                let dot = UIBezierPath(ovalIn: CGRect(x: size.width / 2 - 1.8, y: size.height - 5, width: 3.6, height: 3.6))
                color.setFill()
                dot.fill()
            }
        case .userWaypoint:
            return render(CGSize(width: 18, height: 18)) { ctx, size in
                let path = UIBezierPath()
                path.move(to: CGPoint(x: size.width / 2, y: 2))
                path.addLine(to: CGPoint(x: size.width - 2, y: size.height / 2))
                path.addLine(to: CGPoint(x: size.width / 2, y: size.height - 2))
                path.addLine(to: CGPoint(x: 2, y: size.height / 2))
                path.close()
                c(Palette.userWaypointUI).setFill()
                path.fill()
                path.lineWidth = 1.5
                paper.setStroke()
                path.stroke()
            }
        case .routeWaypoint(let number, let state):
            let diameter: CGFloat = state == .active ? 26 : 22
            let fill: UIColor
            switch state {
            case .upcoming: fill = c(Palette.routeMagentaUI)
            case .active: fill = c(Palette.routeActiveUI)
            case .passed: fill = c(Palette.routePassedUI)
            }
            return render(CGSize(width: diameter + 4, height: diameter + 4)) { ctx, size in
                let rect = CGRect(x: 2, y: 2, width: diameter, height: diameter)
                let circle = UIBezierPath(ovalIn: rect)
                fill.setFill()
                circle.fill()
                circle.lineWidth = state == .active ? 3 : 2
                UIColor.white.setStroke()
                circle.stroke()
                self.drawCentered("\(number)", in: rect,
                                  font: .systemFont(ofSize: number > 99 ? 9 : 11, weight: .bold), color: .white)
            }
        case .alternate:
            return render(CGSize(width: 24, height: 24)) { ctx, size in
                let rect = CGRect(x: 2, y: 2, width: 20, height: 20)
                let circle = UIBezierPath(ovalIn: rect)
                paper.setFill()
                circle.fill()
                circle.lineWidth = 2
                circle.setLineDash([3, 2], count: 2, phase: 0)
                c(Palette.routeMagentaUI).setStroke()
                circle.stroke()
                self.drawCentered("A", in: rect, font: .systemFont(ofSize: 11, weight: .heavy), color: c(Palette.routeMagentaUI))
            }
        case .ownship(let stale):
            return drawOwnship(stale: stale)
        case .traffic(let alert):
            let color = alert ? Palette.trafficAlertUI : c(Palette.trafficUI)
            return render(CGSize(width: 28, height: 28)) { ctx, size in
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 14, y: 2))
                path.addLine(to: CGPoint(x: 25, y: 25))
                path.addLine(to: CGPoint(x: 14, y: 19))
                path.addLine(to: CGPoint(x: 3, y: 25))
                path.close()
                path.lineJoin = .round
                color.setFill()
                path.fill()
                path.lineWidth = 1.5
                (night ? UIColor.black : UIColor.white).setStroke()
                path.stroke()
            }
        case .weather(let category):
            let color = Palette.adjusted(Palette.flightCategoryUI(category == .unknown ? nil : category.rawValue), night: night)
            return render(CGSize(width: 14, height: 14)) { ctx, size in
                let circle = UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 10, height: 10))
                color.setFill()
                circle.fill()
                circle.lineWidth = 1.5
                paper.setStroke()
                circle.stroke()
            }
        }
    }

    private func drawAirport(_ type: AirportType, runwayBar: Bool, paper: UIColor,
                             tint: (UIColor) -> UIColor) -> UIImage {
        render(CGSize(width: 28, height: 28)) { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func circle(_ r: CGFloat) -> UIBezierPath {
                UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            }
            func bar(_ color: UIColor, length: CGFloat, width: CGFloat) {
                let rect = CGRect(x: center.x - width / 2, y: center.y - length / 2, width: width, height: length)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: width / 2)
                color.setFill()
                path.fill()
            }

            switch type {
            case .international, .regional:
                let color = tint(Palette.aerodromeControlledUI)
                let disc = circle(8)
                color.setFill()
                disc.fill()
                disc.lineWidth = 1.5
                paper.setStroke()
                disc.stroke()
                if runwayBar { bar(paper, length: 13, width: 3.2) }
            case .airfield, .privateStrip, .water:
                let color = tint(Palette.aerodromeCivilUI)
                let r: CGFloat = type == .privateStrip ? 6 : 7.5
                let ring = circle(r)
                paper.withAlphaComponent(0.9).setFill()
                ring.fill()
                ring.lineWidth = 2
                color.setStroke()
                ring.stroke()
                if runwayBar { bar(color, length: 20, width: 3.4) }
                if type == .water {
                    self.drawCentered("~", in: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12),
                                      font: .systemFont(ofSize: 10, weight: .bold), color: color)
                }
            case .military:
                let color = tint(Palette.aerodromeMilitaryUI)
                let outer = circle(9)
                outer.lineWidth = 1.5
                color.setStroke()
                outer.stroke()
                let inner = circle(6)
                paper.withAlphaComponent(0.9).setFill()
                inner.fill()
                inner.lineWidth = 2
                inner.stroke()
                for i in 0..<4 {
                    let angle = CGFloat(i) * .pi / 2 + .pi / 4
                    let tick = UIBezierPath()
                    tick.move(to: CGPoint(x: center.x + cos(angle) * 9, y: center.y + sin(angle) * 9))
                    tick.addLine(to: CGPoint(x: center.x + cos(angle) * 12.5, y: center.y + sin(angle) * 12.5))
                    tick.lineWidth = 2
                    tick.stroke()
                }
                if runwayBar { bar(color, length: 18, width: 3) }
            case .ulm:
                let color = tint(Palette.aerodromeULMUI)
                let ring = circle(6.5)
                paper.withAlphaComponent(0.9).setFill()
                ring.fill()
                ring.lineWidth = 1.6
                color.setStroke()
                ring.stroke()
                self.drawCentered("U", in: CGRect(x: center.x - 6, y: center.y - 6, width: 12, height: 12),
                                  font: .systemFont(ofSize: 8.5, weight: .heavy), color: color)
            case .glider:
                let color = tint(Palette.aerodromeGliderUI)
                let ring = circle(7.5)
                paper.withAlphaComponent(0.9).setFill()
                ring.fill()
                ring.lineWidth = 1.8
                color.setStroke()
                ring.stroke()
                let wings = UIBezierPath()
                wings.move(to: CGPoint(x: center.x - 11, y: center.y + 1))
                wings.addQuadCurve(to: CGPoint(x: center.x, y: center.y - 1), controlPoint: CGPoint(x: center.x - 5, y: center.y - 3))
                wings.addQuadCurve(to: CGPoint(x: center.x + 11, y: center.y + 1), controlPoint: CGPoint(x: center.x + 5, y: center.y - 3))
                wings.lineWidth = 2
                wings.lineCapStyle = .round
                wings.stroke()
            case .heliport:
                let color = tint(Palette.heliportUI)
                let ring = circle(8)
                paper.withAlphaComponent(0.9).setFill()
                ring.fill()
                ring.lineWidth = 1.8
                color.setStroke()
                ring.stroke()
                self.drawCentered("H", in: CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14),
                                  font: .systemFont(ofSize: 10, weight: .heavy), color: color)
            case .closed:
                let color = tint(Palette.closedUI)
                let ring = circle(7)
                ring.lineWidth = 1.5
                color.setStroke()
                ring.stroke()
                let cross = UIBezierPath()
                cross.move(to: CGPoint(x: center.x - 5, y: center.y - 5))
                cross.addLine(to: CGPoint(x: center.x + 5, y: center.y + 5))
                cross.move(to: CGPoint(x: center.x + 5, y: center.y - 5))
                cross.addLine(to: CGPoint(x: center.x - 5, y: center.y + 5))
                cross.lineWidth = 2
                cross.lineCapStyle = .round
                cross.stroke()
            }
        }
    }

    private func drawNavaid(_ type: NavaidType, paper: UIColor, tint: (UIColor) -> UIColor) -> UIImage {
        render(CGSize(width: 26, height: 26)) { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let blue = tint(Palette.navaidBlueUI)

            func hexagon(radius: CGFloat) -> UIBezierPath {
                let path = UIBezierPath()
                for i in 0..<6 {
                    let angle = CGFloat(i) * .pi / 3
                    let point = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                    if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.close()
                return path
            }
            func dot(_ color: UIColor, radius: CGFloat = 1.8) {
                color.setFill()
                UIBezierPath(ovalIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)).fill()
            }

            switch type {
            case .vor, .dvor:
                let hex = hexagon(radius: 8)
                paper.withAlphaComponent(0.85).setFill()
                hex.fill()
                hex.lineWidth = 1.8
                blue.setStroke()
                hex.stroke()
                dot(blue)
            case .vorDME, .dvorDME:
                let square = UIBezierPath(rect: CGRect(x: center.x - 9, y: center.y - 8, width: 18, height: 16))
                paper.withAlphaComponent(0.85).setFill()
                square.fill()
                square.lineWidth = 1.4
                blue.setStroke()
                square.stroke()
                let hex = hexagon(radius: 7)
                hex.lineWidth = 1.6
                hex.stroke()
                dot(blue)
            case .vortac, .tacan:
                let hex = hexagon(radius: 7.5)
                paper.withAlphaComponent(0.85).setFill()
                hex.fill()
                hex.lineWidth = 1.6
                blue.setStroke()
                hex.stroke()
                // Three filled lobes on alternate sides (TACAN symbol).
                blue.setFill()
                for i in stride(from: 0, to: 6, by: 2) {
                    let a0 = CGFloat(i) * .pi / 3, a1 = CGFloat(i + 1) * .pi / 3
                    let p0 = CGPoint(x: center.x + cos(a0) * 7.5, y: center.y + sin(a0) * 7.5)
                    let p1 = CGPoint(x: center.x + cos(a1) * 7.5, y: center.y + sin(a1) * 7.5)
                    let mid = (a0 + a1) / 2
                    let out = CGPoint(x: cos(mid) * 3.5, y: sin(mid) * 3.5)
                    let lobe = UIBezierPath()
                    lobe.move(to: p0)
                    lobe.addLine(to: p1)
                    lobe.addLine(to: CGPoint(x: p1.x + out.x, y: p1.y + out.y))
                    lobe.addLine(to: CGPoint(x: p0.x + out.x, y: p0.y + out.y))
                    lobe.close()
                    lobe.fill()
                }
                dot(blue)
            case .dme:
                let square = UIBezierPath(rect: CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14))
                paper.withAlphaComponent(0.85).setFill()
                square.fill()
                square.lineWidth = 1.8
                blue.setStroke()
                square.stroke()
                dot(blue)
            case .ndb:
                let purple = tint(Palette.ndbPurpleUI)
                purple.setFill()
                for (radius, count) in [(5.0, 10), (9.0, 16)] as [(CGFloat, Int)] {
                    for i in 0..<count {
                        let angle = CGFloat(i) * 2 * .pi / CGFloat(count)
                        let p = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
                        UIBezierPath(ovalIn: CGRect(x: p.x - 0.9, y: p.y - 0.9, width: 1.8, height: 1.8)).fill()
                    }
                }
                dot(purple, radius: 2.2)
            }
        }
    }

    private func drawOwnship(stale: Bool) -> UIImage {
        render(CGSize(width: 40, height: 40)) { ctx, size in
            // Top-down aircraft silhouette pointing north, centred on the image.
            let path = UIBezierPath()
            let cx = size.width / 2
            path.move(to: CGPoint(x: cx, y: 3))                    // nose
            path.addLine(to: CGPoint(x: cx + 2.6, y: 9))
            path.addLine(to: CGPoint(x: cx + 2.6, y: 15))
            path.addLine(to: CGPoint(x: cx + 17, y: 21))            // right wing tip
            path.addLine(to: CGPoint(x: cx + 17, y: 24))
            path.addLine(to: CGPoint(x: cx + 2.6, y: 22))
            path.addLine(to: CGPoint(x: cx + 2, y: 31))
            path.addLine(to: CGPoint(x: cx + 7, y: 34))             // right tailplane
            path.addLine(to: CGPoint(x: cx + 7, y: 36.5))
            path.addLine(to: CGPoint(x: cx, y: 35))
            path.addLine(to: CGPoint(x: cx - 7, y: 36.5))
            path.addLine(to: CGPoint(x: cx - 7, y: 34))             // left tailplane
            path.addLine(to: CGPoint(x: cx - 2, y: 31))
            path.addLine(to: CGPoint(x: cx - 2.6, y: 22))
            path.addLine(to: CGPoint(x: cx - 17, y: 24))
            path.addLine(to: CGPoint(x: cx - 17, y: 21))            // left wing tip
            path.addLine(to: CGPoint(x: cx - 2.6, y: 15))
            path.addLine(to: CGPoint(x: cx - 2.6, y: 9))
            path.close()
            path.lineJoin = .round
            (stale ? UIColor.systemGray : Palette.ownshipUI).setFill()
            path.fill()
            path.lineWidth = 1.5
            Palette.ownshipOutlineUI.setStroke()
            path.stroke()
        }
    }

    private func render(_ size: CGSize, _ actions: (UIGraphicsImageRendererContext, CGSize) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            actions(context, size)
        }
    }

    private func drawCentered(_ text: String, in rect: CGRect, font: UIFont, color: UIColor) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let string = NSAttributedString(string: text, attributes: attributes)
        let textSize = string.size()
        let origin = CGPoint(x: rect.midX - textSize.width / 2, y: rect.midY - textSize.height / 2)
        string.draw(at: origin)
    }
}
