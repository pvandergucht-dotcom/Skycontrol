import ActivityKit
import Foundation
import Observation

/// Starts, updates and ends the flight Live Activity (Lock Screen + Dynamic Island).
///
/// Updates are throttled (`minimumUpdateInterval`) to stay within the ActivityKit update
/// budget; changes of the alert text or the next waypoint are pushed immediately.
@Observable
final class LiveActivityService {
    /// Whether an activity is running.
    private(set) var isActive = false
    /// Last error message (activities disabled, budget exhausted…).
    private(set) var lastError: String?

    /// Minimum seconds between two routine updates.
    var minimumUpdateInterval: TimeInterval = 5
    /// How long a state stays fresh before the system marks it stale.
    var staleInterval: TimeInterval = 120

    @ObservationIgnored private var activity: Activity<FlightActivityAttributes>?
    @ObservationIgnored private var lastUpdate: Date?
    @ObservationIgnored private var lastState: FlightActivityAttributes.ContentState?

    init() {
        // Re-attach to an activity that survived an app relaunch.
        if let existing = Activity<FlightActivityAttributes>.activities.first {
            activity = existing
            isActive = true
        }
    }

    /// Whether the user allows Live Activities for SkyControl.
    var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    /// Starts a new activity (ending any previous one).
    func start(routeTitle: String, aircraftRegistration: String, state: FlightActivityAttributes.ContentState) {
        guard areActivitiesEnabled else {
            lastError = String(localized: "Live Activities are turned off for SkyControl in Settings.")
            return
        }
        endImmediately()
        let attributes = FlightActivityAttributes(routeTitle: routeTitle, aircraftRegistration: aircraftRegistration)
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(staleInterval))
        do {
            activity = try Activity<FlightActivityAttributes>.request(attributes: attributes, content: content, pushType: nil)
            isActive = true
            lastError = nil
            lastUpdate = Date()
            lastState = state
        } catch {
            activity = nil
            isActive = false
            lastError = error.localizedDescription
        }
    }

    /// Pushes a new state. Routine updates are throttled; pass `force` to bypass.
    func update(_ state: FlightActivityAttributes.ContentState, force: Bool = false) {
        guard let activity else { return }
        let now = Date()
        let important = state.alertText != lastState?.alertText || state.nextWaypoint != lastState?.nextWaypoint
        if !force, !important, let lastUpdate, now.timeIntervalSince(lastUpdate) < minimumUpdateInterval {
            return
        }
        lastUpdate = now
        lastState = state
        let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(staleInterval))
        Task {
            await activity.update(content)
        }
    }

    /// Ends the activity, leaving the final state on the Lock Screen for a while.
    func end(finalState: FlightActivityAttributes.ContentState? = nil, dismissAfter seconds: TimeInterval = 15 * 60) {
        guard let activity else { return }
        let state = finalState ?? lastState
        let content = state.map { ActivityContent(state: $0, staleDate: nil) }
        let policy = ActivityUIDismissalPolicy.after(Date().addingTimeInterval(seconds))
        self.activity = nil
        isActive = false
        lastState = nil
        Task {
            await activity.end(content, dismissalPolicy: policy)
        }
    }

    /// Ends every SkyControl activity immediately.
    func endImmediately() {
        let running = Activity<FlightActivityAttributes>.activities
        activity = nil
        isActive = false
        lastState = nil
        for item in running {
            Task {
                await item.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
