import Foundation

struct ChaoxingLocalData: Codable, Hashable {
    var phone: String = ""
    var loggedIn: Bool = false
    var lastNoticeSyncAt: Int64 = 0
    var notices: [ChaoxingNotice] = []
    var courses: [ChaoxingCourse] = []
    var homeworks: [HomeworkItem] = []
    var favoriteRoomIds: [String] = []
    var seatConfig: SeatSchoolConfig = SeatSchoolConfig()
}

struct ScoresSnapshot: Codable, Hashable {
    var items: [ScoreItem] = []
    var fetchedAt: Int64 = 0
}

struct ExamsSnapshot: Codable, Hashable {
    var items: [ExamItem] = []
    var fetchedAt: Int64 = 0
}
