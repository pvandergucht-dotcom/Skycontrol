import ActivityKit
import SwiftUI
import WidgetKit

// The widget extension links neither SkyKit nor the app's design system: it only knows
// `FlightActivityAttributes` (Shared/) and draws with plain SwiftUI.

/// Live Activity for a flight in progress: Lock Screen banner and Dynamic Island with the
/// next waypoint, bearing, distance, ETE/ETA, ground speed, altitude and the active alert.
struct FlightLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlightActivityAttributes.self) { context in
            FlightLockScreenView(attributes: context.attributes, state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.4))
                .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("NEXT")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(context.state.nextWaypoint)
                            .font(.title3.weight(.bold).monospaced())
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(context.state.distanceText) NM")
                            .font(.title3.weight(.bold).monospacedDigit())
                        Text(context.state.bearingText)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.routeTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        HStack {
                            FlightMetric(title: "ETE", value: context.state.eteText)
                            Spacer()
                            FlightMetric(title: "ETA", value: context.state.etaUTCText)
                            Spacer()
                            FlightMetric(title: "GS", value: "\(Int(context.state.groundSpeedKt.rounded())) kt")
                            Spacer()
                            FlightMetric(title: "ALT", value: "\(Int(context.state.altitudeFt.rounded())) ft")
                        }
                        if let alert = context.state.alertText {
                            FlightAlertLabel(text: alert)
                        }
                    }
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Image(systemName: context.state.alertText == nil ? "airplane" : "exclamationmark.triangle.fill")
                        .foregroundStyle(context.state.alertText == nil ? FlightActivityColors.route : FlightActivityColors.alert)
                    Text(context.state.nextWaypoint)
                        .font(.caption.weight(.semibold).monospaced())
                        .lineLimit(1)
                }
            } compactTrailing: {
                Text(context.state.distanceText)
                    .font(.caption.weight(.semibold).monospacedDigit())
            } minimal: {
                Image(systemName: context.state.alertText == nil ? "airplane" : "exclamationmark.triangle.fill")
                    .foregroundStyle(context.state.alertText == nil ? FlightActivityColors.route : FlightActivityColors.alert)
            }
            .keylineTint(FlightActivityColors.route)
        }
    }
}

/// Colours of the Live Activity (the extension cannot use the app's `Palette`).
nonisolated enum FlightActivityColors {
    /// Route magenta, matching the map.
    static let route = Color(red: 0.86, green: 0.12, blue: 0.74)
    static let alert = Color.orange
}

/// Lock Screen / banner presentation.
struct FlightLockScreenView: View {
    var attributes: FlightActivityAttributes
    var state: FlightActivityAttributes.ContentState
    var isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(attributes.routeTitle, systemImage: "airplane")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(FlightActivityColors.route)
                    .lineLimit(1)
                Spacer()
                Text(attributes.aircraftRegistration)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("NEXT")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(state.nextWaypoint)
                        .font(.title2.weight(.bold).monospaced())
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                Spacer()
                FlightMetric(title: "BRG", value: state.bearingText)
                Spacer()
                FlightMetric(title: "DIST", value: "\(state.distanceText) NM")
                Spacer()
                FlightMetric(title: "ETE", value: state.eteText)
                Spacer()
                FlightMetric(title: "ETA", value: state.etaUTCText)
            }

            HStack {
                FlightMetric(title: "GS", value: "\(Int(state.groundSpeedKt.rounded())) kt")
                Spacer()
                FlightMetric(title: "ALT", value: "\(Int(state.altitudeFt.rounded())) ft")
                if let fuel = state.fuelRemainingL {
                    Spacer()
                    FlightMetric(title: "FUEL", value: "\(Int(fuel.rounded())) L")
                }
                Spacer()
            }

            if let alert = state.alertText {
                FlightAlertLabel(text: alert)
            }
            if isStale {
                Text("Position not updated recently")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }
}

/// Small title-over-value metric.
struct FlightMetric: View {
    var title: String
    var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.callout.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }
}

/// The current alert, orange with a warning triangle.
struct FlightAlertLabel: View {
    var text: String

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(FlightActivityColors.alert)
            .lineLimit(2)
    }
}
