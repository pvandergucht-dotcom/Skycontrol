import CoreGraphics
import Foundation
import ImageIO
import MapKit
import UIKit

/// Raster tile layer for OpenStreetMap, OpenTopoMap, openAIP and rain radar.
///
/// * Sends a proper User-Agent (OSM tile usage policy).
/// * Two-level cache: an in-memory `NSCache` plus a disk-backed `URLCache`
///   (`Caches/Tiles`), loading cached tiles first so the map works offline.
/// * Over-zooms beyond `nativeMaximumZ` by cropping and scaling the parent tile, so
///   layers with a low native zoom (rain radar) still show when zoomed in.
///
/// MapKit calls `loadTile` on background threads, so the class is `nonisolated`.
nonisolated final class CachingTileOverlay: MKTileOverlay {
    /// Errors returned to MapKit.
    nonisolated enum TileError: Error {
        case invalidTemplate
        case httpStatus(Int)
        case undecodable
    }

    /// URL template with `{z}`, `{x}`, `{y}` and optionally `{s}` (a/b/c subdomain).
    let template: String
    /// Highest zoom the server provides; deeper zooms are synthesised.
    let nativeMaximumZ: Int
    /// Identifies the layer in overlay bookkeeping (e.g. "osm", "radar:1700000000").
    let layerID: String

    private let memoryCache = NSCache<NSString, NSData>()
    private let session: URLSession

    /// The shared URL session: User-Agent per OSM policy, disk cache in Caches/Tiles.
    static let sharedSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpAdditionalHeaders = ["User-Agent": "SkyControl-EFB/1.0 (iOS; +https://skycontrol.be)"]
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 20
        configuration.httpMaximumConnectionsPerHost = 4
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let directory = caches?.appendingPathComponent("Tiles", isDirectory: true)
        configuration.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024,
                                          diskCapacity: 512 * 1024 * 1024,
                                          directory: directory)
        return URLSession(configuration: configuration)
    }()

    /// - Parameters:
    ///   - template: tile URL template.
    ///   - layerID: bookkeeping id.
    ///   - nativeMaximumZ: deepest zoom served by the tile server.
    ///   - replacesMapContent: true for full base maps (Apple's map is not drawn underneath).
    init(template: String, layerID: String, nativeMaximumZ: Int = 19, replacesMapContent: Bool = false) {
        self.template = template
        self.layerID = layerID
        self.nativeMaximumZ = nativeMaximumZ
        self.session = CachingTileOverlay.sharedSession
        super.init(urlTemplate: nil)
        self.canReplaceMapContent = replacesMapContent
        self.minimumZ = 1
        self.maximumZ = 21
        self.tileSize = CGSize(width: 256, height: 256)
        memoryCache.countLimit = 600
    }

    /// The URL of a tile, or nil when the template is malformed.
    func tileURL(z: Int, x: Int, y: Int) -> URL? {
        let subdomains = ["a", "b", "c"]
        let subdomain = subdomains[abs(x &+ y) % subdomains.count]
        let string = template
            .replacingOccurrences(of: "{z}", with: String(z))
            .replacingOccurrences(of: "{x}", with: String(x))
            .replacingOccurrences(of: "{y}", with: String(y))
            .replacingOccurrences(of: "{s}", with: subdomain)
            .replacingOccurrences(of: "{r}", with: "")
        return URL(string: string)
    }

    nonisolated override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, (any Error)?) -> Void) {
        let key = "\(path.z)/\(path.x)/\(path.y)" as NSString
        if let cached = memoryCache.object(forKey: key) {
            result(cached as Data, nil)
            return
        }
        if path.z > nativeMaximumZ {
            loadOverzoomed(path: path, key: key, result: result)
            return
        }
        fetch(z: path.z, x: path.x, y: path.y) { [memoryCache] data, error in
            if let data {
                memoryCache.setObject(data as NSData, forKey: key)
            }
            result(data, error)
        }
    }

    // MARK: Private

    private func fetch(z: Int, x: Int, y: Int, completion: @escaping (Data?, (any Error)?) -> Void) {
        let parentKey = "\(z)/\(x)/\(y)" as NSString
        if let cached = memoryCache.object(forKey: parentKey) {
            completion(cached as Data, nil)
            return
        }
        guard let url = tileURL(z: z, x: x, y: y) else {
            completion(nil, TileError.invalidTemplate)
            return
        }
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 20)
        let task = session.dataTask(with: request) { data, response, error in
            if let error {
                completion(nil, error)
                return
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                completion(nil, TileError.httpStatus(http.statusCode))
                return
            }
            completion(data, nil)
        }
        task.resume()
    }

    private func loadOverzoomed(path: MKTileOverlayPath, key: NSString, result: @escaping (Data?, (any Error)?) -> Void) {
        let depth = path.z - nativeMaximumZ
        let factor = 1 << depth
        let parentX = path.x >> depth
        let parentY = path.y >> depth
        let subX = path.x - (parentX << depth)
        let subY = path.y - (parentY << depth)
        let parentKey = "\(nativeMaximumZ)/\(parentX)/\(parentY)" as NSString
        fetch(z: nativeMaximumZ, x: parentX, y: parentY) { [memoryCache] data, error in
            guard let data else {
                result(nil, error)
                return
            }
            memoryCache.setObject(data as NSData, forKey: parentKey)
            guard let tile = Self.crop(data, subX: subX, subY: subY, factor: factor, outputSize: 256) else {
                result(nil, TileError.undecodable)
                return
            }
            memoryCache.setObject(tile as NSData, forKey: key)
            result(tile, nil)
        }
    }

    /// Crops the (subX, subY) cell of a `factor`×`factor` grid out of a tile image and
    /// scales it to `outputSize` pixels, returning PNG data.
    static func crop(_ data: Data, subX: Int, subY: Int, factor: Int, outputSize: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              factor > 0 else { return nil }
        let cellWidth = CGFloat(image.width) / CGFloat(factor)
        let cellHeight = CGFloat(image.height) / CGFloat(factor)
        let rect = CGRect(x: CGFloat(subX) * cellWidth, y: CGFloat(subY) * cellHeight,
                          width: cellWidth, height: cellHeight).integral
        guard let cropped = image.cropping(to: rect),
              let context = CGContext(data: nil, width: outputSize, height: outputSize, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: outputSize, height: outputSize))
        guard let output = context.makeImage() else { return nil }
        let buffer = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(buffer as CFMutableData, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, output, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return buffer as Data
    }
}

/// Well-known tile templates.
nonisolated enum TileTemplates {
    /// OpenStreetMap standard tiles (respect the tile usage policy: User-Agent, no bulk download).
    static let openStreetMap = "https://tile.openstreetmap.org/{z}/{x}/{y}.png"
    /// OpenTopoMap (max zoom 17).
    static let openTopoMap = "https://tile.opentopomap.org/{z}/{x}/{y}.png"
}

/// Polygon renderer that adds a subtle diagonal hatch band along the inside of the
/// boundary — the ICAO chart convention for restricted, danger and prohibited areas.
///
/// MapKit draws overlays on background threads, so the class is `nonisolated`; set the
/// hatch properties right after creation, before MapKit draws.
nonisolated final class HatchedPolygonRenderer: MKPolygonRenderer {
    /// Hatch line colour.
    var hatchColor: UIColor = .red
    /// Distance between hatch lines, screen points.
    var hatchSpacing: CGFloat = 7
    /// Width of the hatched band inside the boundary, screen points.
    var bandWidth: CGFloat = 9
    /// Hatch line width, screen points.
    var hatchLineWidth: CGFloat = 1

    nonisolated override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
        super.draw(mapRect, zoomScale: zoomScale, in: context)
        guard let path = self.path, zoomScale > 0 else { return }
        let spacing = hatchSpacing / zoomScale
        let band = bandWidth / zoomScale
        let drawRect = rect(for: mapRect)

        context.saveGState()
        // Clip to the inside of the polygon…
        context.addPath(path)
        context.clip()
        // …and to a band along its boundary.
        context.addPath(path)
        context.setLineWidth(band * 2)
        context.replacePathWithStrokedPath()
        context.clip()

        // Diagonal lines x - y = k * spacing, aligned globally so tiles match up.
        context.setStrokeColor(hatchColor.cgColor)
        context.setLineWidth(hatchLineWidth / zoomScale)
        let kMin = Int(((drawRect.minX - drawRect.maxY) / spacing).rounded(.down))
        let kMax = Int(((drawRect.maxX - drawRect.minY) / spacing).rounded(.up))
        if kMax >= kMin {
            for k in kMin...kMax {
                let offset = CGFloat(k) * spacing
                context.move(to: CGPoint(x: drawRect.minY + offset, y: drawRect.minY))
                context.addLine(to: CGPoint(x: drawRect.maxY + offset, y: drawRect.maxY))
            }
        }
        context.strokePath()
        context.restoreGState()
    }
}
