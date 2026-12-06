import Foundation

enum NoticeCategory: String, Codable, CaseIterable {
    case signin = "SIGNIN"
    case homework = "HOMEWORK"
    case announcement = "ANNOUNCEMENT"
    case other = "OTHER"

    var label: String {
        switch self {
        case .signin: return "签到"
        case .homework: return "作业/测验"
        case .announcement: return "课程公告"
        case .other: return "其他"
        }
    }
}

struct ChaoxingNotice: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var content: String
    var sender: String
    var timeText: String
    var timeMillis: Int64
    var unread: Bool
    var category: NoticeCategory
    var attachmentKind: String = "" // "work" | "exam" | "file" | ""
    var attachmentTitle: String = ""
    var attachmentUrl: String = ""
}

struct ChaoxingCourse: Codable, Hashable, Identifiable {
    var courseId: String
    var classId: String
    var cpi: String
    var name: String
    var teacher: String

    var id: String { "\(courseId)-\(classId)" }
}

struct HomeworkItem: Codable, Hashable, Identifiable {
    var workId: String
    var courseId: String
    var classId: String
    var courseName: String
    var title: String
    var status: String
    var remainingText: String
    var leftMinutes: Int?
    var kind: String // "HOMEWORK" | "EXAM"
    var cpi: String
    var answerId: String
    var encTask: String
    var dataUrl: String

    var id: String { "\(courseId)-\(classId)-\(workId)" }
    var isPending: Bool {
        status.contains("未提交") || status.contains("未完成") || status.contains("待做")
    }
}

enum QuestionType: String, Codable {
    case single = "SINGLE"
    case multi = "MULTI"
    case judge = "JUDGE"
    case fill = "FILL"
    case essay = "ESSAY"
    case group = "GROUP"
}

struct HomeworkOption: Codable, Hashable, Identifiable {
    var key: String // A, B, C...
    var text: String
    var id: String { key }
}

struct HomeworkQuestion: Codable, Hashable, Identifiable {
    var qid: String
    var index: Int
    var typeValue: String
    var type: QuestionType
    var typeName: String
    var stem: String
    var score: String
    var options: [HomeworkOption]
    var existingAnswer: String
    var editorFields: [String]
    var answerImages: [String]

    var id: String { qid }
}

struct HomeworkDetail: Hashable {
    var pageUrl: String
    var title: String
    var readOnly: Bool
    var formAction: String
    var encWork: String
    var hiddenPairs: [(String, String)]
    var questions: [HomeworkQuestion]
    var uploadImageUrl: String
    var uploadFileUrl: String
    var courseId: String
    var classId: String
    var cpi: String
    var workId: String
    var answerId: String

    static func == (lhs: HomeworkDetail, rhs: HomeworkDetail) -> Bool {
        lhs.pageUrl == rhs.pageUrl && lhs.workId == rhs.workId && lhs.questions == rhs.questions
    }
    func hash(into hasher: inout Hasher) {
        hasher.combine(pageUrl)
        hasher.combine(workId)
    }
}

// MARK: - Seat Reservation

struct SeatRoom: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var capacity: Int
    var startTime: String
    var endTime: String
}

struct SeatSlot: Hashable, Identifiable {
    var startTime: String // HH:mm
    var endTime: String   // HH:mm
    var id: String { "\(startTime)-\(endTime)" }
}

struct SeatDayAvailability {
    let slots: [SeatSlot]
    let dayStartMs: Int64
    let occupied: [Int: [Range<Int64>]]?

    func occupiedSeats(start: String, end: String) -> Set<String>? {
        guard let occupied, let start = timestamp(start), let end = timestamp(end), start < end else { return nil }
        let requested = start..<end
        return Set(occupied.compactMap { seat, reservations in
            reservations.contains(where: { $0.overlaps(requested) }) ? String(format: "%03d", seat) : nil
        })
    }

    func availableWindows(seatNum: String, nowMs: Int64) -> [SeatSlot]? {
        guard let seat = Int(seatNum), let occupied else { return nil }
        let reservations = occupied[seat, default: []]
        var windows: [SeatSlot] = []
        for slot in slots {
            guard let start = timestamp(slot.startTime), let end = timestamp(slot.endTime),
                  start >= nowMs, start < end,
                  !reservations.contains(where: { $0.overlaps(start..<end) }) else { continue }
            if windows.last?.endTime == slot.startTime {
                windows[windows.count - 1].endTime = slot.endTime
            } else {
                windows.append(slot)
            }
        }
        return windows
    }

    private func timestamp(_ time: String) -> Int64? {
        let parts = time.split(separator: ":").compactMap { Int64($0) }
        guard parts.count == 2 else { return nil }
        return dayStartMs + (parts[0] * 60 + parts[1]) * 60_000
    }
}

struct SeatReserveRecord: Codable, Hashable, Identifiable {
    var id: String
    var seatNum: String
    var roomId: String
    var roomName: String
    var startTimeMs: Int64
    var endTimeMs: Int64
    var status: Int

    var statusLabel: String {
        switch status {
        case 0, 9: return "待履约"
        case 1: return "使用中"
        case 2: return "已完成"
        case 3: return "暂离中"
        case 5: return "被监督中"
        case 7: return "已取消"
        case 4, 8: return "违约"
        default: return "状态 \(status)"
        }
    }

    var isViolation: Bool { status == 4 || status == 8 }
    var canSignIn: Bool { status == 0 || status == 9 }
    var canReturn: Bool { status == 3 || status == 5 }
    var isActive: Bool { status == 1 }
}

struct SeatSchoolConfig: Codable, Hashable {
    var deptIdEnc: String = "28268795befd8205"
    var seatId: String = "1416"
    var seatIdEnc: String = "6cf15a1ad040fe21"
}
