import CoreLocation
import Foundation
import Observation
import SkyCore

/// Exponentially smoothed vertical speed from successive altitudes.
nonisolated struct VerticalSpeedEstimator: Sendable {
    /// Smoothing factor (0…1); higher reacts faster.
    var alpha: Double = 0.35
    /// Samples closer together than this are merged.
    var minimumInterval: TimeInterval = 0.5
    /// Gaps longer than this reset the estimate.
    var maximumInterval: TimeInterval = 10

    private var lastAltitudeFt: Double?
    private var lastTime: Date?
    private(set) var smoothedFpm: Double?

    init() {}

    /// Feeds an altitude sample and returns the current smoothed vertical speed, ft/min.
    mutating func update(altitudeFt: Double?, at time: Date) -> Double? {
        guard let altitudeFt else { return smoothedFpm }
        guard let previousAltitude = lastAltitudeFt, let previousTime = lastTime else {
            lastAltitudeFt = altitudeFt
            lastTime = time
            return smoothedFpm
        }
        let dt = time.timeIntervalSince(previousTime)
        if dt < 0 || dt > maximumInterval {
            lastAltitudeFt = altitudeFt
            lastTime = time
            smoothedFpm = nil
            return nil
        }
        // Too close to the reference sample: keep the reference, report the current estimate.
        guard dt >= minimumInterval else { return smoothedFpm }
        let raw = (altitudeFt - previousAltitude) / dt * 60
        if let previous = smoothedFpm {
            smoothedFpm = previous + alpha * (raw - previous)
        } else {
            smoothedFpm = raw
        }
        lastAltitudeFt = altitudeFt
        lastTime = time
        return smoothedFpm
    }

    /// Forgets all samples.
    mutating func reset() {
        lastAltitudeFt = nil
        lastTime = nil
        smoothedFpm = nil
    }
}

/// Position source for the whole app: the device GPS via `CLLocationUpdate.liveUpdates`
/// (airborne configuration) plus fixes injected from external receivers (GDL90 ownship,
/// NMEA) or the simulator.
///
/// * `start()` / `stop()` run the live updates inside a `CLServiceSession` (when-in-use).
/// * `beginFlightSession()` / `endFlightSession()` hold a `CLBackgroundActivitySession`
///   so navigation continues with the screen locked.
/// * `latestFix` is observable; `fixes()` returns an `AsyncStream` for consumers that
///   need every fix (navigation engine, track recorder, alerts).
@Observable
final class LocationService {
    /// Authorization state, combining `CLLocationManager.authorizationStatus` and the
    /// diagnostics carried by live updates.
    nonisolated enum Authorization: Equatable, Sendable {
        case notDetermined
        case requestInProgress
        case authorizedWhenInUse
        case authorizedAlways
        case denied
        case deniedGlobally
        case restricted
        /// Authorized, but the app is not in use in a way that allows updates (e.g. a
        /// when-in-use app in the background without a background activity session).
        case insufficientlyInUse

        var isAuthorized: Bool { self == .authorizedWhenInUse || self == .authorizedAlways }
    }

    /// Fix stream status.
    nonisolated enum Status: Equatable, Sendable {
        case stopped
        case waitingForFix
        case tracking
        case stationary
        case accuracyLimited
        case unavailable
    }

    /// The fix the app navigates with (external when preferred and fresh, else internal).
    private(set) var latestFix: PositionFix?
    /// Latest fix from the device's own GPS.
    private(set) var latestInternalFix: PositionFix?
    /// Latest fix injected from an external receiver or the simulator.
    private(set) var latestExternalFix: PositionFix?
    private(set) var authorization: Authorization = .notDetermined
    private(set) var status: Status = .stopped
    private(set) var isRunning = false
    /// True while a background activity session keeps updates alive in the background.
    private(set) var isFlightSessionActive = false

    /// Prefer external fixes while they are fresh (`AppSettings.devices.preferExternalGPS`).
    var preferExternal = true
    /// External fixes older than this are ignored, seconds.
    var externalFixTimeout: TimeInterval = 5

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var updatesTask: Task<Void, Never>?
    @ObservationIgnored private var serviceSession: CLServiceSession?
    @ObservationIgnored private var backgroundSession: CLBackgroundActivitySession?
    @ObservationIgnored private var continuations: [UUID: AsyncStream<PositionFix>.Continuation] = [:]
    @ObservationIgnored private var internalVS = VerticalSpeedEstimator()
    @ObservationIgnored private var externalVS = VerticalSpeedEstimator()

    init() {
        refreshAuthorization()
    }

    // MARK: Lifecycle

    /// Starts live location updates (prompts for when-in-use authorization if needed).
    func start() {
        guard !isRunning else { return }
        isRunning = true
        status = .waitingForFix
        serviceSession = CLServiceSession(authorization: .whenInUse)
        refreshAuthorization()
        updatesTask = Task { [weak self] in
            do {
                let updates = CLLocationUpdate.liveUpdates(.airborne)
                for try await update in updates {
                    guard let self else { return }
                    if Task.isCancelled { return }
                    self.process(update)
                }
            } catch {
                self?.status = .unavailable
            }
        }
    }

    /// Stops live updates and ends any background session.
    func stop() {
        updatesTask?.cancel()
        updatesTask = nil
        serviceSession?.invalidate()
        serviceSession = nil
        endFlightSession()
        isRunning = false
        status = .stopped
        internalVS.reset()
    }

    /// Keeps location updates running in the background for the duration of a flight.
    func beginFlightSession() {
        if !isRunning { start() }
        guard backgroundSession == nil else { return }
        backgroundSession = CLBackgroundActivitySession()
        isFlightSessionActive = true
    }

    /// Ends the background session started by `beginFlightSession()`.
    func endFlightSession() {
        backgroundSession?.invalidate()
        backgroundSession = nil
        isFlightSessionActive = false
    }

    /// Re-reads the authorization status from Core Location.
    func refreshAuthorization() {
        switch manager.authorizationStatus {
        case .notDetermined: authorization = .notDetermined
        case .restricted: authorization = .restricted
        case .denied: authorization = .denied
        case .authorizedAlways: authorization = .authorizedAlways
        case .authorizedWhenInUse: authorization = .authorizedWhenInUse
        @unknown default: authorization = .notDetermined
        }
    }

    // MARK: Streams

    /// A stream of every published fix. The latest fix (if any) is delivered first.
    /// The stream ends when the consumer's task is cancelled.
    func fixes() -> AsyncStream<PositionFix> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<PositionFix>.makeStream(bufferingPolicy: .bufferingNewest(8))
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in
                self?.continuations[id] = nil
            }
        }
        if let latestFix { continuation.yield(latestFix) }
        return stream
    }

    // MARK: External fixes

    /// Injects a fix from an external GPS (GDL90 ownship report, NMEA) or the simulator.
    /// Vertical speed is derived when the fix carries none.
    func ingestExternal(_ fix: PositionFix) {
        var fix = fix
        let altitude = fix.altitudeFt ?? fix.pressureAltitudeFt
        let derived = externalVS.update(altitudeFt: altitude, at: fix.timestamp)
        if fix.verticalSpeedFpm == nil { fix.verticalSpeedFpm = derived }
        latestExternalFix = fix
        if fix.source == .simulator || fix.source == .replay || preferExternal || !isInternalFresh(at: fix.timestamp) {
            publish(fix)
        }
    }

    /// Forgets the external source (e.g. receiver disconnected, simulator stopped).
    func clearExternal() {
        latestExternalFix = nil
        externalVS.reset()
        if let internal = latestInternalFix { publish(internal) }
    }

    // MARK: Internals

    private func process(_ update: CLLocationUpdate) {
        if update.authorizationDenied {
            authorization = .denied
            status = .unavailable
        } else if update.authorizationDeniedGlobally {
            authorization = .deniedGlobally
            status = .unavailable
        } else if update.authorizationRestricted {
            authorization = .restricted
            status = .unavailable
        } else if update.authorizationRequestInProgress {
            authorization = .requestInProgress
        } else if update.insufficientlyInUse {
            authorization = .insufficientlyInUse
        }

        if let location = update.location {
            if !authorization.isAuthorized { refreshAuthorization() }
            handleInternal(location, accuracyLimited: update.accuracyLimited)
        } else if update.locationUnavailable {
            status = .unavailable
        } else if update.stationary {
            status = .stationary
        }
    }

    private func handleInternal(_ location: CLLocation, accuracyLimited: Bool) {
        guard location.horizontalAccuracy >= 0 else { return }
        var fix = PositionFix(location: location, source: .internalGPS)
        fix.verticalSpeedFpm = internalVS.update(altitudeFt: fix.altitudeFt, at: fix.timestamp)
        latestInternalFix = fix
        status = accuracyLimited ? .accuracyLimited : .tracking
        if preferExternal, let external = latestExternalFix,
           fix.timestamp.timeIntervalSince(external.timestamp) < externalFixTimeout {
            return
        }
        if let external = latestExternalFix, external.source == .simulator || external.source == .replay,
           fix.timestamp.timeIntervalSince(external.timestamp) < externalFixTimeout {
            return
        }
        publish(fix)
    }

    private func isInternalFresh(at date: Date) -> Bool {
        guard let internal = latestInternalFix else { return false }
        return date.timeIntervalSince(internal.timestamp) < externalFixTimeout
    }

    private func publish(_ fix: PositionFix) {
        latestFix = fix
        for continuation in continuations.values {
            continuation.yield(fix)
        }
    }
}
