import SwiftUI
import WidgetKit

private struct ExamWidgetEntry: TimelineEntry {
    let date: Date
    let exams: [WidgetExam]
    let hasData: Bool
}

private struct ExamWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> ExamWidgetEntry {
        let now = Date()
        let calendar = Calendar.current
        let sample = [("信号与系统", 6), ("电子技术", 8), ("概率论", 12)].map { title, days in
            WidgetExam(title: title, date: calendar.date(byAdding: .day, value: days, to: now) ?? now)
        }
        return ExamWidgetEntry(date: now, exams: sample, hasData: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (ExamWidgetEntry) -> Void) {
        let now = Date()
        let snapshot = ExamWidgetSnapshot.read()
        if context.isPreview && snapshot == nil {
            completion(placeholder(in: context))
        } else {
            completion(entry(at: now, snapshot: snapshot))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ExamWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = ExamWidgetSnapshot.read()
        let dates = snapshot?.timelineDates(from: now) ?? [now]
        completion(Timeline(entries: dates.map { entry(at: $0, snapshot: snapshot) },
                            policy: dates.count > 1 ? .atEnd : .never))
    }

    private func entry(at date: Date, snapshot: ExamWidgetSnapshot?) -> ExamWidgetEntry {
        ExamWidgetEntry(date: date, exams: snapshot?.upcoming(on: date) ?? [], hasData: snapshot?.showsSyncPrompt == false)
    }
}

struct ExamCountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: ExamWidgetSnapshot.kind, provider: ExamWidgetProvider()) { entry in
            let content = ExamWidgetView(entry: entry).widgetURL(ExamWidgetSnapshot.launchURL)
            if #available(iOS 17, *) {
                content.containerBackground(for: .widget) { Color(uiColor: .secondarySystemGroupedBackground) }
            } else {
                content.padding(14).background(Color(uiColor: .secondarySystemGroupedBackground))
            }
        }
        .configurationDisplayName("考试倒计时")
        .description("在主屏幕查看最近的考试日期和剩余天数。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct ExamWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ExamWidgetEntry
    private let accent = Color(red: 0.86, green: 0.15, blue: 0.27)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("考试倒计时", systemImage: "calendar.badge.clock")
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
                .widgetAccentable()
                .lineLimit(1)
            if let first = entry.exams.first {
                if family == .systemSmall {
                    small(first)
                } else {
                    rows
                }
            } else {
                Spacer(minLength: 2)
                Text(entry.hasData ? "暂无近期考试" : "打开 SchedR 同步考试")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func small(_ exam: WidgetExam) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Spacer(minLength: 0)
            Text(countdown(for: exam))
                .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(accent)
                .widgetAccentable()
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text(exam.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            Text(exam.date, format: .dateTime.month().day())
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var rows: some View {
        VStack(spacing: 5) {
            ForEach(Array(entry.exams.enumerated()), id: \.offset) { index, exam in
                if index > 0 { Divider() }
                HStack(spacing: 8) {
                    Text(exam.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text(exam.date, format: .dateTime.month().day())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    Text(countdown(for: exam))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(accent)
                        .widgetAccentable()
                        .frame(minWidth: 44, alignment: .trailing)
                        .fixedSize()
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private func countdown(for exam: WidgetExam) -> String {
        let days = exam.days(from: entry.date)
        return days == 0 ? "今天" : "\(days) 天"
    }
}
