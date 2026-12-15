import SwiftUI
import WidgetKit

/// Widget extension entry point. Currently the flight Live Activity only.
@main
struct SkyControlWidgetsBundle: WidgetBundle {
    var body: some Widget {
        FlightLiveActivityWidget()
    }
}
