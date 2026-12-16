import Foundation
import SkyCore

/// How a relative altitude was obtained (from most to least reliable).
public enum TrafficVerticalReference: String, Codable, CaseIterable, Sendable {
    /// Both pressure altitudes known (TCAS-style comparison).
    case pressure
    /// Both GPS altitudes known.
    case geometric
    /// Vertical separation measured and reported by the device (FLARM).
    case deviceReported
    /// One pressure and one GPS altitude, converted with the QNH (or ISA when no QNH is
    /// set) — can be off by a few hundred feet on a non-standard day.
    case estimated
    case unknown
}

/// Everything the UI and the alerting need about one target relative to ownship.
public struct TrafficSituation: Identifiable, Hashable, Sendable {
    public var target: TrafficTarget
    /// Target position dead-reckoned to `evaluatedAt`.
    public var coordinate: Coordinate
    /// Horizontal distance from ownship, NM.
    public var distanceNM: Double
    /// True bearing from ownship to the target, degrees.
    public var bearingTrue: Double
    /// Bearing relative to ownship track, −180…180 (positive = right). Nil when ownship
    /// track is unknown (stationary or too slow).
    public var relativeBearing: Double?
    /// 1…12 clock position relative to ownship track; nil when the track is unknown.
    public var clockPosition: Int?
    /// Target minus ownship, ft.
    public var relativeAltitudeFt: Double?
    public var verticalReference: TrafficVerticalReference
    public var verticalTrend: TrafficVerticalTrend
    public var closestApproach: TrafficClosestApproach
    /// Level from SkyControl's own CPA logic.
    public var computedAlertLevel: TrafficAlertLevel
    /// Final level (computed level raised to the device's level when device alerts are honoured).
    public var alertLevel: TrafficAlertLevel
    /// Seconds since the target's last update.
    public var age: TimeInterval
    public var evaluatedAt: Date

    public var id: TrafficTargetID { target.id }

    /// "+300 ft", "−500 ft", "±0 ft" (rounded to 100 ft); "—" when unknown.
    public var relativeAltitudeText: String {
        guard let ft = relativeAltitudeFt else { return "—" }
        let hundreds = TrafficMath.clampedInt(ft / 100, -9999, 9999) * 100
        if hundreds == 0 { return "±0 ft" }
        return hundreds > 0 ? "+\(hundreds) ft" : "−\(-hundreds) ft"
    }

    /// TCAS-style data tag: "+03↑" (hundreds of feet, sign, trend arrow); "" when unknown.
    public var dataTag: String {
        guard let ft = relativeAltitudeFt else { return "" }
        let hundreds = TrafficMath.clampedInt(ft / 100, -99, 99)
        let sign = hundreds >= 0 ? "+" : "−"
        return "\(sign)\(String(format: "%02d", abs(hundreds)))\(verticalTrend.symbol)"
    }

    /// "2 o'clock · 1.2 NM · +300 ft ↑".
    public var summaryText: String {
        var parts: [String] = []
        if let clock = clockPosition { parts.append("\(clock) o'clock") } else { parts.append(String(format: "%03.0f°", bearingTrue)) }
        parts.append(String(format: "%.1f NM", distanceNM))
        let trend = verticalTrend.symbol
        parts.append(trend.isEmpty ? relativeAltitudeText : "\(relativeAltitudeText) \(trend)")
        return parts.joined(separator: " · ")
    }

    /// Ordering for "most threatening first": alert level, then (for advisories and alerts)
    /// time to CPA, then distance with 1000 ft of vertical separation counted as 1 NM.
    public static func isMoreThreatening(_ a: TrafficSituation, than b: TrafficSituation) -> Bool {
        if a.alertLevel != b.alertLevel { return a.alertLevel > b.alertLevel }
        if a.alertLevel >= .advisory, a.closestApproach.timeToCPASeconds != b.closestApproach.timeToCPASeconds {
            return a.closestApproach.timeToCPASeconds < b.closestApproach.timeToCPASeconds
        }
        let ma = a.distanceNM + abs(a.relativeAltitudeFt ?? 0) / 1000
        let mb = b.distanceNM + abs(b.relativeAltitudeFt ?? 0) / 1000
        if ma != mb { return ma < mb }
        return a.id < b.id
    }
}

/// A bearingless target with its relative altitude and level.
public struct TrafficBearinglessSituation: Identifiable, Hashable, Sendable {
    public var target: TrafficBearinglessTarget
    public var relativeAltitudeFt: Double?
    public var alertLevel: TrafficAlertLevel
    public var age: TimeInterval
    public var id: TrafficTargetID { target.id }
}

/// The live traffic picture: merges updates from all receivers, expires stale targets,
/// filters the own aircraft and evaluates relative geometry and alert levels.
///
/// A value type: hold it in an `@Observable` model and mutate it from the feed.
///
/// ```swift
/// var feed = TrafficFeedDecoder()
/// var picture = TrafficPicture()
/// picture.apply(feed.ingestGDL90(datagram, receivedAt: .now))
/// let situations = picture.situations(at: .now)      // sorted, most threatening first
/// ```
public struct TrafficPicture: Hashable, Sendable {
    public struct Configuration: Hashable, Codable, Sendable {
        /// ADS-B / TIS-B / ADS-R targets not updated for this long are dropped, s.
        public var adsbExpirySeconds: TimeInterval = 20
        /// FLARM (and Mode-S via FLARM) targets not updated for this long are dropped, s.
        public var flarmExpirySeconds: TimeInterval = 10
        /// A target within this distance **and** `ownshipEchoVerticalFt` of ownship is taken
        /// to be the own transponder seen by the receiver (or rebroadcast) and ignored.
        public var ownshipEchoHorizontalNM: Double = 0.05
        public var ownshipEchoVerticalFt: Double = 100
        /// Use `.ownshipFix` events from the feed as ownship. Set false when the app feeds a
        /// fused ownship itself through `updateOwnship`.
        public var acceptsOwnshipFromFeed = true
        /// Ignore targets further than this, NM (nil = no limit).
        public var maximumRangeNM: Double?
        /// Ignore targets with a larger vertical separation, ft (nil = no limit).
        public var maximumRelativeAltitudeFt: Double?
        /// QNH used when a pressure altitude must be compared with a GPS altitude, hPa
        /// (nil = ISA 1013.25, which errs by ~27 ft per hPa of difference).
        public var qnhHPa: Double?
        public var thresholds = TrafficAlertThresholds()
        /// Raise the computed level to the device's own alarm level (FLARM alarm, GDL 90
        /// traffic-alert flag).
        public var honoursDeviceAlerts = true
        /// Never alert for targets reported on the ground, ground vehicles or obstacles.
        public var ignoresGroundTargetsForAlerts = true
        /// Below this ownship ground speed the GPS track is not trusted for clock positions, kt.
        public var minimumTrackSpeedKt: Double = 5
        /// Longest dead-reckoning applied to positions when evaluating, s.
        public var maximumExtrapolationSeconds: TimeInterval = 10
        /// Climb/descent threshold for the vertical trend arrow, ft/min.
        public var verticalTrendThresholdFpm: Double = 300

        public init() {}
    }

    public var configuration: Configuration
    public private(set) var ownship: TrafficOwnship?
    public private(set) var targets: [TrafficTargetID: TrafficTarget] = [:]
    public private(set) var bearinglessTargets: [TrafficTargetID: TrafficBearinglessTarget] = [:]
    /// Latest FLARM status sentence and when it arrived.
    public private(set) var flarmStatus: FLARMStatus?
    public private(set) var flarmStatusReceivedAt: Date?
    /// Number of updates dropped as own-transponder echoes (diagnostics).
    public private(set) var ownshipEchoCount = 0
    /// FLARM reports dropped because no ownship position was known yet (diagnostics).
    public private(set) var unplacedFLARMReportCount = 0

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    /// Number of positioned targets currently stored (stale ones included until expired).
    public var count: Int { targets.count }

    // MARK: - Ownship

    /// Sets the ownship. An unknown address keeps the previously known one.
    public mutating func updateOwnship(_ newOwnship: TrafficOwnship) {
        var o = newOwnship
        if o.address == nil { o.address = ownship?.address }
        ownship = o
        if let address = o.address {
            for (id, _) in targets where Self.isAddressMatch(id, address) { targets[id] = nil }
        }
    }

    /// Sets the ownship from a position fix.
    public mutating func updateOwnship(_ fix: PositionFix, address: UInt32? = nil) {
        updateOwnship(TrafficOwnship(fix: fix, address: address))
    }

    /// Sets the own ICAO address used to discard own-transponder echoes.
    public mutating func setOwnshipAddress(_ address: UInt32?) {
        ownship?.address = address.map { $0 & 0xFF_FFFF }
        if let address {
            for (id, _) in targets where Self.isAddressMatch(id, address) { targets[id] = nil }
        }
    }

    // MARK: - Updates

    /// Inserts or merges a target. Returns false when it was discarded as ownship.
    @discardableResult
    public mutating func upsert(_ target: TrafficTarget) -> Bool {
        if let own = ownship, isOwnshipEcho(target, ownship: own) {
            targets[target.id] = nil
            ownshipEchoCount += 1
            return false
        }
        if var existing = targets[target.id] {
            existing.merge(with: target)
            targets[target.id] = existing
        } else {
            targets[target.id] = target
        }
        bearinglessTargets[target.id] = nil
        return true
    }

    /// Inserts or replaces a bearingless target (ignored when it carries the own address).
    public mutating func upsert(_ target: TrafficBearinglessTarget) {
        if let address = ownship?.address, Self.isAddressMatch(target.id, address) {
            ownshipEchoCount += 1
            return
        }
        bearinglessTargets[target.id] = target
    }

    /// Applies a GDL 90 traffic report.
    public mutating func apply(_ report: GDL90TargetReport, receivedAt: Date,
                               magneticModel: any MagneticModel = MagneticVariation.defaultModel) {
        if report.hasValidPosition {
            upsert(report.trafficTarget(receivedAt: receivedAt, magneticModel: magneticModel))
        } else {
            upsert(report.bearinglessTarget(receivedAt: receivedAt))
        }
    }

    /// Applies a FLARM PFLAA report, placing it relative to the current ownship.
    public mutating func apply(_ report: FLARMTrafficReport, receivedAt: Date) {
        if let bearingless = report.bearinglessTarget(receivedAt: receivedAt) {
            upsert(bearingless)
            return
        }
        guard let own = ownship else {
            unplacedFLARMReportCount += 1
            return
        }
        if let target = report.trafficTarget(ownship: own, receivedAt: receivedAt) { upsert(target) }
    }

    /// Applies a FLARM PFLAU status: stored, and its alarm is attached to the matching target.
    public mutating func apply(_ status: FLARMStatus, receivedAt: Date) {
        flarmStatus = status
        flarmStatusReceivedAt = receivedAt
        guard let address = status.targetID else { return }
        var level = status.alarmLevel.trafficAlertLevel
        if level == .none, status.alarmType == .trafficAdvisory { level = .advisory }
        guard level > .none else { return }
        for (id, var target) in targets where id.address == address {
            target.deviceAlertLevel = max(target.deviceAlertLevel, level)
            targets[id] = target
        }
    }

    /// Applies one decoded feed event.
    public mutating func apply(_ event: TrafficFeedEvent) {
        switch event {
        case .ownshipFix(let fix, let address):
            if configuration.acceptsOwnshipFromFeed {
                updateOwnship(TrafficOwnship(fix: fix, address: address))
            } else if let address {
                setOwnshipAddress(address)
            }
        case .traffic(let target): upsert(target)
        case .bearinglessTraffic(let target): upsert(target)
        case .flarmTraffic(let report, let receivedAt): apply(report, receivedAt: receivedAt)
        case .flarmStatus(let status, let receivedAt): apply(status, receivedAt: receivedAt)
        case .attitude, .gdl90Heartbeat, .deviceIdentified, .heightAboveTerrain: break
        }
    }

    /// Applies decoded feed events in order.
    public mutating func apply(_ events: [TrafficFeedEvent]) {
        for event in events { apply(event) }
    }

    /// Removes targets whose last update is older than their source's expiry. Returns the
    /// removed IDs.
    @discardableResult
    public mutating func removeExpired(at now: Date) -> [TrafficTargetID] {
        var removed: [TrafficTargetID] = []
        for (id, target) in targets where isExpired(source: target.source, lastUpdate: target.lastUpdate, now: now) {
            targets[id] = nil
            removed.append(id)
        }
        for (id, target) in bearinglessTargets where isExpired(source: target.source, lastUpdate: target.lastUpdate, now: now) {
            bearinglessTargets[id] = nil
            removed.append(id)
        }
        return removed.sorted()
    }

    /// Removes one target (e.g. the pilot dismissed it).
    public mutating func remove(_ id: TrafficTargetID) {
        targets[id] = nil
        bearinglessTargets[id] = nil
    }

    /// Removes every target (ownship and configuration are kept).
    public mutating func removeAllTargets() {
        targets.removeAll()
        bearinglessTargets.removeAll()
        flarmStatus = nil
        flarmStatusReceivedAt = nil
    }

    // MARK: - Evaluation

    /// Expiry period for a source, seconds.
    public func expirySeconds(for source: TrafficSource) -> TimeInterval {
        switch source {
        case .flarm, .modeS: configuration.flarmExpirySeconds
        case .adsb, .tisb, .adsr, .unknown: configuration.adsbExpirySeconds
        }
    }

    /// True when `target` is the own aircraft: same ICAO address, or within the echo
    /// distance and height of ownship. A target without a determinable relative altitude
    /// is only filtered by address (never by position) so a real close target is not hidden.
    public func isOwnshipEcho(_ target: TrafficTarget, ownship own: TrafficOwnship) -> Bool {
        if let address = own.address, Self.isAddressMatch(target.id, address) { return true }
        let distance = Geodesy.distanceNM(own.coordinate, target.coordinate)
        guard distance <= configuration.ownshipEchoHorizontalNM else { return false }
        let (relative, _) = Self.relativeAltitude(target: target, ownship: own, qnhHPa: configuration.qnhHPa)
        guard let relative else { return false }
        return abs(relative) <= configuration.ownshipEchoVerticalFt
    }

    /// The evaluated situation of one target, or nil without ownship, when expired,
    /// filtered as ownship or outside the configured range/altitude band.
    public func situation(for id: TrafficTargetID, at now: Date) -> TrafficSituation? {
        guard let own = ownship, let target = targets[id] else { return nil }
        return evaluate(target, ownship: own, at: now)
    }

    /// All current situations, most threatening first.
    public func situations(at now: Date) -> [TrafficSituation] {
        guard let own = ownship else { return [] }
        return targets.values.compactMap { evaluate($0, ownship: own, at: now) }
            .sorted(by: TrafficSituation.isMoreThreatening)
    }

    /// Bearingless targets that have not expired, most urgent / closest first.
    public func bearinglessSituations(at now: Date) -> [TrafficBearinglessSituation] {
        bearinglessTargets.values.compactMap { target -> TrafficBearinglessSituation? in
            guard !isExpired(source: target.source, lastUpdate: target.lastUpdate, now: now) else { return nil }
            var relative = target.reportedRelativeAltitudeFt
            if relative == nil, let pa = target.pressureAltitudeFt, let ownPA = ownship?.pressureAltitudeFt {
                relative = pa - ownPA
            }
            if let limit = configuration.maximumRelativeAltitudeFt, let r = relative, abs(r) > limit { return nil }
            var level = TrafficAlertLevel.none
            let t = configuration.thresholds
            let verticalOK = relative.map { abs($0) <= t.proximateVerticalFt } ?? t.treatsUnknownAltitudeAsConflicting
            if let d = target.estimatedDistanceNM, d <= t.proximateHorizontalNM, verticalOK { level = .proximate }
            if configuration.honoursDeviceAlerts { level = max(level, target.deviceAlertLevel) }
            return TrafficBearinglessSituation(target: target, relativeAltitudeFt: relative, alertLevel: level,
                                               age: max(0, now.timeIntervalSince(target.lastUpdate)))
        }
        .sorted {
            if $0.alertLevel != $1.alertLevel { return $0.alertLevel > $1.alertLevel }
            let a = $0.target.estimatedDistanceNM ?? .infinity, b = $1.target.estimatedDistanceNM ?? .infinity
            return a != b ? a < b : $0.id < $1.id
        }
    }

    /// Highest level among all current situations (positioned and bearingless).
    public func highestAlertLevel(at now: Date) -> TrafficAlertLevel {
        let positioned = situations(at: now).first?.alertLevel ?? .none
        let bearingless = bearinglessSituations(at: now).first?.alertLevel ?? .none
        return max(positioned, bearingless)
    }

    /// Relative altitude (target − ownship) and how it was obtained.
    public static func relativeAltitude(target: TrafficTarget, ownship: TrafficOwnship,
                                        qnhHPa: Double? = nil) -> (feet: Double?, reference: TrafficVerticalReference) {
        if let t = target.pressureAltitudeFt, let o = ownship.pressureAltitudeFt { return (t - o, .pressure) }
        if let t = target.geometricAltitudeFt, let o = ownship.geometricAltitudeFt { return (t - o, .geometric) }
        if let r = target.reportedRelativeAltitudeFt { return (r, .deviceReported) }
        let qnh = qnhHPa ?? Atmosphere.seaLevelPressureHPa
        if let t = target.pressureAltitudeFt, let o = ownship.geometricAltitudeFt {
            return (Atmosphere.altitudeFt(pressureAltitudeFt: t, qnhHPa: qnh) - o, .estimated)
        }
        if let t = target.geometricAltitudeFt, let o = ownship.pressureAltitudeFt {
            return (t - Atmosphere.altitudeFt(pressureAltitudeFt: o, qnhHPa: qnh), .estimated)
        }
        return (nil, .unknown)
    }

    // MARK: - Internals

    private func isExpired(source: TrafficSource, lastUpdate: Date, now: Date) -> Bool {
        now.timeIntervalSince(lastUpdate) > expirySeconds(for: source)
    }

    private static func isAddressMatch(_ id: TrafficTargetID, _ address: UInt32) -> Bool {
        (id.kind == .icao || id.kind == .adsbSelfAssigned) && id.address == (address & 0xFF_FFFF)
    }

    private func evaluate(_ target: TrafficTarget, ownship own: TrafficOwnship, at now: Date) -> TrafficSituation? {
        guard !isExpired(source: target.source, lastUpdate: target.lastUpdate, now: now),
              !isOwnshipEcho(target, ownship: own) else { return nil }
        let cfg = configuration
        let ownNow = own.predictedCoordinate(at: now, maximumSeconds: cfg.maximumExtrapolationSeconds)
        let targetNow = target.predictedCoordinate(at: now, maximumSeconds: cfg.maximumExtrapolationSeconds)
        let distance = Geodesy.distanceNM(ownNow, targetNow)
        if let range = cfg.maximumRangeNM, distance > range { return nil }
        var (relative, reference) = Self.relativeAltitude(target: target, ownship: own, qnhHPa: cfg.qnhHPa)
        if let r = relative {
            // Bring both altitudes to `now` with their vertical speeds (bounded extrapolation).
            let dtTarget = min(max(0, now.timeIntervalSince(target.lastUpdate)), cfg.maximumExtrapolationSeconds)
            let dtOwn = min(max(0, now.timeIntervalSince(own.timestamp)), cfg.maximumExtrapolationSeconds)
            relative = r + (target.verticalSpeedFpm ?? 0) * dtTarget / 60 - (own.verticalSpeedFpm ?? 0) * dtOwn / 60
        }
        if let limit = cfg.maximumRelativeAltitudeFt, let r = relative, abs(r) > limit { return nil }
        if relative == nil { reference = .unknown }

        let bearing = Geodesy.initialBearing(ownNow, targetNow)
        var relativeBearing: Double?
        if let track = own.trackTrue, (own.groundSpeedKt ?? .infinity) >= cfg.minimumTrackSpeedKt {
            relativeBearing = Geodesy.angleDifference(track, bearing)
        }
        let cpa = TrafficCPACalculator.closestApproach(ownship: own, target: target, relativeAltitudeFt: relative, at: now,
                                                       maximumExtrapolationSeconds: cfg.maximumExtrapolationSeconds)
        var computed = cfg.thresholds.level(for: cpa, currentRelativeAltitudeFt: relative)
        let isGround = target.isAirborne == false || target.category.isGroundObject
        if cfg.ignoresGroundTargetsForAlerts, isGround { computed = .none }
        var final = computed
        if cfg.honoursDeviceAlerts, !(cfg.ignoresGroundTargetsForAlerts && isGround) {
            final = max(final, target.deviceAlertLevel)
        }
        return TrafficSituation(target: target, coordinate: targetNow, distanceNM: distance, bearingTrue: bearing,
                                relativeBearing: relativeBearing,
                                clockPosition: relativeBearing.map(TrafficMath.clockPosition(relativeBearing:)),
                                relativeAltitudeFt: relative, verticalReference: reference,
                                verticalTrend: TrafficVerticalTrend(verticalSpeedFpm: target.verticalSpeedFpm,
                                                                    thresholdFpm: cfg.verticalTrendThresholdFpm),
                                closestApproach: cpa, computedAlertLevel: computed, alertLevel: final,
                                age: target.age(at: now), evaluatedAt: now)
    }
}

// MARK: - GDL 90 → traffic model

public extension GDL90TargetReport {
    /// Identity of the reported target.
    var trafficTargetID: TrafficTargetID {
        let kind: TrafficAddressKind
        switch addressType {
        case .adsbICAO, .tisbICAO: kind = .icao
        case .adsbSelfAssigned: kind = .adsbSelfAssigned
        case .tisbTrackFile: kind = .tisbTrackFile
        case .surfaceVehicle: kind = .surfaceVehicle
        case .groundStationBeacon: kind = .groundStation
        case .reserved: kind = .unknown
        }
        return TrafficTargetID(kind: kind, address: address)
    }

    /// Reception path implied by the address type.
    var trafficSource: TrafficSource {
        switch addressType {
        case .adsbICAO, .adsbSelfAssigned, .surfaceVehicle, .groundStationBeacon: .adsb
        case .tisbICAO, .tisbTrackFile: .tisb
        case .reserved: .unknown
        }
    }

    /// Track or heading converted to degrees true (magnetic headings via `model`).
    func trackTrue(magneticModel: any MagneticModel = MagneticVariation.defaultModel, date: Date = Date()) -> Double? {
        guard let track = trackDegrees else { return nil }
        switch trackType {
        case .notValid: return nil
        case .trueTrack, .trueHeading: return track
        case .magneticHeading:
            return MagneticVariation.trueDirection(fromMagnetic: track, at: coordinate, date: date, model: magneticModel)
        }
    }

    /// Converts to a `TrafficTarget`. The GDL 90 traffic-alert flag maps to `.advisory`
    /// (the flag's exact trigger logic is device specific).
    func trafficTarget(receivedAt: Date, magneticModel: any MagneticModel = MagneticVariation.defaultModel) -> TrafficTarget {
        TrafficTarget(id: trafficTargetID, callsign: callsign, source: trafficSource, coordinate: coordinate,
                      pressureAltitudeFt: pressureAltitudeFt.map(Double.init),
                      trackTrue: trackTrue(magneticModel: magneticModel, date: receivedAt),
                      groundSpeedKt: horizontalVelocityKt.map(Double.init),
                      verticalSpeedFpm: verticalVelocityFpm.map(Double.init),
                      category: emitterCategory.trafficCategory, isAirborne: isAirborne,
                      deviceAlertLevel: trafficAlert ? .advisory : .none, emergency: emergencyCode,
                      navigationIntegrityCategory: nic, navigationAccuracyCategory: nacp,
                      isExtrapolated: isExtrapolated, lastUpdate: receivedAt)
    }

    /// Converts a report without position to a bearingless target.
    func bearinglessTarget(receivedAt: Date) -> TrafficBearinglessTarget {
        TrafficBearinglessTarget(id: trafficTargetID, callsign: callsign, source: trafficSource,
                                 pressureAltitudeFt: pressureAltitudeFt.map(Double.init),
                                 deviceAlertLevel: trafficAlert ? .advisory : .none, lastUpdate: receivedAt)
    }

    /// Builds a traffic report from a target (simulator / tests).
    init(target: TrafficTarget) {
        let type: AddressType
        switch (target.id.kind, target.source) {
        case (.icao, .tisb): type = .tisbICAO
        case (.icao, _): type = .adsbICAO
        case (.tisbTrackFile, _): type = .tisbTrackFile
        case (.surfaceVehicle, _): type = .surfaceVehicle
        case (.groundStation, _): type = .groundStationBeacon
        default: type = .adsbSelfAssigned
        }
        let altitude = target.pressureAltitudeFt ?? target.geometricAltitudeFt
        self.init(trafficAlert: target.deviceAlertLevel >= .advisory, addressType: type, address: target.id.address,
                  latitude: target.coordinate.latitude, longitude: target.coordinate.longitude,
                  pressureAltitudeFt: altitude.map { TrafficMath.clampedInt($0, -1000, 101_350) },
                  trackType: .trueTrack, isExtrapolated: target.isExtrapolated, isAirborne: target.isAirborne ?? true,
                  nic: target.navigationIntegrityCategory ?? 8, nacp: target.navigationAccuracyCategory ?? 9,
                  horizontalVelocityKt: target.groundSpeedKt.map { TrafficMath.clampedInt($0, 0, 4094) },
                  verticalVelocityFpm: target.verticalSpeedFpm.map { TrafficMath.clampedInt($0, -32_640, 32_640) },
                  trackDegrees: target.trackTrue, emitterCategory: GDL90EmitterCategory(trafficCategory: target.category),
                  callsign: target.callsign ?? "", emergencyCode: target.emergency)
    }
}
