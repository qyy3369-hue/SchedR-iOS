import EventKit
import Foundation

struct CourseCalendarChoice: Identifiable, Hashable {
    let id: String
    let title: String
    let account: String
}

@MainActor
final class CampusEventStore {
    private let store = EKEventStore()

    func canRead(_ type: EKEntityType) -> Bool {
        let status = EKEventStore.authorizationStatus(for: type)
        if #available(iOS 17, *) { return status == .fullAccess }
        return status == .authorized
    }

    func requestRead(_ type: EKEntityType) async throws -> Bool {
        if canRead(type) { return true }
        guard EKEventStore.authorizationStatus(for: type) == .notDetermined else { return false }
        if #available(iOS 17, *) {
            switch type {
            case .event: return try await store.requestFullAccessToEvents()
            case .reminder: return try await store.requestFullAccessToReminders()
            @unknown default: return false
            }
        }
        return try await store.requestAccess(to: type)
    }

    func courseCalendars() -> [CourseCalendarChoice] {
        store.calendars(for: .event).map {
            CourseCalendarChoice(id: $0.calendarIdentifier, title: $0.title, account: $0.source.title)
        }.sorted { ($0.title, $0.account) < ($1.title, $1.account) }
    }

    func courses(calendarID: String, termStart: Date, weeks: Int, periods: [PeriodTime]) throws -> [CourseBlock] {
        guard let source = store.calendar(withIdentifier: calendarID) else { throw CampusSourceError.calendarMissing }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: termStart)
        guard let end = calendar.date(byAdding: .weekOfYear, value: weeks, to: start) else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [source])
        var seen = Set<String>()
        return store.events(matching: predicate).compactMap { event -> CourseBlock? in
            guard !event.isAllDay, event.status != .canceled,
                  let begins = event.startDate, let ends = event.endDate,
                  begins >= start, begins < end, ends > begins,
                  let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
            // Keep the exact Calendar time. Section numbers are used by the existing study statistics.
            let minutes = TermCalculator.minuteOfDay(begins, calendar: calendar)
            let endMinutes = calendar.isDate(begins, inSameDayAs: ends)
                ? TermCalculator.minuteOfDay(ends, calendar: calendar) : 24 * 60
            let overlapping = periods.filter { $0.endMinutes > minutes && $0.startMinutes < endMinutes }
            let first = overlapping.first ?? periods.min { abs($0.startMinutes - minutes) < abs($1.startMinutes - minutes) }
            let week = TermCalculator.weekOf(termStart: start, date: begins)
            let course = CourseBlock(name: title, place: event.location ?? "",
                                     dayOfWeek: TermCalculator.isoWeekday(begins), startPeriod: first?.period ?? 1,
                                     endPeriod: overlapping.last?.period ?? first?.period ?? 1, weeks: [week],
                                     calendarTime: DateInterval(start: begins, end: ends))
            return seen.insert(course.id).inserted ? course : nil
        }.sorted { ($0.calendarTime?.start ?? .distantFuture, $0.name, $0.place) < ($1.calendarTime?.start ?? .distantFuture, $1.name, $1.place) }
    }

    func examReminders() async throws -> [ExamReminder] {
        let lists = store.calendars(for: .reminder).filter { $0.title == "考试" }
        guard !lists.isEmpty else { throw CampusSourceError.examListMissing }
        let predicate = store.predicateForReminders(in: lists)
        return try await withCheckedThrowingContinuation { continuation in
            _ = store.fetchReminders(matching: predicate) { reminders in
                guard let reminders else {
                    continuation.resume(throwing: CampusSourceError.remindersUnavailable)
                    return
                }
                continuation.resume(returning: reminders.compactMap { reminder in
                    guard !reminder.isCompleted, let title = reminder.title, !title.isEmpty else { return nil }
                    return ExamReminder(
                        id: reminder.calendarItemIdentifier,
                        title: title,
                        due: reminder.dueDateComponents,
                        notes: reminder.notes ?? ""
                    )
                })
            }
        }
    }
}

enum CampusSourceError: LocalizedError, Equatable {
    case calendarPermission, calendarMissing, remindersPermission, examListMissing, remindersUnavailable

    var errorDescription: String? {
        switch self {
        case .calendarPermission: return "请在系统设置中允许 SchedR 完全访问日历。"
        case .calendarMissing: return "找不到已连接的课程日历，请重新选择。"
        case .remindersPermission: return "请在系统设置中允许 SchedR 访问提醒事项。"
        case .examListMissing: return "提醒事项中找不到名为「考试」的列表。"
        case .remindersUnavailable: return "暂时无法读取「考试」列表，请稍后刷新。"
        }
    }
}
