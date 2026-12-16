import Foundation
import SkyCore

/// A uniform latitude/longitude grid that maps cells to item indices (positions in an array
/// owned by the caller). Points go into one cell; areas go into every cell their bounding box
/// touches. Queries return *candidates* — callers refine with exact geometry.
///
/// Items whose bounding box would cover more than `maximumCellsPerItem` cells (an FIR, a UIR)
/// are kept in a small "oversized" list that every query returns, so the index stays compact.
/// Invalid (non-finite) coordinates are ignored.
public struct SpatialGridIndex: Hashable, Sendable {
    /// Integer cell coordinates: `x` = ⌊longitude / size⌋, `y` = ⌊latitude / size⌋.
    public struct Cell: Hashable, Sendable {
        public var x: Int
        public var y: Int
        public init(x: Int, y: Int) { self.x = x; self.y = y }
    }

    /// Cell edge in degrees (0.1° ≈ 6 NM north–south).
    public let cellSizeDegrees: Double
    public let maximumCellsPerItem: Int
    private var cells: [Cell: [Int]] = [:]
    private var oversized: [Int] = []
    /// Number of insert calls that were accepted.
    public private(set) var count = 0

    public init(cellSizeDegrees: Double = 0.1, maximumCellsPerItem: Int = 4096) {
        self.cellSizeDegrees = cellSizeDegrees.isFinite && cellSizeDegrees > 0.001 ? cellSizeDegrees : 0.1
        self.maximumCellsPerItem = max(1, maximumCellsPerItem)
    }

    /// Builds an index of points (`item` = array position).
    public init(points: [Coordinate], cellSizeDegrees: Double = 0.1) {
        self.init(cellSizeDegrees: cellSizeDegrees)
        for (i, p) in points.enumerated() { insert(i, at: p) }
    }

    /// Builds an index of areas (`item` = array position; nil boxes are skipped).
    public init(boxes: [BoundingBox?], cellSizeDegrees: Double = 0.25, maximumCellsPerItem: Int = 4096) {
        self.init(cellSizeDegrees: cellSizeDegrees, maximumCellsPerItem: maximumCellsPerItem)
        for (i, b) in boxes.enumerated() { if let b { insert(i, covering: b) } }
    }

    /// Number of non-empty cells.
    public var cellCount: Int { cells.count }

    /// The cell containing `coordinate`, or nil when the coordinate is not finite.
    public func cell(for coordinate: Coordinate) -> Cell? {
        guard let x = index(coordinate.longitude), let y = index(coordinate.latitude) else { return nil }
        return Cell(x: x, y: y)
    }

    /// Adds a point item.
    public mutating func insert(_ item: Int, at coordinate: Coordinate) {
        guard let c = cell(for: coordinate) else { return }
        cells[c, default: []].append(item)
        count += 1
    }

    /// Adds an area item to every cell its box touches.
    public mutating func insert(_ item: Int, covering box: BoundingBox) {
        guard let range = cellRange(box) else { return }
        let n = (range.x1 - range.x0 + 1) * (range.y1 - range.y0 + 1)
        count += 1
        if n > maximumCellsPerItem {
            oversized.append(item)
            return
        }
        for x in range.x0...range.x1 {
            for y in range.y0...range.y1 { cells[Cell(x: x, y: y), default: []].append(item) }
        }
    }

    /// Candidate items in or touching `box`, sorted and de-duplicated.
    public func items(in box: BoundingBox) -> [Int] {
        guard let range = cellRange(box) else { return oversized.sorted() }
        var found = Set(oversized)
        let queryCells = (range.x1 - range.x0 + 1) * (range.y1 - range.y0 + 1)
        if queryCells > cells.count {
            for (cell, items) in cells
            where cell.x >= range.x0 && cell.x <= range.x1 && cell.y >= range.y0 && cell.y <= range.y1 {
                found.formUnion(items)
            }
        } else {
            for x in range.x0...range.x1 {
                for y in range.y0...range.y1 {
                    if let items = cells[Cell(x: x, y: y)] { found.formUnion(items) }
                }
            }
        }
        return found.sorted()
    }

    /// Candidate items whose cell contains `coordinate` (plus oversized items).
    public func items(at coordinate: Coordinate) -> [Int] {
        guard let c = cell(for: coordinate) else { return oversized.sorted() }
        var found = Set(oversized)
        if let items = cells[c] { found.formUnion(items) }
        return found.sorted()
    }

    /// Candidate items within `radiusNM` of `center` (box query; refine with real distances).
    public func items(near center: Coordinate, radiusNM: Double) -> [Int] {
        guard center.isValid, radiusNM.isFinite, radiusNM >= 0 else { return [] }
        return items(in: BoundingBox(center: center, radiusNM: radiusNM))
    }

    // MARK: - Internals

    private func index(_ degrees: Double) -> Int? {
        guard degrees.isFinite else { return nil }
        let v = (degrees / cellSizeDegrees).rounded(.down)
        return Int(max(-1_000_000, min(1_000_000, v)))
    }

    private func cellRange(_ box: BoundingBox) -> (x0: Int, x1: Int, y0: Int, y1: Int)? {
        guard let x0 = index(min(box.minLongitude, box.maxLongitude)), let x1 = index(max(box.minLongitude, box.maxLongitude)),
              let y0 = index(min(box.minLatitude, box.maxLatitude)), let y1 = index(max(box.minLatitude, box.maxLatitude))
        else { return nil }
        return (x0, x1, y0, y1)
    }
}
