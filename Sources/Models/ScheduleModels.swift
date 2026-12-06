import Foundation

struct CourseBlock: Codable, Hashable, Identifiable {
    var name: String
    var place: String = ""
    var teacher: String = ""
    var campus: String = ""
    var dayOfWeek: Int // 1=Mon ... 7=Sun
    var startPeriod: Int
    var endPeriod: Int
    var weeks: [Int]
    var weeksText: String = ""
    var className: String = ""
    var isOneOff: Bool = false
    var calendarTime: DateInterval?

    var id: String {
        if let calendarTime { return "\(name)|\(place)|\(calendarTime.start.timeIntervalSince1970)|\(calendarTime.end.timeIntervalSince1970)" }
        return "\(stableKey)|\(weeks.map(String.init).joined(separator: ","))"
    }

    var stableKey: String {
        "\(name)|\(dayOfWeek)|\(startPeriod)|\(endPeriod)|\(teacher)|\(className)"
    }

    func timing(on day: Date, periods: [Int: PeriodTime], calendar: Calendar = .current) -> DateInterval? {
        if let calendarTime { return calendarTime }
        guard let first = periods[startPeriod], let last = periods[endPeriod],
              let start = calendar.date(bySettingHour: first.startHour, minute: first.startMinute, second: 0, of: day),
              let end = calendar.date(bySettingHour: last.endHour, minute: last.endMinute, second: 0, of: day),
              end >= start else { return nil }
        return DateInterval(start: start, end: end)
    }
}

struct StudentInfo: Codable, Hashable {
    var name: String = ""
    var studentId: String = ""
    var className: String = ""
    var department: String = ""
    var major: String = ""
    var grade: String = ""
}

struct CachedSchedule: Codable, Hashable {
    var xnm: Int
    var term: Int
    var fetchedAt: Int64
    var student: StudentInfo = StudentInfo()
    var courses: [CourseBlock] = []
    var baseUrl: String = "http://jwxs.tiangong.edu.cn"
    var usesCalendar: Bool? = nil
}

struct PeriodTime: Codable, Hashable, Identifiable {
    var period: Int
    var startHour: Int
    var startMinute: Int
    var endHour: Int
    var endMinute: Int

    var id: Int { period }

    var startMinutes: Int { startHour * 60 + startMinute }
    var endMinutes: Int { endHour * 60 + endMinute }
    var startText: String { String(format: "%02d:%02d", startHour, startMinute) }
    var endText: String { String(format: "%02d:%02d", endHour, endMinute) }

    static let tguDefaults: [PeriodTime] = [
        PeriodTime(period: 1, startHour: 8, startMinute: 0, endHour: 8, endMinute: 40),
        PeriodTime(period: 2, startHour: 8, startMinute: 45, endHour: 9, endMinute: 25),
        PeriodTime(period: 3, startHour: 9, startMinute: 35, endHour: 10, endMinute: 15),
        PeriodTime(period: 4, startHour: 10, startMinute: 25, endHour: 11, endMinute: 5),
        PeriodTime(period: 5, startHour: 11, startMinute: 10, endHour: 11, endMinute: 50),
        PeriodTime(period: 6, startHour: 14, startMinute: 30, endHour: 15, endMinute: 10),
        PeriodTime(period: 7, startHour: 15, startMinute: 15, endHour: 15, endMinute: 55),
        PeriodTime(period: 8, startHour: 16, startMinute: 5, endHour: 16, endMinute: 45),
        PeriodTime(period: 9, startHour: 16, startMinute: 50, endHour: 17, endMinute: 30),
        PeriodTime(period: 10, startHour: 19, startMinute: 30, endHour: 20, endMinute: 10),
        PeriodTime(period: 11, startHour: 20, startMinute: 15, endHour: 20, endMinute: 55),
        PeriodTime(period: 12, startHour: 21, startMinute: 0, endHour: 21, endMinute: 40)
    ]
}

struct CustomCourse: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var place: String = ""
    var teacher: String = ""
    var dayOfWeek: Int
    var startPeriod: Int
    var endPeriod: Int
    var startWeek: Int = 1
    var endWeek: Int = 16
    var oddOnly: Bool = false
    var evenOnly: Bool = false

    func toCourseBlock() -> CourseBlock {
        let s = max(1, min(startWeek, endWeek))
        let e = max(s, endWeek)
        let wks = (s...e).filter { w in
            if oddOnly { return w % 2 == 1 }
            if evenOnly { return w % 2 == 0 }
            return true
        }
        let suffix = oddOnly ? "单" : (evenOnly ? "双" : "")
        return CourseBlock(
            name: name,
            place: place,
            teacher: teacher,
            campus: "自定义",
            dayOfWeek: dayOfWeek,
            startPeriod: startPeriod,
            endPeriod: max(startPeriod, endPeriod),
            weeks: wks,
            weeksText: "\(s)-\(e)周\(suffix)",
            className: "custom-\(id)"
        )
    }
}

struct CourseAdjustment: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var courseKey: String
    var courseName: String
    var week: Int
    var kind: String // "suspend" | "move"
    var targetDayOfWeek: Int = 1
    var targetStartPeriod: Int = 1
    var targetEndPeriod: Int = 2
    var targetPlace: String = ""
    var note: String = ""
    var createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

struct ScheduleSlot: Identifiable, Hashable {
    var course: CourseBlock
    var suspended: Bool = false
    var movedAway: Bool = false
    var movedToText: String = ""

    var id: String { "\(course.id)|\(suspended)|\(movedAway)" }

    func occurs(in week: Int) -> Bool {
        course.weeks.isEmpty || course.weeks.contains(week)
    }
}

struct TimetableBlock: Identifiable {
    let day: Int
    let start: Int
    private(set) var end: Int
    private(set) var slots: [ScheduleSlot]

    var id: String { "\(day)-\(start)" }

    static func layout(_ slots: [ScheduleSlot], week: Int, days: Int, periods: Int) -> [Self] {
        guard days > 0, periods > 0 else { return [] }
        let visible = slots.filter {
            !$0.movedAway && (1...days).contains($0.course.dayOfWeek)
                && (1...periods).contains($0.course.startPeriod)
        }.sorted { ($0.course.dayOfWeek, $0.course.startPeriod) < ($1.course.dayOfWeek, $1.course.startPeriod) }

        var blocks: [Self] = []
        for slot in visible {
            let course = slot.course
            let lastPeriod = min(periods, max(course.startPeriod, course.endPeriod))
            if let last = blocks.last, last.day == course.dayOfWeek, course.startPeriod <= last.end {
                blocks[blocks.count - 1].end = max(last.end, lastPeriod)
                blocks[blocks.count - 1].slots.append(slot)
            } else {
                blocks.append(Self(day: course.dayOfWeek, start: course.startPeriod, end: lastPeriod, slots: [slot]))
            }
        }

        for index in blocks.indices {
            blocks[index].slots.sort { lhs, rhs in
                let lhsRank = lhs.occurs(in: week) ? (lhs.suspended ? 1 : 0) : 2
                let rhsRank = rhs.occurs(in: week) ? (rhs.suspended ? 1 : 0) : 2
                return (lhsRank, lhs.course.startPeriod, lhs.course.name) < (rhsRank, rhs.course.startPeriod, rhs.course.name)
            }
        }
        return blocks
    }
}

struct CourseChange: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var type: String // "added" | "changed" | "removed"
    var course: String
    var detail: String
    var detectedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

struct CourseMeta: Codable, Hashable {
    var type: String // "major" | "pub" | "ele" | "exp"
    var credits: Double = 2.0
    var isHard: Bool = false

    static func inferType(for courseName: String) -> String {
        let expKeys = ["实验", "实训", "上机"]
        if expKeys.contains(where: { courseName.contains($0) }) { return "exp" }
        let pubKeys = ["体育", "军事", "形势与政策", "劳动", "安全教育", "心理健康",
                       "职业生涯", "就业指导", "美育", "军事理论", "思想政治",
                       "马克思主义", "毛泽东", "习近平", "思想道德", "近现代史", "大学英语", "英语"]
        if pubKeys.contains(where: { courseName.contains($0) }) { return "pub" }
        let eleKeys = ["选修", "通识", "美育鉴赏", "艺术鉴赏"]
        if eleKeys.contains(where: { courseName.contains($0) }) { return "ele" }
        return "major"
    }

    static func typeLabel(_ type: String) -> String {
        switch type {
        case "major": return "专业课"
        case "pub": return "公共课"
        case "ele": return "选修课"
        case "exp": return "实验/实训"
        default: return "专业课"
        }
    }
}

struct BusyBlock: Codable, Hashable, Identifiable {
    var id: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var title: String
    var dayOfWeek: Int // 1..7
    var startMin: Int
    var endMin: Int
}

struct TermSpec: Codable, Hashable {
    var xnm: Int
    var term: Int

    var rank: Int { xnm * 3 + term }
    var label: String { "\(xnm)-\(xnm + 1)学年 第\(term)学期" }
}
