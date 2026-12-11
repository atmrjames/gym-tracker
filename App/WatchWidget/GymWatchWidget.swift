import SwiftUI
import WidgetKit

/// Watch face complication: the 3-on/1-off cycle and streak, from the snapshot the iPhone sends.
@main
struct GymWatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: WatchCycleProvider()) { entry in
            WatchCycleView(s: entry.snapshot).containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Cycle")
        .description("Your 3-on/1-off cycle and streak.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline])
    }
}

struct WatchCycleEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct WatchCycleProvider: TimelineProvider {
    func placeholder(in context: Context) -> WatchCycleEntry { WatchCycleEntry(date: .now, snapshot: WidgetSnapshot(active: 2, streak: 4, summary: "2 of 3 active")) }
    func getSnapshot(in context: Context, completion: @escaping (WatchCycleEntry) -> Void) { completion(WatchCycleEntry(date: .now, snapshot: .load())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchCycleEntry>) -> Void) {
        let tomorrow = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400)).addingTimeInterval(60)
        completion(Timeline(entries: [WatchCycleEntry(date: .now, snapshot: .load())], policy: .after(tomorrow)))
    }
}

struct WatchCycleView: View {
    let s: WidgetSnapshot
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Text("\(s.streak)").font(.title3.bold())
                    dots.font(.system(size: 6))
                }
            }
        case .accessoryCorner:
            Text("\(s.streak)").font(.title3.bold())
                .widgetLabel { dots }
        case .accessoryInline:
            Text(s.restDue ? "Rest day · streak \(s.streak)" : "\(s.active) of 3 · streak \(s.streak)")
        default:
            VStack(alignment: .leading, spacing: 2) {
                HStack { dots; Text("Streak \(s.streak)").font(.headline) }
                if let live = s.liveName { Text(live).lineLimit(1) }
                else if let next = s.nextName { Text("Next: " + next).lineLimit(1) }
                else { Text(s.summary).lineLimit(1) }
            }
        }
    }

    private var dots: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in Image(systemName: i < s.active ? "circle.fill" : "circle") }
            Image(systemName: s.restDue ? "moon.zzz.fill" : "moon.zzz")
        }
    }
}
