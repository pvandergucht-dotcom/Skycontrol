import Foundation
import SkyCore

/// A winds-and-temperatures-aloft table for display: rows are altitudes (highest first),
/// columns are locations.
public struct WindsAloftTable: Hashable, Sendable {
    /// A location column.
    public struct Column: Hashable, Sendable, Identifiable {
        /// Column index.
        public var id: Int
        /// Location of the column.
        public var coordinate: Coordinate
        /// Column title (location name or ICAO-style coordinate).
        public var name: String

        /// Creates a value from already-decoded components.
        public init(id: Int, coordinate: Coordinate, name: String) {
            self.id = id
            self.coordinate = coordinate
            self.name = name
        }
    }

    /// One value: wind and temperature at an altitude and location.
    public struct Cell: Hashable, Sendable, Identifiable {
        /// Column index.
        public var id: Int
        /// Altitude, ft AMSL.
        public var altitudeFt: Double
        /// Wind (true); nil when no data.
        public var wind: Wind?
        /// Temperature, °C; nil when no data.
        public var temperatureC: Double?

        /// Creates a value from already-decoded components.
        public init(id: Int, altitudeFt: Double, wind: Wind?, temperatureC: Double?) {
            self.id = id
            self.altitudeFt = altitudeFt
            self.wind = wind
            self.temperatureC = temperatureC
        }

        /// "240/15" (degrees true / kt), "---" when unknown.
        public var windText: String { wind?.description ?? "---" }

        /// "+05", "-03", "--" when unknown.
        public var temperatureText: String {
            guard let t = temperatureC, t.isFinite else { return "--" }
            let r = wxRoundedInt(t)
            let digits = r.magnitude < 10 ? "0\(r.magnitude)" : "\(r.magnitude)"
            return (r >= 0 ? "+" : "-") + digits
        }

        /// "240/15 +05".
        public var text: String { "\(windText) \(temperatureText)" }
    }

    /// One altitude row.
    public struct Row: Hashable, Sendable, Identifiable {
        public var id: Int { wxRoundedInt(altitudeFt) }
        /// Altitude, ft AMSL.
        public var altitudeFt: Double
        /// One cell per column, in column order.
        public var cells: [Cell]

        /// Creates a value from already-decoded components.
        public init(altitudeFt: Double, cells: [Cell]) {
            self.altitudeFt = altitudeFt
            self.cells = cells
        }

        /// "4500 ft".
        public var altitudeText: String { "\(wxRoundedInt(altitudeFt)) ft" }
    }

    /// Default VFR altitudes, ft AMSL: 1000 … 10 000 ft.
    public static let defaultAltitudesFt: [Double] = [1000, 2000, 3000, 4000, 5000, 6000, 7000, 8000, 9000, 10_000]

    /// Valid time of the table.
    public var time: Date
    /// Location columns.
    public var columns: [Column]
    /// Highest altitude first.
    public var rows: [Row]

    /// Creates a value from already-decoded components.
    public init(time: Date, columns: [Column], rows: [Row]) {
        self.time = time
        self.columns = columns
        self.rows = rows
    }

    /// The cell for a row altitude and column index.
    public func cell(altitudeFt: Double, column: Int) -> Cell? {
        rows.first { abs($0.altitudeFt - altitudeFt) < 0.5 }?.cells.first { $0.id == column }
    }
}

extension WindsAloftForecast {
    /// A table of the forecast grid points (or `locations`, when given) at `time`.
    /// - Parameters:
    ///   - locations: optional (name, coordinate) pairs, e.g. aerodromes along a route;
    ///     values are interpolated. When nil, the forecast's own grid points are used.
    ///   - altitudesFt: row altitudes, ft AMSL (any order; shown highest first).
    public func windsTable(at time: Date, locations: [(name: String, coordinate: Coordinate)]? = nil,
                           altitudesFt: [Double] = WindsAloftTable.defaultAltitudesFt) -> WindsAloftTable {
        let columns: [WindsAloftTable.Column]
        if let locs = locations {
            columns = locs.enumerated().map { .init(id: $0.offset, coordinate: $0.element.coordinate, name: $0.element.name) }
        } else {
            columns = points.enumerated().map {
                .init(id: $0.offset, coordinate: $0.element.coordinate,
                      name: $0.element.name ?? CoordinateFormat.icaoMinutes($0.element.coordinate))
            }
        }
        let altitudes = Array(Set(altitudesFt.filter(\.isFinite))).sorted(by: >)
        let neighbours = columns.map { nearestPoints(to: $0.coordinate) }
        let rows = altitudes.map { alt in
            WindsAloftTable.Row(altitudeFt: alt, cells: columns.map { col in
                let s: WindsAloftSample?
                if locations == nil, col.id < points.count {
                    s = points[col.id].sample(altitudeFt: alt, time: time, maximumExtrapolation: maximumTimeExtrapolation)
                } else {
                    s = sample(neighbours: neighbours[col.id], coordinate: col.coordinate, altitudeFt: alt, time: time)
                }
                return WindsAloftTable.Cell(id: col.id, altitudeFt: alt, wind: s?.wind, temperatureC: s?.temperatureC)
            })
        }
        return WindsAloftTable(time: time, columns: columns, rows: rows)
    }
}
