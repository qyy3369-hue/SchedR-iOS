import Foundation

enum StatsCalculator {
    static func compute(
        schedule: CachedSchedule?,
        settings: AppSettings,
        adjustments: [CourseAdjustment],
        week: Int,
        today: Date = Date()
    ) -> InsightsBundle {
        let periods = settings.resolvedPeriodTimes()
        let pMap = Dictionary(uniqueKeysWithValues: periods.map { ($0.period, $0) })
        let weekSlots = EffectiveCourses.forWeek(schedule: schedule, settings: settings, adjustments: adjustments, week: week)
            .filter { !$0.suspended && !$0.movedAway }

        var morning = 0, afternoon = 0, evening = 0
        var daily = Array(repeating: 0, count: 7)
        var early8Set = Set<Int>()
        var lateSet = Set<Int>()
        var maxConsec = 0
        var awkwardGaps = 0
        var chain4Days = 0
        var prisonDays = 0
        var fragFree = 0, shortFree = 0, bigFree = 0
        var breakfastFreeDays = 0
        var nightFreeDays = 0
        var breathHalfDays = 0

        for d in 1...7 {
            let dayCourses = weekSlots.map(\.course).filter { $0.dayOfWeek == d }.sorted { $0.startPeriod < $1.startPeriod }
            var occupiedPeriods = Set<Int>()
            var hasAm = false, hasPm = false, hasEve = false

            for c in dayCourses {
                let span = max(1, c.endPeriod - c.startPeriod + 1)
                daily[d - 1] += span
                for p in c.startPeriod...c.endPeriod { occupiedPeriods.insert(p) }
                let startMin = pMap[c.startPeriod]?.startMinutes ?? 480
                if startMin < 12 * 60 {
                    morning += span; hasAm = true
                } else if startMin < 18 * 60 {
                    afternoon += span; hasPm = true
                } else {
                    evening += span; hasEve = true
                }
                if c.startPeriod == 1 { early8Set.insert(d) }
                if c.endPeriod >= 10 { lateSet.insert(d) }
            }

            if d <= 5 {
                if !occupiedPeriods.contains(1) { breakfastFreeDays += 1 }
                if !hasEve { nightFreeDays += 1 }
                if !hasAm { breathHalfDays += 1 }
                if !hasPm { breathHalfDays += 1 }
            }
            if hasAm && hasPm && daily[d - 1] >= 6 { prisonDays += 1 }

            // Consecutive & gaps
            let sortedP = occupiedPeriods.sorted()
            var cur = 0
            for i in 0..<sortedP.count {
                if i == 0 || sortedP[i] == sortedP[i - 1] + 1 {
                    cur += 1
                } else {
                    let gap = sortedP[i] - sortedP[i - 1] - 1
                    if gap == 1 { awkwardGaps += 1 }
                    cur = 1
                }
                maxConsec = max(maxConsec, cur)
            }
            if cur >= 4 { chain4Days += 1 }

            // Free blocks between classes
            if dayCourses.count >= 2 {
                for i in 0..<(dayCourses.count - 1) {
                    let endM = pMap[dayCourses[i].endPeriod]?.endMinutes ?? 0
                    let nextM = pMap[dayCourses[i + 1].startPeriod]?.startMinutes ?? 0
                    let gapM = nextM - endM
                    if gapM > 0 {
                        if gapM <= 30 { fragFree += 1 }
                        else if gapM <= 120 { shortFree += 1 }
                        else { bigFree += 1 }
                    }
                }
            }
        }

        let deathDay = daily.enumerated().max(by: { $0.element < $1.element }).flatMap { $0.element > 0 ? $0.offset + 1 : nil }
        let happyDay = daily.prefix(5).enumerated().min(by: { $0.element < $1.element }).map { $0.offset + 1 }

        // Semester totals & tuition burn
        let allCourses = EffectiveCourses.allCombined(schedule: schedule, settings: settings)
        var totalSemesterPeriods = 0
        var typeCounts: [String: Int] = ["major": 0, "pub": 0, "ele": 0, "exp": 0]
        var seenCourseNames = Set<String>()
        for c in allCourses {
            let span = max(1, c.endPeriod - c.startPeriod + 1)
            let wCount = max(1, c.weeks.count)
            totalSemesterPeriods += span * wCount
            if !seenCourseNames.contains(c.name) {
                seenCourseNames.insert(c.name)
                let t = settings.courseMeta[c.name]?.type ?? CourseMeta.inferType(for: c.name)
                typeCounts[t, default: 0] += 1
            }
        }

        let todayIso = TermCalculator.isoWeekday(today)
        let todayPeriods = daily[max(0, min(6, todayIso - 1))]
        let semesterTuition = Double(settings.tuitionFee) / 2.0
        let perLesson = totalSemesterPeriods > 0 ? (semesterTuition / Double(totalSemesterPeriods)) : 0
        let todayBurn = perLesson * Double(todayPeriods)

        // Health Index (0..100): breakfast 35 + night 35 + breath half-days 30
        let health = min(100, max(0,
            Int(round(Double(breakfastFreeDays) / 5.0 * 35.0))
            + Int(round(Double(nightFreeDays) / 5.0 * 35.0))
            + Int(round(Double(min(breathHalfDays, 6)) / 6.0 * 30.0))
        ))

        // Prison Index (0..100)
        let prison = min(100, max(0,
            Int(round(Double(min(chain4Days, 5)) / 5.0 * 40.0))
            + Int(round(Double(min(maxConsec, 8)) / 8.0 * 35.0))
            + Int(round(Double(min(prisonDays, 5)) / 5.0 * 25.0))
        ))

        return InsightsBundle(
            morningLessons: morning,
            afternoonLessons: afternoon,
            eveningLessons: evening,
            early8Days: early8Set.count,
            lateDays: lateSet.count,
            maxConsecutive: maxConsec,
            awkwardGaps: awkwardGaps,
            dailyLessons: daily,
            deathDay: deathDay,
            happyDay: happyDay,
            totalSemesterPeriods: totalSemesterPeriods,
            todayPeriods: todayPeriods,
            dailyTuitionBurn: todayBurn,
            perLessonCost: perLesson,
            healthIndex: health,
            prisonIndex: prison,
            fragFreeCount: fragFree,
            shortFreeCount: shortFree,
            bigFreeCount: bigFree,
            typeCounts: typeCounts
        )
    }
}

// MARK: - Kaoyan Offline Repository & Recommendation Engine

final class KaoyanRepository {
    static let shared = KaoyanRepository()

    private(set) lazy var units: [KaoyanUnit] = loadAsset("units", fallback: [])
    private(set) lazy var offerings: [KaoyanOffering] = loadAsset("offerings", fallback: [])
    private(set) lazy var schoolScores: [KaoyanSchoolScore] = loadAsset("schools", fallback: [])

    private func loadAsset<T: Decodable>(_ name: String, fallback: T) -> T {
        let urls = [
            Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "kaoyan"),
            Bundle.main.url(forResource: name, withExtension: "json")
        ].compactMap { $0 }
        for url in urls {
            if let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode(T.self, from: data) {
                return decoded
            }
        }
        return fallback
    }

    func searchUnits(keyword: String, onlyDoubleFirst: Bool) -> [KaoyanUnit] {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return units.filter { u in
            if onlyDoubleFirst && !u.doubleFirstClass { return false }
            if q.isEmpty { return true }
            return u.name.lowercased().contains(q) || u.region.lowercased().contains(q) || u.department.lowercased().contains(q)
        }.sorted { a, b in
            if a.z != b.z { return a.z > b.z }
            if a.f != b.f { return a.f > b.f }
            if a.g != b.g { return a.g > b.g }
            return a.name < b.name
        }
    }

    func searchOfferings(keyword: String, onlyDoubleFirst: Bool) -> [KaoyanOffering] {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let unitMap = Dictionary(uniqueKeysWithValues: units.map { ($0.name, $0) })
        return offerings.filter { o in
            if onlyDoubleFirst && !(unitMap[o.school]?.doubleFirstClass ?? false) { return false }
            if q.isEmpty { return true }
            return o.school.lowercased().contains(q)
                || o.majorName.lowercased().contains(q)
                || o.majorCode.contains(q)
                || o.region.lowercased().contains(q)
                || o.college.lowercased().contains(q)
        }.sorted { a, b in
            let ua = unitMap[a.school], ub = unitMap[b.school]
            if (ua?.z ?? 0) != (ub?.z ?? 0) { return (ua?.z ?? 0) > (ub?.z ?? 0) }
            if (ua?.f ?? 0) != (ub?.f ?? 0) { return (ua?.f ?? 0) > (ub?.f ?? 0) }
            if a.enrollmentInt != b.enrollmentInt { return a.enrollmentInt > b.enrollmentInt }
            return a.school < b.school
        }
    }

    func searchScores(keyword: String, tier: SchoolTier?, province: String) -> [KaoyanSchoolScore] {
        let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return schoolScores.filter { s in
            if let t = tier, s.tier != t { return false }
            if !province.isEmpty && s.province != province { return false }
            if q.isEmpty { return true }
            return s.name.lowercased().contains(q)
                || s.majorName.lowercased().contains(q)
                || s.province.lowercased().contains(q)
                || s.majorCode.hasPrefix(q)
        }.sorted { a, b in
            if a.tier.weight != b.tier.weight { return a.tier.weight > b.tier.weight }
            if a.quota != b.quota { return a.quota > b.quota }
            return a.name < b.name
        }
    }

    func recommend(profile: KaoyanProfile, limit: Int = 60) -> [KaoyanRecommendation] {
        let scored = schoolScores.map { s -> KaoyanRecommendation in
            var total = 50
            var reasons: [String] = []

            let major = profile.major.trimmingCharacters(in: .whitespaces)
            if !major.isEmpty {
                if s.majorName.localizedCaseInsensitiveContains(major) || s.majorCode.hasPrefix(major) {
                    total += 15; reasons.append("专业对口")
                } else {
                    total -= 20; reasons.append("专业不对口")
                }
            }

            let region = profile.region.trimmingCharacters(in: .whitespaces)
            if region.isEmpty {
                reasons.append("地区不限")
            } else if s.province.localizedCaseInsensitiveContains(region) || s.city.localizedCaseInsensitiveContains(region) {
                total += 10; reasons.append("位于意向地区")
            } else {
                total -= 10; reasons.append("不在意向地区")
            }

            let gap = s.tier.weight - profile.undergraduateTier.weight
            switch profile.ambition {
            case .reach:
                if gap < 0 { total -= 12 }
                else if gap <= 15 { total -= 5 }
                else if gap <= 45 { total += 8; reasons.append("梯度适合冲刺") }
                else { total -= 12 }
            case .safe:
                if gap <= -30 { total += 10; reasons.append("稳妥保底") }
                else if gap <= 0 { total += 5; reasons.append("层次稳妥") }
                else { total -= 15 }
            case .match:
                if gap >= -15 && gap <= 15 { total += 10; reasons.append("层次匹配") }
                else if gap > 15 && gap <= 35 { total -= 5 }
                else if gap > 35 { total -= 12 }
                else { total += 6 }
            }

            if !profile.acceptMath && s.mathRequired {
                total -= 20; reasons.append("该专业需要考数学")
            }

            if s.quota <= 0 {
                total -= 12; reasons.append("招生人数未收录")
            } else if profile.minQuota > 0 && s.quota < profile.minQuota {
                total -= 12; reasons.append("招生人数低于期望")
            } else if s.quota >= 30 {
                total += 8; reasons.append("招生规模较大")
            }

            if s.admitRatio > 0 {
                if s.admitRatio <= 3.0 {
                    total += 10; reasons.append("报录比友好")
                } else if s.admitRatio >= 6.0 {
                    total -= 10; reasons.append("报录比偏高")
                }
            }

            let finalScore = min(100, max(0, total))
            let aboveUndergrad = s.tier.weight > profile.undergraduateTier.weight
            let tier: RecommendTier
            if finalScore < 55 || !aboveUndergrad {
                tier = finalScore >= 38 ? .match : .safe
            } else {
                tier = .reach
            }
            return KaoyanRecommendation(school: s, score: finalScore, tier: tier, reasons: reasons)
        }

        let tierRank: [RecommendTier: Int] = [.reach: 0, .match: 1, .safe: 2]
        return Array(scored.sorted { a, b in
            if tierRank[a.tier] != tierRank[b.tier] { return (tierRank[a.tier] ?? 9) < (tierRank[b.tier] ?? 9) }
            return a.score > b.score
        }.prefix(limit))
    }

    static func defaultKaoyanPlan() -> KaoyanPlanState {
        let stageTasks: [(Int, String)] = [
            (0, "确定目标院校与专业方向"),
            (0, "完成英语核心词汇一轮背诵"),
            (0, "数学/专业课基础教材一轮通读"),
            (0, "整理近 3 年目标院校真题与参考书"),
            (0, "搭建错题本与每周复盘节奏"),
            (1, "英语阅读真题精读（近 10 年）"),
            (1, "数学/专业课强化专题刷题"),
            (1, "政治马原与史纲框架梳理"),
            (1, "建立核心题型解题模板"),
            (1, "完成第一次全真阶段模考"),
            (2, "近 15 年真题二刷与高频错题清零"),
            (2, "英语大小作文模板打磨与默写"),
            (2, "政治选择题刷题（肖1000/腿姐）"),
            (2, "专业课核心知识点背诵二轮"),
            (3, "肖四/肖八主观题重点背诵"),
            (3, "按考试时间完成 3 次全真模考"),
            (3, "核对准考证与考场交通住宿"),
            (3, "考前作息调整与错题最后浏览")
        ]
        let tasks = stageTasks.map { KaoyanPlanTask(stage: $0.0, title: $0.1) }
        return KaoyanPlanState(tasks: tasks, target: KaoyanTarget(examDate: defaultExamDateISO()))
    }

    static func defaultExamDateISO(from today: Date = Date()) -> String {
        let cal = Calendar(identifier: .gregorian)
        let year = cal.component(.year, from: today)
        func thirdSaturdayOfDecember(_ y: Int) -> Date {
            let dec1 = cal.date(from: DateComponents(year: y, month: 12, day: 1)) ?? today
            let wd = cal.component(.weekday, from: dec1) // 7 = Saturday
            let firstSatOffset = (7 - wd + 7) % 7
            let day = 1 + firstSatOffset + 14
            return cal.date(from: DateComponents(year: y, month: 12, day: day)) ?? today
        }
        let d1 = thirdSaturdayOfDecember(year)
        let chosen = d1 >= cal.startOfDay(for: today) ? d1 : thirdSaturdayOfDecember(year + 1)
        return DateFormatters.isoDay.string(from: chosen)
    }
}
