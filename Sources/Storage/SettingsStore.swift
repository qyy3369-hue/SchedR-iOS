import Foundation

enum ThemeMode: String, Codable, CaseIterable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

enum StyleMode: String, Codable, CaseIterable {
    case classic = "classic"
    case minimal = "minimal"
    case texture = "texture"
    case lively = "lively"

    var label: String {
        switch self {
        case .classic: return "经典"
        case .minimal: return "极简"
        case .texture: return "质感"
        case .lively: return "灵动"
        }
    }
}

struct AppSettings: Codable, Hashable {
    var welcomeCompleted: Bool = false
    var guestMode: Bool = false

    // TGU URP account
    var account: String = ""
    var rememberPassword: Bool = true
    var baseUrl: String = "http://jwxs.tiangong.edu.cn"
    var nickname: String = ""

    // Remote OCR
    var ocrEnabled: Bool = true
    var ocrBaseUrl: String = "http://de2.nodaroo.fun:26020"
    var ocrToken: String = "Hd0ZiypKXQ6RWyT26Ahi5PKlkIB21m9"

    // Term & Schedule
    var termStartISO: String = "" // yyyy-MM-dd (empty = auto)
    var termStartXnm: Int = 0
    var termStartTerm: Int = 0
    var lastXnm: Int = 0
    var lastTerm: Int = 0
    var lastSyncAt: Int64 = 0
    var courseCalendarID: String?
    var periodTimes: [PeriodTime] = PeriodTime.tguDefaults
    var periodsFollowSync: Bool = true
    var termWeeks: Int = 18
    var showWeekend: Bool = true
    var showNonCurrentWeek: Bool = true
    var hiddenCourses: [String] = []
    var customCourses: [CustomCourse] = []
    var courseMeta: [String: CourseMeta] = [:]
    var nameOverrides: [String: String] = [:]
    var tuitionFee: Int = 6000
    var busyBlocks: [BusyBlock] = []

    // Holidays
    var holidayMark: Bool = true
    var holidayRestMark: Bool = true
    var holidayHidden: [String] = [] // yyyy-MM-dd list

    // Weather
    var weatherLat: Double = 39.0609 // TGU West/East campus fallback
    var weatherLon: Double = 117.1074
    var weatherCity: String = "天津工业大学"
    var weatherUseGPS: Bool = true

    // Notifications
    var classReminderEnabled: Bool = true
    var classReminderBefore: Bool = true
    var classReminderOnStart: Bool = false
    var classReminderOnEnd: Bool = false
    var classReminderAdvanceMinutes: Int = 10

    // CET-4/6 countdown
    var cetExamName: String = "大学英语六级"
    var cetExamDateISO: String = "2026-12-12"

    // Appearance & Navigation
    var themeMode: ThemeMode = .system
    var styleMode: StyleMode = .lively
    var reduceMotion: Bool = false
    var bottomBar: BottomBarConfig = BottomBarConfig()
    var quickApps: [String] = QuickAppID.defaults
    var sheetTools: [String] = QuickAppID.defaults
    var campusTools: [String]?

    var resolvedCampusTools: [QuickAppID] {
        let defaults: [QuickAppID] = [.express, .freeClassroom, .power, .seat, .notices, .friends]
        guard let campusTools else { return defaults }
        var seen = Set<QuickAppID>()
        return campusTools.compactMap(QuickAppID.init(rawValue:)).filter { seen.insert($0).inserted }
    }

    // Backup & Update
    var autoBackupEnabled: Bool = true
    var lastAutoBackupAt: Int64 = 0
    var updateManifestUrl: String = "https://api.github.com/repos/qyy3369-hue/SchedR-iOS/releases/latest"
    var skippedUpdateVersion: String = ""
    var lastUpdateCheckAt: Int64 = 0

    func resolvedPeriodTimes() -> [PeriodTime] {
        periodTimes.isEmpty ? PeriodTime.tguDefaults : periodTimes.sorted { $0.period < $1.period }
    }

    func effectiveTermStart(xnm: Int, term: Int) -> Date {
        if !termStartISO.isEmpty, let d = DateFormatters.isoDay.date(from: termStartISO) {
            return d
        }
        return TermCalculator.defaultTermStart(xnm: xnm, term: term)
    }
}

enum DateFormatters {
    static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let cnDateTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    static let fullDateTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static let backupStamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    static func parseISO8601UTC(_ raw: String) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: raw) { return d }
        iso.formatOptions = [.withInternetDateTime]
        return iso.date(from: raw)
    }

    static func formatUTCToLocal(_ raw: String) -> String {
        if let d = parseISO8601UTC(raw) {
            return fullDateTime.string(from: d)
        }
        return raw
    }
}
