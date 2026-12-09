import SwiftUI
import WidgetKit

private struct STLAWidgetEntry: TimelineEntry {
    let date: Date
}

private struct STLAWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> STLAWidgetEntry {
        STLAWidgetEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (STLAWidgetEntry) -> Void) {
        completion(STLAWidgetEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<STLAWidgetEntry>) -> Void) {
        let entry = STLAWidgetEntry(date: .now)
        completion(Timeline(entries: [entry], policy: .never))
    }
}

private struct STLAWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: STLAWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.title2)
                Text("ストラ")
                    .font(.headline)
            }

            Text("いつでも、あなたの相棒。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer(minLength: 4)

            Label(
                family == .systemSmall ? "会話を始める" : "タップしてストラと会話",
                systemImage: "bubble.left.and.bubble.right"
            )
            .font(.caption.weight(.semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding()
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct STLAHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "STLAHomeWidget", provider: STLAWidgetProvider()) { entry in
            STLAWidgetEntryView(entry: entry)
                .widgetURL(URL(string: "stla://open"))
        }
        .configurationDisplayName("ストラ")
        .description("ホーム画面からストラとの会話をすぐに開始できます。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct STLAWidgetBundle: WidgetBundle {
    var body: some Widget {
        STLAHomeWidget()
    }
}
