import Foundation
import SkyCore

/// Stateful wrapper around `AirspaceAlertEngine` with hysteresis, acknowledgement and
/// "new alert" events for audio.
///
/// * Alerts below warning must persist `raiseDelaySeconds` before they are shown.
/// * A level increase is shown at once; a decrease only after `downgradeDelaySeconds`.
/// * An alert that is no longer detected stays for `clearDelaySeconds` (no flapping when
///   the prediction hovers around a threshold or a boundary).
/// * `Update.newAlerts` contains each alert once when it appears and again only if it
///   escalates above the level already announced or acknowledged — speak those.
public struct AirspaceAlertMonitor: Sendable {
    /// Result of one monitor update.
    public struct Update: Hashable, Sendable {
        /// Alerts to display, most important first.
        public var alerts: [AirspaceAlert]
        /// Alerts to announce now (new or escalated, not acknowledged).
        public var newAlerts: [AirspaceAlert]
        /// Ids of alerts that disappeared in this update.
        public var clearedAlertIDs: [String]

        public init(alerts: [AirspaceAlert] = [], newAlerts: [AirspaceAlert] = [], clearedAlertIDs: [String] = []) {
            self.alerts = alerts
            self.newAlerts = newAlerts
            self.clearedAlertIDs = clearedAlertIDs
        }

        /// The most severe level shown, nil when there is no alert.
        public var highestLevel: NavAlertLevel? { alerts.map(\.level).max() }
    }

    public var engine: AirspaceAlertEngine
    private var debouncer: NavAlertDebouncer<AirspaceAlert>
    /// Alerts of the last update, most important first.
    public private(set) var alerts: [AirspaceAlert] = []

    public init(engine: AirspaceAlertEngine = .init(), clearDelaySeconds: TimeInterval = 10,
                downgradeDelaySeconds: TimeInterval = 10, raiseDelaySeconds: TimeInterval = 2) {
        self.engine = engine
        self.debouncer = NavAlertDebouncer(clearDelay: clearDelaySeconds, downgradeDelay: downgradeDelaySeconds,
                                           raiseDelay: raiseDelaySeconds)
    }

    public var clearDelaySeconds: TimeInterval {
        get { debouncer.clearDelay }
        set { debouncer.clearDelay = newValue }
    }
    public var downgradeDelaySeconds: TimeInterval {
        get { debouncer.downgradeDelay }
        set { debouncer.downgradeDelay = newValue }
    }
    public var raiseDelaySeconds: TimeInterval {
        get { debouncer.raiseDelay }
        set { debouncer.raiseDelay = newValue }
    }

    /// Evaluates the airspaces for `state` (time taken from `state.timestamp`).
    @discardableResult
    public mutating func update(_ state: NavAircraftState, airspaces: [Airspace]) -> Update {
        let detected = engine.evaluate(state, airspaces: airspaces)
        let result = debouncer.update(detected: detected, now: state.timestamp)
        alerts = result.visible.sorted(by: AirspaceAlert.priorityOrder)
        return Update(alerts: alerts, newAlerts: result.new.sorted(by: AirspaceAlert.priorityOrder),
                      clearedAlertIDs: result.cleared)
    }

    /// Evaluates the airspaces for a raw GPS fix.
    @discardableResult
    public mutating func update(fix: PositionFix, airspaces: [Airspace]) -> Update {
        update(NavAircraftState(fix: fix), airspaces: airspaces)
    }

    /// Silences an alert until it escalates or clears.
    public mutating func acknowledge(alertID: String) {
        debouncer.acknowledge(alertID)
        alerts = debouncer.visibleAlerts().sorted(by: AirspaceAlert.priorityOrder)
    }

    /// Silences every current alert.
    public mutating func acknowledgeAll() {
        debouncer.acknowledgeAll()
        alerts = debouncer.visibleAlerts().sorted(by: AirspaceAlert.priorityOrder)
    }

    /// "Cleared into" / dismiss for the rest of the flight: the airspace no longer alerts.
    public mutating func ignore(airspaceID: String) {
        engine.configuration.ignoredAirspaceIDs.insert(airspaceID)
        debouncer.remove(airspaceID)
        alerts.removeAll { $0.id == airspaceID }
    }

    /// Re-enables alerts for an airspace previously ignored.
    public mutating func unignore(airspaceID: String) {
        engine.configuration.ignoredAirspaceIDs.remove(airspaceID)
    }

    /// Forgets all alert state (e.g. at the start of a new flight). The ignore list is kept.
    public mutating func reset() {
        debouncer.removeAll()
        alerts = []
    }
}
