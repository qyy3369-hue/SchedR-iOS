import Foundation

struct ExamReminder: Hashable {
    let id: String
    let title: String
    let due: DateComponents?
    let notes: String

    func scheduledDate(using calendar: Calendar) -> (date: Date, hasTime: Bool)? {
        if let due, due.year != nil, due.month != nil, due.day != nil {
            return (due.calendar ?? calendar).date(from: due).map { ($0, due.hour != nil) }
        }
        // A date typed in the title or in the first line of the note may be all the user has recorded.
        let firstLine = notes.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        for text in [title, firstLine] {
            let pattern = #"(?:^|[^\d])(20\d{2})[年./-](\d{1,2})[月./-](\d{1,2})日?(?:[T\s]+(\d{1,2})[:：](\d{2}))?(?!\d)"#
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { continue }
            func number(_ index: Int) -> Int? { Range(match.range(at: index), in: text).flatMap { Int(text[$0]) } }
            guard let year = number(1), let month = number(2), let day = number(3) else { continue }
            let hour = number(4) ?? 0
            let minute = number(5) ?? 0
            let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
            guard let date = calendar.date(from: components) else { continue }
            let actual = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            if actual.year == year, actual.month == month, actual.day == day, actual.hour == hour, actual.minute == minute {
                return (date, number(4) != nil)
            }
        }
        return nil
    }

}

struct ExamCountdown: Identifiable {
    let id: String
    let title: String
    let date: Date?
    let timeText: String
    let place: String
    let seat: String
    let notes: String
    let isReminder: Bool

    func days(from now: Date, calendar: Calendar = .current) -> Int? {
        date.flatMap { calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: $0)).day }
    }

    static func merge(reminders: [ExamReminder], official: [ExamItem], today: Date, calendar: Calendar = .current) -> [Self] {
        func normalized(_ title: String) -> String {
            title.folding(options: [.caseInsensitive, .widthInsensitive], locale: .current).filter { !$0.isWhitespace }
        }
        var remaining = official
        let imported = reminders.map { reminder in
            let planned = reminder.scheduledDate(using: calendar)
            let date = planned?.date
            let match = remaining.firstIndex { exam in
                guard let date, exam.startAt > 0, normalized(reminder.title) == normalized(exam.course) else { return false }
                return calendar.isDate(date, inSameDayAs: Date(timeIntervalSince1970: Double(exam.startAt) / 1000))
            }.map { remaining.remove(at: $0) }
            let timeText = date.map {
                let day = $0.formatted(.dateTime.month().day())
                return planned?.hasTime == true ? "\(day) \(TermCalculator.clockTime($0))" : day
            } ?? ""
            return Self(id: "reminder-\(reminder.id)", title: reminder.title, date: date, timeText: timeText,
                        place: match?.place ?? "", seat: match?.seat ?? "", notes: reminder.notes, isReminder: true)
        }
        let other = remaining.map { exam in
            let date = exam.startAt > 0 ? Date(timeIntervalSince1970: Double(exam.startAt) / 1000) : nil
            return Self(id: "urp-\(exam.id)", title: exam.course, date: date, timeText: exam.timeText,
                        place: exam.place, seat: exam.seat, notes: "", isReminder: false)
        }
        return (imported + other).sorted { item, next in
            let leftPast = (item.days(from: today, calendar: calendar) ?? 0) < 0
            let rightPast = (next.days(from: today, calendar: calendar) ?? 0) < 0
            if leftPast != rightPast { return !leftPast }
            return (item.date ?? .distantFuture, item.title, item.id) < (next.date ?? .distantFuture, next.title, next.id)
        }
    }
}
