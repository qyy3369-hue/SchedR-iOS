import Foundation

struct HolidayDay: Codable, Hashable, Identifiable {
    var date: String // yyyy-MM-dd
    var name: String
    var off: Bool // true = 法定放假, false = 调休补班
    var id: String { date }
}

struct WeatherNow: Codable, Hashable {
    var emoji: String
    var line: String
    var placeName: String
    var temperature: Double
}

// MARK: - Dorm Power

struct PowerNode: Codable, Hashable, Identifiable {
    var name: String
    var value: String
    var id: String { "\(value)|\(name)" }
}

struct PowerMeter: Codable, Hashable {
    var battery: String
    var deviceName: String
    var deviceCode: String
    var roomId: String
}

struct PowerAccountState: Codable, Hashable {
    var account: String = ""
    var campusId: String = ""
    var campusName: String = ""
    var buildingId: String = ""
    var buildingName: String = ""
    var floorId: String = ""
    var floorName: String = ""
    var roomId: String = ""
    var roomName: String = ""
    var token: String = ""
    var tokenAt: Int64 = 0
    var battery: String = ""
    var deviceName: String = ""
    var deviceCode: String = ""
    var meterAt: Int64 = 0

    // Air conditioning (hfopte)
    var airUser: String = ""  // campus_building_number
    var airId: String = ""    // dormitory_id
    var airMoney: String = ""
    var airAt: Int64 = 0

    var lightBound: Bool {
        !campusId.isEmpty && !buildingId.isEmpty && !floorId.isEmpty && !roomId.isEmpty
    }
    var airBound: Bool {
        !airUser.isEmpty && !airId.isEmpty
    }
}

struct PowerHistoryPoint: Codable, Hashable, Identifiable {
    var at: Int64 // epoch ms
    var kwh: Double
    var id: Int64 { at }
}

struct PowerHistoryFile: Codable {
    var points: [PowerHistoryPoint] = []
}

// MARK: - Friends

struct FriendRecord: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var code: String = ""
    var nickname: String
    var baseUrl: String = "http://jwxs.tiangong.edu.cn"
    var account: String = ""
    var cachedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var xnm: Int = 2026
    var term: Int = 1
    var student: StudentInfo = StudentInfo()
    var courses: [CourseBlock] = []
    var periodTimes: [PeriodTime] = PeriodTime.tguDefaults
}

struct FriendSharePayload: Codable {
    var code: String
    var nickname: String
    var account: String
    var baseUrl: String
    var xnm: Int
    var term: Int
    var student: StudentInfo
    var courses: [CourseBlock]
    var periodTimes: [PeriodTime]
}

// MARK: - Navigation / QuickApps / Backup / Update

enum TabItemID: String, Codable, CaseIterable, Identifiable {
    case schedule = "schedule" // 首页 (Agenda)
    case course = "course"     // 课程 (Weekly Grid)
    case ujing = "ujing"       // U净
    case study = "study"       // 学习
    case profile = "profile"   // 我的

    var id: String { rawValue }

    var label: String {
        switch self {
        case .schedule: return "首页"
        case .course: return "课程"
        case .ujing: return "U净"
        case .study: return "学习"
        case .profile: return "我的"
        }
    }

    var systemImage: String {
        switch self {
        case .schedule: return "clock.fill"
        case .course: return "calendar"
        case .ujing: return "washer.fill"
        case .study: return "graduationcap.fill"
        case .profile: return "person.crop.circle.fill"
        }
    }
}

struct BottomBarConfig: Codable, Hashable {
    var visible: [TabItemID] = [.schedule, .course, .ujing, .study, .profile]
    var hidden: [TabItemID] = []
}

enum QuickAppID: String, Codable, CaseIterable, Identifiable {
    case timetable = "timetable"
    case express = "express"
    case freeClassroom = "free_classroom"
    case grades = "grades"
    case exams = "exams"
    case homework = "homework"
    case ujing = "ujing"
    case power = "power"
    case seat = "seat"
    case cet = "cet"
    case kaoyan = "kaoyan"
    case notices = "notices"
    case friends = "friends"
    case pddCode = "pdd_code"
    case pddPending = "pdd_pending"
    case tbCode = "tb_code"
    case tbPending = "tb_pending"
    case cainiao = "cainiao"
    case jd = "jd"
    case xhs = "xhs"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .timetable: return "课程表"
        case .express: return "快递聚合"
        case .freeClassroom: return "空闲教室"
        case .grades: return "成绩"
        case .exams: return "考试"
        case .homework: return "作业"
        case .ujing: return "U净"
        case .power: return "电费"
        case .seat: return "座位预约"
        case .cet: return "四六级"
        case .kaoyan: return "考研"
        case .notices: return "学习通通知"
        case .friends: return "好友课表"
        case .pddCode: return "拼多多取件码"
        case .pddPending: return "拼多多待取"
        case .tbCode: return "淘宝取件码"
        case .tbPending: return "淘宝待取"
        case .cainiao: return "菜鸟身份码"
        case .jd: return "京东待取"
        case .xhs: return "小红书待取"
        }
    }

    var systemImage: String {
        switch self {
        case .timetable: return "calendar"
        case .express: return "shippingbox.fill"
        case .freeClassroom: return "building.2.fill"
        case .grades: return "chart.bar.fill"
        case .exams: return "doc.text.fill"
        case .homework: return "pencil.and.list.clipboard"
        case .ujing: return "washer.fill"
        case .power: return "bolt.fill"
        case .seat: return "chair.lounge.fill"
        case .cet: return "textformat.abc"
        case .kaoyan: return "building.columns.fill"
        case .notices: return "bell.badge.fill"
        case .friends: return "person.2.fill"
        case .pddCode, .pddPending: return "shippingbox.fill"
        case .tbCode, .tbPending: return "qrcode"
        case .cainiao: return "box.truck.fill"
        case .jd: return "bag.fill"
        case .xhs: return "book.fill"
        }
    }

    static let defaults: [String] = ["express", "free_classroom", "timetable", "grades", "power", "ujing", "seat", "homework"]
}

struct BackupManifest: Codable {
    var schemaVersion: Int = 1
    var createdAt: Int64
    var appVersionName: String
    var fileCount: Int
    var includesAccounts: Bool
    var auto: Bool
}

struct BackupRecord: Identifiable, Hashable {
    var url: URL
    var fileName: String
    var createdAt: Date
    var sizeBytes: Int64
    var id: String { fileName }
}

struct UpdateInfo: Hashable {
    var version: String
    var title: String
    var notes: String
    var downloadUrl: String
    var pageUrl: String
    var newer: Bool
}

struct OCRHealthStats: Hashable {
    var ok: Bool
    var samples: Int
    var ok4Rate: Double
    var autoAccuracy: Double
    var manualAccuracy: Double
    var message: String
}

// MARK: - Free Classroom (URP 空闲教室)

struct FreeCampus: Identifiable, Hashable {
    let no: String
    let name: String
    var id: String { no }

    static let tguAll: [FreeCampus] = [
        FreeCampus(no: "02", name: "东区"),
        FreeCampus(no: "01", name: "西区"),
        FreeCampus(no: "03", name: "北区"),
        FreeCampus(no: "04", name: "师范大学校区")
    ]
}

struct FreeRoom: Codable, Hashable, Identifiable {
    var classroom: String
    var seats: String
    var floor: String

    var id: String { "\(classroom)|\(floor)|\(seats)" }

    var zonePrefix: String {
        let letters = classroom.prefix(while: { $0.isASCII && $0.isLetter }).uppercased()
        return letters.isEmpty ? "~" : letters
    }

    var floorNumber: Int {
        Int(floor.trimmingCharacters(in: .whitespaces)) ?? 0
    }
}

struct FreeBuilding: Codable, Hashable, Identifiable {
    var no: String
    var name: String
    var rooms: [FreeRoom] = []

    var id: String { "\(no)|\(name)" }
}

struct FreeClassroomResult: Codable, Hashable {
    var campusName: String
    var buildings: [FreeBuilding]
    var fetchedAt: Int64
}
