import Foundation
import SkyCore

/// Detects block-off, take-off, landing, touch-and-go and block-on from GPS fixes with
/// ground-speed thresholds and time hysteresis. Value type: feed every fix to `update(fix:)`.
///
/// Phases: `onGround` (stationary) → `taxiing` (> 3 kt) → `takeoffRoll` (≥ 30 kt) →
/// `airborne` (GS ≥ 50 kt for ≥ 5 s, or 150 ft above the runway) → `landingRoll`
/// (GS < 35 kt for ≥ 10 s) → `taxiing` (< 15 kt) → `onGround` (stopped > 60 s = block-on).
///
/// Event times are back-dated to the start of the confirming condition (e.g. the take-off
/// time is when GS first exceeded 50 kt, the landing time when it first fell below 35 kt).
/// A landing roll that accelerates back into the air without slowing to taxi speed is a
/// touch-and-go: it produces a `landing` event at touchdown and a `touchAndGo` event when
/// airborne again. A touch-and-go flown so fast that the GS never drops below the landing
/// threshold cannot be distinguished from a low pass with GS alone and is not detected.
/// If the first fix is already fast (app started in flight) the detector starts `airborne`
/// without a take-off event.
///
/// GS < 35 kt is not proof of being on the ground: a slow aircraft (microlight, motor glider)
/// flying into a strong headwind can be that slow aloft. With an optional `elevationProvider`
/// a landing is only confirmed while the GPS altitude is within `landingMaximumHeightAGLFt` of
/// the terrain; without one (or without GPS altitude) the ground-speed rule alone applies.
public struct FlightPhaseDetector: Sendable {
    public enum Phase: String, Codable, CaseIterable, Sendable {
        case onGround, taxiing, takeoffRoll, airborne, landingRoll

        public var title: String {
            switch self {
            case .onGround: "On ground"
            case .taxiing: "Taxiing"
            case .takeoffRoll: "Take-off roll"
            case .airborne: "Airborne"
            case .landingRoll: "Landing roll"
            }
        }
    }

    /// A detected event.
    public struct Event: Codable, Hashable, Sendable, Identifiable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case blockOff, takeoff, landing, touchAndGo, blockOn

            public var title: String {
                switch self {
                case .blockOff: "Off block"
                case .takeoff: "Take-off"
                case .landing: "Landing"
                case .touchAndGo: "Touch-and-go"
                case .blockOn: "On block"
                }
            }
        }

        public var kind: Kind
        public var time: Date
        public var coordinate: Coordinate
        public var altitudeFt: Double?

        public init(kind: Kind, time: Date, coordinate: Coordinate, altitudeFt: Double? = nil) {
            self.kind = kind
            self.time = time
            self.coordinate = coordinate
            self.altitudeFt = altitudeFt
        }

        public var id: String { "\(kind.rawValue)-\(time.timeIntervalSince1970)" }
    }

    /// Thresholds. Codable; decoding is lenient.
    public struct Configuration: Codable, Hashable, Sendable {
        /// Movement threshold for block-off / stopped, kt.
        public var movementSpeedKt: Double = 3
        /// Movement must persist this long before block-off (GPS jitter filter).
        public var movementConfirmSeconds: Double = 2
        public var takeoffRollSpeedKt: Double = 30
        public var airborneSpeedKt: Double = 50
        public var airborneConfirmSeconds: Double = 5
        /// Alternative take-off criterion: altitude above the runway altitude.
        public var airborneAltitudeGainFt: Double = 150
        public var landedSpeedKt: Double = 35
        public var landedConfirmSeconds: Double = 10
        /// Below this the landing roll is over (taxiing).
        public var landingRollEndSpeedKt: Double = 15
        /// Stopped this long after a landing → block-on.
        public var blockOnStoppedSeconds: Double = 60
        /// With an elevation provider: a landing needs the GPS altitude within this height of the
        /// terrain. Generous on purpose (GPS altitude and terrain models are each ±50–100 ft).
        public var landingMaximumHeightAGLFt: Double = 300

        public init() {}

        public init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Configuration()
            movementSpeedKt = c.navValue(.movementSpeedKt, default: d.movementSpeedKt)
            movementConfirmSeconds = c.navValue(.movementConfirmSeconds, default: d.movementConfirmSeconds)
            takeoffRollSpeedKt = c.navValue(.takeoffRollSpeedKt, default: d.takeoffRollSpeedKt)
            airborneSpeedKt = c.navValue(.airborneSpeedKt, default: d.airborneSpeedKt)
            airborneConfirmSeconds = c.navValue(.airborneConfirmSeconds, default: d.airborneConfirmSeconds)
            airborneAltitudeGainFt = c.navValue(.airborneAltitudeGainFt, default: d.airborneAltitudeGainFt)
            landedSpeedKt = c.navValue(.landedSpeedKt, default: d.landedSpeedKt)
            landedConfirmSeconds = c.navValue(.landedConfirmSeconds, default: d.landedConfirmSeconds)
            landingRollEndSpeedKt = c.navValue(.landingRollEndSpeedKt, default: d.landingRollEndSpeedKt)
            blockOnStoppedSeconds = c.navValue(.blockOnStoppedSeconds, default: d.blockOnStoppedSeconds)
            landingMaximumHeightAGLFt = c.navValue(.landingMaximumHeightAGLFt, default: d.landingMaximumHeightAGLFt)
        }
    }

    struct Mark: Hashable, Sendable {
        var time: Date
        var coordinate: Coordinate
        var altitudeFt: Double?
    }

    public var configuration: Configuration
    /// Optional terrain used to reject "landings" detected high above the ground (see above).
    public var elevationProvider: (any ElevationProvider)?
    public private(set) var phase: Phase = .onGround
    /// All events so far, in order.
    public private(set) var events: [Event] = []
    /// The detector started with the aircraft already flying.
    public private(set) var startedAirborne = false
    public private(set) var lastFix: PositionFix?
    /// Ground speed used for the last decision (reported or derived from positions).
    public private(set) var lastGroundSpeedKt: Double?

    private var isFirstFix = true
    private var movingSince: Mark?
    private var stoppedSince: Mark?
    private var fastSince: Mark?
    private var slowSince: Mark?
    private var rollStart: Mark?
    private var groundAltitudeFt: Double?
    private var hasBlockedOff = false
    private var hasLanded = false

    public init(configuration: Configuration = .init(), elevationProvider: (any ElevationProvider)? = nil) {
        self.configuration = configuration
        self.elevationProvider = elevationProvider
    }

    /// True between take-off and landing.
    public var isAirborne: Bool { phase == .airborne }

    /// Forgets everything (configuration and elevation provider are kept).
    public mutating func reset() {
        self = FlightPhaseDetector(configuration: configuration, elevationProvider: elevationProvider)
    }

    /// False only when terrain and GPS altitude show the aircraft well above the ground.
    func isNearGround(_ m: Mark) -> Bool {
        guard let provider = elevationProvider, let altitude = m.altitudeFt,
              let terrain = NavMath.finite(provider.elevationFt(at: m.coordinate)) else { return true }
        return altitude - terrain <= max(0, configuration.landingMaximumHeightAGLFt)
    }

    /// Clears the event list (e.g. after a logbook entry was saved) but keeps the phase.
    public mutating func clearEvents() { events.removeAll() }

    /// Feeds one fix and returns the events it produced. Fixes older than the previous one,
    /// or with an invalid position, are ignored.
    @discardableResult
    public mutating func update(fix: PositionFix) -> [Event] {
        guard fix.coordinate.isValid else { return [] }
        var gs = NavMath.finite(fix.groundSpeedKt).map { max(0, $0) }
        if let last = lastFix {
            let dt = fix.timestamp.timeIntervalSince(last.timestamp)
            guard dt >= 0 else { return [] }
            if gs == nil, dt > 0 { gs = Geodesy.distanceNM(last.coordinate, fix.coordinate) / dt * 3600 }
        }
        lastFix = fix
        guard let speed = gs else { return [] }
        lastGroundSpeedKt = speed
        let mark = Mark(time: fix.timestamp, coordinate: fix.coordinate, altitudeFt: NavMath.finite(fix.altitudeFt))
        let c = configuration

        if isFirstFix {
            isFirstFix = false
            if speed >= c.airborneSpeedKt {
                phase = .airborne
                startedAirborne = true
                hasBlockedOff = true
                return []
            }
        }

        var produced: [Event] = []
        func emit(_ kind: Event.Kind, _ m: Mark) {
            let e = Event(kind: kind, time: m.time, coordinate: m.coordinate, altitudeFt: m.altitudeFt)
            produced.append(e)
            events.append(e)
        }
        func elapsed(_ since: Mark) -> Double { mark.time.timeIntervalSince(since.time) }

        var iterations = 0
        var transitioned = true
        while transitioned && iterations < 5 {
            iterations += 1
            transitioned = false
            switch phase {
            case .onGround:
                if let alt = mark.altitudeFt { groundAltitudeFt = alt }
                if speed > c.movementSpeedKt {
                    let since = movingSince ?? mark
                    movingSince = since
                    if elapsed(since) >= c.movementConfirmSeconds || speed >= c.takeoffRollSpeedKt {
                        if !hasBlockedOff {
                            hasBlockedOff = true
                            hasLanded = false
                            emit(.blockOff, since)
                        }
                        movingSince = nil
                        stoppedSince = nil
                        phase = .taxiing
                        transitioned = true
                    }
                } else {
                    movingSince = nil
                }
            case .taxiing:
                if speed >= c.takeoffRollSpeedKt {
                    rollStart = mark
                    fastSince = nil
                    stoppedSince = nil
                    if groundAltitudeFt == nil { groundAltitudeFt = mark.altitudeFt }
                    phase = .takeoffRoll
                    transitioned = true
                } else if speed <= c.movementSpeedKt {
                    let since = stoppedSince ?? mark
                    stoppedSince = since
                    if let alt = mark.altitudeFt { groundAltitudeFt = alt }
                    if elapsed(since) >= c.blockOnStoppedSeconds {
                        if hasLanded {
                            emit(.blockOn, since)
                            hasBlockedOff = false
                            hasLanded = false
                        }
                        stoppedSince = nil
                        phase = .onGround
                    }
                } else {
                    stoppedSince = nil
                    if let alt = mark.altitudeFt { groundAltitudeFt = alt }
                }
            case .takeoffRoll, .landingRoll:
                let wasLanding = phase == .landingRoll
                if speed >= c.airborneSpeedKt {
                    fastSince = fastSince ?? mark
                } else {
                    fastSince = nil
                }
                let gain = (mark.altitudeFt ?? -.infinity) - (groundAltitudeFt ?? .infinity)
                let fastEnough = fastSince.map { elapsed($0) >= c.airborneConfirmSeconds } ?? false
                if fastEnough || gain > c.airborneAltitudeGainFt {
                    emit(wasLanding ? .touchAndGo : .takeoff, fastSince ?? mark)
                    fastSince = nil
                    slowSince = nil
                    phase = .airborne
                } else if wasLanding && speed < c.landingRollEndSpeedKt {
                    stoppedSince = nil
                    phase = .taxiing
                    transitioned = true
                } else if !wasLanding && speed < c.takeoffRollSpeedKt * 0.8 {
                    // Rejected take-off or a fast taxi.
                    fastSince = nil
                    phase = .taxiing
                    transitioned = true
                }
            case .airborne:
                if speed < c.landedSpeedKt, isNearGround(mark) {
                    let since = slowSince ?? mark
                    slowSince = since
                    if elapsed(since) >= c.landedConfirmSeconds {
                        emit(.landing, since)
                        hasLanded = true
                        hasBlockedOff = true
                        slowSince = nil
                        fastSince = nil
                        groundAltitudeFt = since.altitudeFt ?? mark.altitudeFt
                        phase = .landingRoll
                        transitioned = true
                    }
                } else {
                    slowSince = nil
                }
            }
        }
        return produced
    }
}
