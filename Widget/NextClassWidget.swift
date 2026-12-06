import SwiftUI
import WidgetKit

private struct NextClassEntry: TimelineEntry {
    let date: Date
    let course: WidgetClass?
    let hasSchedule: Bool
}

private struct NextClassProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextClassEntry {
        let now = Date()
        return NextClassEntry(date: now, course: WidgetClass(name: "下一节课", place: "教学楼 A205", startsAt: now.addingTimeInterval(1200)), hasSchedule: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (NextClassEntry) -> Void) {
        let now = Date()
        let snapshot = NextClassSnapshot.read()
        if context.isPreview, snapshot == nil {
            completion(placeholder(in: context))
        } else {
            completion(entry(at: now, snapshot: snapshot))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextClassEntry>) -> Void) {
        let now = Date()
        let snapshot = NextClassSnapshot.read()
        let transitions = snapshot?.upcomingTransitions(after: now) ?? []
        let entries = ([now] + transitions).map { entry(at: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: transitions.isEmpty ? .never : .atEnd))
    }

    private func entry(at date: Date, snapshot: NextClassSnapshot?) -> NextClassEntry {
        NextClassEntry(date: date, course: snapshot?.nextClass(at: date), hasSchedule: snapshot != nil)
    }
}

@main
struct NextClassWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: NextClassSnapshot.widgetKind, provider: NextClassProvider()) { entry in
            let content = NextClassWidgetView(entry: entry)
                .widgetURL(NextClassSnapshot.launchURL)
            if #available(iOS 17.0, *) {
                content.containerBackground(for: .widget) { Color.clear }
            } else {
                content
            }
        }
        .configurationDisplayName("下一节课")
        .description("在锁屏上查看下一节课的时间和地点。")
        .supportedFamilies([.accessoryRectangular])
    }
}

private struct NextClassWidgetView: View {
    let entry: NextClassEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let course = entry.course {
                Text(course.startsAt, format: .dateTime.month().day().hour().minute())
                    .font(.caption.monospacedDigit())
                    .widgetAccentable()
                Text(course.name)
                    .font(.caption.weight(.semibold))
                Text(course.place.isEmpty ? "教室待定" : course.place)
                    .font(.caption2)
            } else {
                Label("下一节课", systemImage: "calendar")
                    .font(.caption.weight(.semibold))
                    .widgetAccentable()
                Text(entry.hasSchedule ? "暂无后续课程" : "打开 SchedR 同步课表")
                    .font(.caption2)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.72)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
