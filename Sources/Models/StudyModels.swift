import Foundation

struct ScoreItem: Codable, Hashable, Identifiable {
    var course: String
    var score: String
    var credit: String
    var gpa: String
    var nature: String
    var teacher: String
    var term: String
    var code: String

    var id: String { "\(term)|\(code)|\(course)|\(score)" }
    var numericScore: Double? { Double(score.trimmingCharacters(in: .whitespaces)) }
    var numericCredit: Double { Double(credit.trimmingCharacters(in: .whitespaces)) ?? 0 }
    var numericGPA: Double? { Double(gpa.trimmingCharacters(in: .whitespaces)) }
}

struct ExamItem: Codable, Hashable, Identifiable {
    var course: String
    var timeText: String
    var place: String
    var seat: String
    var name: String
    var teacher: String
    var startAt: Int64 // epoch ms, 0 if unparseable

    var id: String { "\(course)|\(timeText)|\(place)|\(seat)" }
}

struct ScoreStats {
    var totalCount: Int
    var numericCount: Int
    var unknownCount: Int
    var passCount: Int
    var failCount: Int
    var totalCredits: Double
    var weightedAverage: Double?
    var weightedGPA: Double?
    var passRate: Double
    var excellentCount: Int // >= 90
    var goodCount: Int      // 80..89
    var middleCount: Int    // 70..79
    var passBandCount: Int  // 60..69
    var failBandCount: Int  // < 60
    var majorRatio: Double

    static func compute(_ items: [ScoreItem]) -> ScoreStats {
        var numericCount = 0
        var unknownCount = 0
        var passCount = 0
        var failCount = 0
        var totalCredits = 0.0
        var weightedScoreSum = 0.0
        var weightedScoreCredits = 0.0
        var weightedGPASum = 0.0
        var weightedGPACredits = 0.0
        var exc = 0, good = 0, mid = 0, passBand = 0, failBand = 0
        var majorCount = 0

        for item in items {
            let c = item.numericCredit
            totalCredits += c
            if item.nature.contains("必修") || item.nature.contains("专业") || CourseMeta.inferType(for: item.course) == "major" {
                majorCount += 1
            }
            if let s = item.numericScore {
                numericCount += 1
                if s >= 60 { passCount += 1 } else { failCount += 1 }
                if s >= 90 { exc += 1 }
                else if s >= 80 { good += 1 }
                else if s >= 70 { mid += 1 }
                else if s >= 60 { passBand += 1 }
                else { failBand += 1 }
                if c > 0 {
                    weightedScoreSum += s * c
                    weightedScoreCredits += c
                }
            } else {
                unknownCount += 1
            }
            if let g = item.numericGPA, c > 0 {
                weightedGPASum += g * c
                weightedGPACredits += c
            }
        }

        let avg = weightedScoreCredits > 0 ? (weightedScoreSum / weightedScoreCredits) : nil
        let gpa = weightedGPACredits > 0 ? (weightedGPASum / weightedGPACredits) : nil
        let passRate = numericCount > 0 ? Double(passCount) / Double(numericCount) : 0
        let majorRatio = items.isEmpty ? 0 : Double(majorCount) / Double(items.count)

        return ScoreStats(
            totalCount: items.count,
            numericCount: numericCount,
            unknownCount: unknownCount,
            passCount: passCount,
            failCount: failCount,
            totalCredits: totalCredits,
            weightedAverage: avg,
            weightedGPA: gpa,
            passRate: passRate,
            excellentCount: exc,
            goodCount: good,
            middleCount: mid,
            passBandCount: passBand,
            failBandCount: failBand,
            majorRatio: majorRatio
        )
    }
}

enum NoteKind: String, Codable, CaseIterable {
    case homework = "HOMEWORK"
    case note = "NOTE"
    case point = "POINT"

    var label: String {
        switch self {
        case .homework: return "作业"
        case .note: return "笔记"
        case .point: return "重点"
        }
    }
}

struct CourseNote: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var course: String
    var kind: NoteKind = .note
    var content: String
    var images: [String] = []
    var remindAt: Double? = nil // epoch ms
    var remindText: String = ""
    var done: Bool = false
    var createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var updatedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

enum StudySection: String, Codable, CaseIterable {
    case exam = "exam"
    case six = "six"
    case kaoyan = "kaoyan"

    var label: String {
        switch self {
        case .exam: return "考试"
        case .six: return "四六级"
        case .kaoyan: return "考研"
        }
    }
}

struct StudyNote: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var section: StudySection = .exam
    var title: String
    var content: String
    var images: [String] = []
    var done: Bool = false
    var pinned: Bool = false
    var createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var updatedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

// MARK: - Kaoyan Offline Database Models (matches assets/kaoyan/*.json)

struct KaoyanUnit: Codable, Hashable, Identifiable {
    let n: String // name
    let r: String // region
    let d: String // department
    let f: Int    // doubleFirstClass (0/1)
    let z: Int    // selfMarking 34所自划线 (0/1)
    let g: Int    // hasGraduateSchool (0/1)

    var id: String { "\(n)|\(r)" }
    var name: String { n }
    var region: String { r }
    var department: String { d }
    var doubleFirstClass: Bool { f == 1 }
    var selfMarking: Bool { z == 1 }
    var hasGraduateSchool: Bool { g == 1 }
}

struct KaoyanOffering: Codable, Hashable, Identifiable {
    let s: String  // school
    let c: String  // college
    let mc: String // majorCode
    let m: String  // majorName
    let d: String  // degreeType
    let r: String  // region
    let e: String  // enrollment (int or "")
    let p: String  // planned

    var id: String { "\(s)|\(c)|\(mc)|\(d)" }
    var school: String { s }
    var college: String { c }
    var majorCode: String { mc }
    var majorName: String { m }
    var degreeType: String { d }
    var region: String { r }
    var enrollmentInt: Int { Int(e) ?? 0 }

    enum CodingKeys: String, CodingKey {
        case s, c, mc, m, d, r, e, p
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        s = (try? box.decode(String.self, forKey: .s)) ?? ""
        c = (try? box.decode(String.self, forKey: .c)) ?? ""
        mc = (try? box.decode(String.self, forKey: .mc)) ?? ""
        m = (try? box.decode(String.self, forKey: .m)) ?? ""
        d = (try? box.decode(String.self, forKey: .d)) ?? ""
        r = (try? box.decode(String.self, forKey: .r)) ?? ""
        p = (try? box.decode(String.self, forKey: .p)) ?? ""
        if let intVal = try? box.decode(Int.self, forKey: .e) {
            e = String(intVal)
        } else {
            e = (try? box.decode(String.self, forKey: .e)) ?? ""
        }
    }
}

enum SchoolTier: String, Codable, CaseIterable {
    case c9 = "C9"
    case project985 = "985"
    case project211 = "211"
    case doubleFirst = "双一流"
    case regular = "普通院校"

    var weight: Int {
        switch self {
        case .c9: return 100
        case .project985: return 85
        case .project211: return 70
        case .doubleFirst: return 60
        case .regular: return 40
        }
    }

    static func parse(_ raw: String) -> SchoolTier {
        switch raw {
        case "C9": return .c9
        case "985": return .project985
        case "211": return .project211
        case "双一流": return .doubleFirst
        default: return .regular
        }
    }
}

struct KaoyanSchoolScore: Codable, Hashable, Identifiable {
    let i: String  // id
    let s: String  // name
    let p: String  // province
    let c: String  // city
    let t: String  // tierRaw
    let mc: String // majorCode
    let m: String  // majorName
    let sl: Int    // scoreLast
    let sp: Int    // scorePrev
    let q: Int     // quota
    let a: Int     // applicants
    let mt: Int    // mathRequired
    let tg: String // tags

    var id: String { i }
    var name: String { s }
    var province: String { p }
    var city: String { c }
    var tier: SchoolTier { SchoolTier.parse(t) }
    var majorCode: String { mc }
    var majorName: String { m }
    var scoreLast: Int { sl }
    var scorePrev: Int { sp }
    var quota: Int { q }
    var applicants: Int { a }
    var mathRequired: Bool { mt == 1 }
    var tagList: [String] {
        tg.replacingOccurrences(of: "，", with: ",")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
    var averageScore: Int {
        let vals = [sl, sp].filter { $0 > 0 }
        guard !vals.isEmpty else { return 0 }
        return vals.reduce(0, +) / vals.count
    }
    var admitRatio: Double {
        guard q > 0, a > 0 else { return 0 }
        return Double(a) / Double(q)
    }
}

enum KaoyanAmbition: String, Codable, CaseIterable {
    case reach = "冲刺名校"
    case match = "稳妥匹配"
    case safe = "保底上岸"
}

enum RecommendTier: String, CaseIterable {
    case reach = "冲刺"
    case match = "稳妥"
    case safe = "保底"
}

struct KaoyanProfile: Codable, Hashable {
    var undergraduateTier: SchoolTier = .regular
    var major: String = ""
    var region: String = ""
    var acceptMath: Bool = true
    var crossMajor: Bool = false
    var minQuota: Int = 0
    var ambition: KaoyanAmbition = .match
}

struct KaoyanRecommendation: Identifiable {
    var school: KaoyanSchoolScore
    var score: Int
    var tier: RecommendTier
    var reasons: [String]
    var id: String { school.id }
}

struct KaoyanPlanTask: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var stage: Int // 0..3
    var title: String
    var done: Bool = false
    var createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

struct KaoyanTarget: Codable, Hashable {
    var school: String = ""
    var major: String = ""
    var targetScore: Int = 360
    var examDate: String = "" // yyyy-MM-dd
}

struct KaoyanPlanState: Codable, Hashable {
    var tasks: [KaoyanPlanTask] = []
    var target: KaoyanTarget = KaoyanTarget()
}

// MARK: - Schedule Insights Bundle

struct InsightsBundle {
    var morningLessons: Int
    var afternoonLessons: Int
    var eveningLessons: Int
    var early8Days: Int
    var lateDays: Int
    var maxConsecutive: Int
    var awkwardGaps: Int
    var dailyLessons: [Int] // 7 entries Mon..Sun
    var deathDay: Int? // 1..7
    var happyDay: Int? // 1..7
    var totalSemesterPeriods: Int
    var todayPeriods: Int
    var dailyTuitionBurn: Double
    var perLessonCost: Double
    var healthIndex: Int // 0..100
    var prisonIndex: Int // 0..100
    var fragFreeCount: Int
    var shortFreeCount: Int
    var bigFreeCount: Int
    var typeCounts: [String: Int]
}
