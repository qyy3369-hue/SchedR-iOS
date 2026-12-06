import Foundation

struct WidgetExam: Codable, Equatable {
    let title: String
    let date: Date

    static func days(to date: Date, from now: Date, calendar: Calendar = .current) -> Int? {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day
    }

    func days(from now: Date, calendar: Calendar = .current) -> Int {
        Self.days(to: date, from: now, calendar: calendar) ?? 0
    }
}

struct ExamWidgetSnapshot: Codable, Equatable {
    static let kind = "SchedRExamCountdown"
    static let launchURL = URL(string: "schedrios://exams")!
    static var url: URL? { WidgetStorage.url(for: "exam-countdown.json") }

    let exams: [WidgetExam]
    var showsSyncPrompt: Bool = false

    static func read() -> Self? { WidgetStorage.read(Self.self, at: url) }

    func upcoming(on date: Date, calendar: Calendar = .current) -> [WidgetExam] {
        let day = calendar.startOfDay(for: date)
        return Array(exams.lazy.filter { $0.date >= day }.prefix(3))
    }

    func timelineDates(from now: Date, calendar: Calendar = .current) -> [Date] {
        guard let last = exams.last?.date, last >= calendar.startOfDay(for: now) else { return [now] }
        let today = calendar.startOfDay(for: now)
        let daysLeft = max(0, WidgetExam.days(to: last, from: today, calendar: calendar) ?? 0)
        let midnights = (1...min(21, daysLeft + 1)).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        return [now] + midnights
    }
}
