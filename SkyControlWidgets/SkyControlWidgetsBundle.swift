import SwiftUI
import WidgetKit

@main
struct SkyControlWidgetsBundle: WidgetBundle {
    var body: some Widget { EmptyWidget() }
}

struct EmptyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "empty", provider: EmptyProvider()) { _ in Text("SkyControl") }
    }
}

struct EmptyProvider: TimelineProvider {
    struct Entry: TimelineEntry { var date = Date() }
    func placeholder(in context: Context) -> Entry { Entry() }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) { completion(Timeline(entries: [Entry()], policy: .never)) }
}
