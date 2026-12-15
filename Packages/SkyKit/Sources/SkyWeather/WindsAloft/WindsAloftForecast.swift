import Foundation
import SkyCore

/// Forecast winds and temperatures aloft for one hour at one grid point.
public struct WindsAloftHour: Codable, Hashable, Sendable {
    /// Valid time (UTC).
    public var time: Date
    /// Levels sorted by ascending altitude. Altitudes are geopotential heights (≈ altitude
    /// AMSL), winds are true, temperatures °C.
    public var levels: [WindLevel]

    /// Creates a value from already-decoded components.
    public init(time: Date, levels: [WindLevel]) {
        self.time = time
        self.levels = levels.sorted { $0.altitudeFt < $1.altitudeFt }
    }
}

/// One forecast location (a model grid point) with its hourly profiles.
public struct WindsAloftGridPoint: Codable, Hashable, Sendable, Identifiable {
    /// Stable identifier (name, index or coordinate text).
    public var id: String
    /// Grid-point position (the model grid cell, not necessarily the requested point).
    public var coordinate: Coordinate
    /// Optional label (e.g. "EBBR").
    public var name: String?
    /// Model terrain elevation at the grid point, ft.
    public var elevationFt: Double?
    /// Hourly profiles sorted by time.
    public var hours: [WindsAloftHour]

    /// Creates a value from already-decoded components.
    public init(id: String? = nil, coordinate: Coordinate, name: String? = nil, elevationFt: Double? = nil,
                hours: [WindsAloftHour]) {
        self.id = id ?? name ?? coordinate.description
        self.coordinate = coordinate
        self.name = name
        self.elevationFt = elevationFt
        self.hours = hours.sorted { $0.time < $1.time }
    }

    /// First and last forecast hour.
    public var timeRange: ClosedRange<Date>? {
        guard let first = hours.map(\.time).min(), let last = hours.map(\.time).max() else { return nil }
        return first...last
    }

    /// The hourly profile (with data) closest in time to `time`.
    public func nearestHour(to time: Date) -> WindsAloftHour? {
        hours.filter { !$0.levels.isEmpty }
            .min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }
    }

    /// Wind vector (east/north, kt, air moving TOWARDS) and temperature at an altitude and
    /// time: vertical linear interpolation of vector components (clamped at the ends) and
    /// linear interpolation between the bracketing hours.
    func sample(altitudeFt: Double, time: Date, maximumExtrapolation: TimeInterval) -> WindsAloftSample? {
        var before: WindsAloftHour?, after: WindsAloftHour?
        for h in hours where !h.levels.isEmpty {
            if h.time <= time, before.map({ h.time > $0.time }) ?? true { before = h }
            if h.time >= time, after.map({ h.time < $0.time }) ?? true { after = h }
        }
        switch (before, after) {
        case let (b?, a?):
            guard let sb = Self.verticalSample(b.levels, altitudeFt: altitudeFt),
                  let sa = Self.verticalSample(a.levels, altitudeFt: altitudeFt) else { return nil }
            let span = a.time.timeIntervalSince(b.time)
            guard span > 0 else { return sb }
            return WindsAloftSample.lerp(sb, sa, time.timeIntervalSince(b.time) / span)
        case let (b?, nil):
            guard time.timeIntervalSince(b.time) <= maximumExtrapolation else { return nil }
            return Self.verticalSample(b.levels, altitudeFt: altitudeFt)
        case let (nil, a?):
            guard a.time.timeIntervalSince(time) <= maximumExtrapolation else { return nil }
            return Self.verticalSample(a.levels, altitudeFt: altitudeFt)
        case (nil, nil):
            return nil
        }
    }

    /// Linear interpolation of the wind vector and temperature between the two levels that
    /// bracket `altitudeFt`; values are clamped below the lowest and above the highest level.
    static func verticalSample(_ levels: [WindLevel], altitudeFt: Double) -> WindsAloftSample? {
        let sorted = levels.filter { $0.altitudeFt.isFinite }.sorted { $0.altitudeFt < $1.altitudeFt }
        guard let first = sorted.first, let last = sorted.last else { return nil }
        if altitudeFt <= first.altitudeFt { return WindsAloftSample(first) }
        if altitudeFt >= last.altitudeFt { return WindsAloftSample(last) }
        for k in 0..<(sorted.count - 1) {
            let lo = sorted[k], hi = sorted[k + 1]
            if altitudeFt >= lo.altitudeFt && altitudeFt <= hi.altitudeFt {
                let span = hi.altitudeFt - lo.altitudeFt
                let f = span > 0 ? (altitudeFt - lo.altitudeFt) / span : 0
                return WindsAloftSample.lerp(WindsAloftSample(lo), WindsAloftSample(hi), f)
            }
        }
        return WindsAloftSample(last)
    }
}

/// Interpolated wind vector and temperature.
struct WindsAloftSample: Hashable, Sendable {
    var east: Double
    var north: Double
    var temperatureC: Double?

    init(east: Double, north: Double, temperatureC: Double?) {
        self.east = east
        self.north = north
        self.temperatureC = temperatureC
    }

    init(_ level: WindLevel) {
        let v = level.wind.vector
        self.init(east: v.east, north: v.north, temperatureC: level.temperatureC)
    }

    static func lerp(_ a: WindsAloftSample, _ b: WindsAloftSample, _ f: Double) -> WindsAloftSample {
        let t: Double?
        switch (a.temperatureC, b.temperatureC) {
        case let (x?, y?): t = x + (y - x) * f
        case let (x?, nil): t = x
        case let (nil, y?): t = y
        case (nil, nil): t = nil
        }
        return WindsAloftSample(east: a.east + (b.east - a.east) * f, north: a.north + (b.north - a.north) * f,
                                temperatureC: t)
    }

    var wind: Wind { Wind(east: east, north: north) }
}

/// The 0 °C level from a temperature profile.
public struct WindsAloftFreezingLevel: Hashable, Sendable, CustomStringConvertible {
    /// How the freezing level relates to the forecast levels.
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        /// The temperature falls through 0 °C at `altitudeFt`.
        case crossing
        /// Already at or below 0 °C at the lowest forecast level (freezing near the surface).
        case belowLowestLevel
        /// Above 0 °C at every level: the freezing level is higher than the highest level.
        case aboveHighestLevel
    }

    /// Crossing, below the lowest level or above the highest level.
    public var kind: Kind
    /// The (lowest) freezing level, ft AMSL, for `.crossing`.
    public var altitudeFt: Double?
    /// Every altitude where the profile crosses 0 °C (in either direction), ascending —
    /// more than one indicates an inversion (e.g. a warm layer aloft: freezing-rain risk).
    public var crossingsFt: [Double]
    /// Lowest forecast level examined, ft AMSL.
    public var lowestLevelFt: Double
    /// Highest forecast level examined, ft AMSL.
    public var highestLevelFt: Double

    /// Creates a value from already-decoded components.
    public init(kind: Kind, altitudeFt: Double?, crossingsFt: [Double], lowestLevelFt: Double, highestLevelFt: Double) {
        self.kind = kind
        self.altitudeFt = altitudeFt
        self.crossingsFt = crossingsFt
        self.lowestLevelFt = lowestLevelFt
        self.highestLevelFt = highestLevelFt
    }

    /// True when the profile crosses 0 °C more than once.
    public var hasMultipleCrossings: Bool { crossingsFt.count > 1 }

    /// "Freezing level 3200 ft", "At or below 400 ft", "Above 18 000 ft".
    public var description: String {
        switch kind {
        case .crossing: return "Freezing level \(wxRoundedInt((altitudeFt ?? 0))) ft"
        case .belowLowestLevel: return "Freezing at or below \(wxRoundedInt(lowestLevelFt)) ft"
        case .aboveHighestLevel: return "Freezing level above \(wxRoundedInt(highestLevelFt)) ft"
        }
    }
}

/// A gridded winds-and-temperatures-aloft forecast (e.g. from Open-Meteo) usable wherever a
/// SkyCore `WindProvider` is expected.
///
/// Interpolation: vertically and temporally per grid point (linear in wind vector components
/// — never in angles — and temperature, clamped at the lowest/highest level), then spatially
/// by inverse-distance weighting of the nearest grid points.
public struct WindsAloftForecast: WindProvider, Codable, Hashable, Sendable {
    /// Forecast grid points.
    public var points: [WindsAloftGridPoint]
    /// Free text, e.g. "Open-Meteo".
    public var source: String
    /// When the data was downloaded.
    public var retrievedAt: Date?
    /// How far before the first / after the last forecast hour values are still returned
    /// (clamped to that hour); beyond it queries return nil.
    public var maximumTimeExtrapolation: TimeInterval
    /// Number of nearest grid points used for inverse-distance weighting.
    public var neighbourCount: Int
    /// Inverse-distance weighting power (2 = classic Shepard).
    public var weightingPower: Double

    /// Creates a value from already-decoded components.
    public init(points: [WindsAloftGridPoint], source: String = "", retrievedAt: Date? = nil,
                maximumTimeExtrapolation: TimeInterval = 3 * 3600, neighbourCount: Int = 4, weightingPower: Double = 2) {
        self.points = points
        self.source = source
        self.retrievedAt = retrievedAt
        self.maximumTimeExtrapolation = max(0, maximumTimeExtrapolation)
        self.neighbourCount = max(1, neighbourCount)
        self.weightingPower = weightingPower.isFinite ? max(0, weightingPower) : 2
    }

    /// Earliest and latest forecast hour over all points.
    public var timeRange: ClosedRange<Date>? {
        let ranges = points.compactMap(\.timeRange)
        guard let lo = ranges.map(\.lowerBound).min(), let hi = ranges.map(\.upperBound).max() else { return nil }
        return lo...hi
    }

    /// Box around all grid points.
    public var boundingBox: BoundingBox? { BoundingBox(containing: points.map(\.coordinate)) }

    /// True when there is no usable data.
    public var isEmpty: Bool { points.allSatisfy { $0.hours.allSatisfy { $0.levels.isEmpty } } }

    // MARK: - WindProvider

    /// Interpolated wind (true) at a position, altitude (ft AMSL) and time; nil outside the
    /// forecast time range (plus `maximumTimeExtrapolation`) or without data.
    public func wind(at coordinate: Coordinate, altitudeFt: Double, time: Date) -> Wind? {
        sample(at: coordinate, altitudeFt: altitudeFt, time: time)?.wind
    }

    /// Interpolated temperature, °C.
    public func temperatureC(at coordinate: Coordinate, altitudeFt: Double, time: Date) -> Double? {
        sample(at: coordinate, altitudeFt: altitudeFt, time: time)?.temperatureC
    }

    /// Interpolated wind and temperature as a SkyCore `WindLevel`.
    public func windLevel(at coordinate: Coordinate, altitudeFt: Double, time: Date) -> WindLevel? {
        guard let s = sample(at: coordinate, altitudeFt: altitudeFt, time: time) else { return nil }
        return WindLevel(altitudeFt: altitudeFt, wind: s.wind, temperatureC: s.temperatureC)
    }

    /// Interpolated profile at the given altitudes (ft AMSL).
    public func profile(at coordinate: Coordinate, time: Date,
                        altitudesFt: [Double] = WindsAloftTable.defaultAltitudesFt) -> [WindLevel] {
        altitudesFt.compactMap { windLevel(at: coordinate, altitudeFt: $0, time: time) }
    }

    /// Estimated freezing level (0 °C) at a position and time; nil without temperature data.
    public func freezingLevel(at coordinate: Coordinate, time: Date) -> WindsAloftFreezingLevel? {
        let neighbours = nearestPoints(to: coordinate)
        guard let range = altitudeRange(neighbours: neighbours, time: time) else { return nil }
        let lowest = range.lowerBound, highest = range.upperBound
        func temp(_ alt: Double) -> Double? {
            sample(neighbours: neighbours, coordinate: coordinate, altitudeFt: alt, time: time)?.temperatureC
        }
        guard let t0 = temp(lowest) else { return nil }

        // Scan in 100 ft steps (coarser for implausibly tall profiles, so the scan is bounded
        // to ~2000 samples whatever the data), then refine each crossing by bisection.
        let step = max(100.0, (highest - lowest) / 2000)
        var crossings: [Double] = []
        var firstDownward: Double?
        var prevAlt = lowest, prevT = t0
        var alt = lowest
        while alt < highest {
            alt = min(highest, alt + step)
            guard let t = temp(alt) else { continue }
            if (prevT > 0) != (t > 0) {
                var lo = prevAlt, hi = alt
                for _ in 0..<20 {
                    let mid = (lo + hi) / 2
                    guard let tm = temp(mid) else { break }
                    if (tm > 0) == (prevT > 0) { lo = mid } else { hi = mid }
                }
                let crossing = (lo + hi) / 2
                crossings.append(crossing)
                if prevT > 0, firstDownward == nil { firstDownward = crossing }
            }
            prevAlt = alt
            prevT = t
        }
        if t0 <= 0 {
            return WindsAloftFreezingLevel(kind: .belowLowestLevel, altitudeFt: nil, crossingsFt: crossings,
                                           lowestLevelFt: lowest, highestLevelFt: highest)
        }
        if let f = firstDownward {
            return WindsAloftFreezingLevel(kind: .crossing, altitudeFt: f, crossingsFt: crossings,
                                           lowestLevelFt: lowest, highestLevelFt: highest)
        }
        return WindsAloftFreezingLevel(kind: .aboveHighestLevel, altitudeFt: nil, crossingsFt: crossings,
                                       lowestLevelFt: lowest, highestLevelFt: highest)
    }

    // MARK: - Interpolation internals

    /// Grid points ordered by distance, with distances in NM.
    func nearestPoints(to coordinate: Coordinate) -> [(point: WindsAloftGridPoint, distanceNM: Double)] {
        points.map { ($0, Geodesy.distanceNM(coordinate, $0.coordinate)) }.sorted { $0.1 < $1.1 }
    }

    func sample(at coordinate: Coordinate, altitudeFt: Double, time: Date) -> WindsAloftSample? {
        guard coordinate.isValid, altitudeFt.isFinite else { return nil }
        return sample(neighbours: nearestPoints(to: coordinate), coordinate: coordinate, altitudeFt: altitudeFt, time: time)
    }

    /// Inverse-distance-weighted sample using grid points already ordered by distance.
    func sample(neighbours: [(point: WindsAloftGridPoint, distanceNM: Double)], coordinate: Coordinate,
                altitudeFt: Double, time: Date) -> WindsAloftSample? {
        guard coordinate.isValid, altitudeFt.isFinite else { return nil }
        var used: [(sample: WindsAloftSample, distance: Double)] = []
        for (p, d) in neighbours {
            guard let s = p.sample(altitudeFt: altitudeFt, time: time, maximumExtrapolation: maximumTimeExtrapolation)
            else { continue }
            // Practically on a grid point: use it as is.
            if used.isEmpty && d < 0.05 { return s }
            used.append((s, d))
            if used.count >= neighbourCount { break }
        }
        guard !used.isEmpty else { return nil }
        var wSum = 0.0, east = 0.0, north = 0.0, tSum = 0.0, tWeight = 0.0
        for (s, d) in used {
            let w = 1 / pow(max(d, 0.05), weightingPower)
            wSum += w
            east += w * s.east
            north += w * s.north
            if let t = s.temperatureC { tSum += w * t; tWeight += w }
        }
        guard wSum > 0 else { return nil }
        return WindsAloftSample(east: east / wSum, north: north / wSum, temperatureC: tWeight > 0 ? tSum / tWeight : nil)
    }

    /// Altitude span of the levels at the nearest grid point with data, for the hour nearest `time`.
    func altitudeRange(neighbours: [(point: WindsAloftGridPoint, distanceNM: Double)], time: Date) -> ClosedRange<Double>? {
        for (p, _) in neighbours {
            let alts = p.nearestHour(to: time)?.levels.map(\.altitudeFt).filter(\.isFinite) ?? []
            if let lo = alts.min(), let hi = alts.max(), lo < hi {
                return lo...hi
            }
        }
        return nil
    }
}
