import Foundation

enum TermCalculator {
    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    static func clockTime(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    static func clockTime(_ date: Date) -> String { clockTime(minuteOfDay(date)) }

    static func timeRange(_ interval: DateInterval) -> String {
        "\(clockTime(interval.start))–\(clockTime(interval.end))"
    }

    static func autoTerm(for date: Date = Date()) -> TermSpec {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month], from: date)
        let year = comps.year ?? 2026
        let month = comps.month ?? 9
        if month >= 9 {
            return TermSpec(xnm: year, term: 1)
        } else if month >= 3 {
            return TermSpec(xnm: year - 1, term: 2)
        } else {
            return TermSpec(xnm: year - 1, term: 1)
        }
    }

    static func defaultTermStart(xnm: Int, term: Int) -> Date {
        let cal = Calendar(identifier: .gregorian)
        let baseComps: DateComponents
        if term == 2 {
            baseComps = DateComponents(year: xnm + 1, month: 2, day: 23)
        } else if term == 3 {
            baseComps = DateComponents(year: xnm + 1, month: 6, day: 1)
        } else {
            baseComps = DateComponents(year: xnm, month: 8, day: 26)
        }
        let anchor = cal.date(from: baseComps) ?? Date()
        // First Monday on or after anchor
        let wd = isoWeekday(anchor) // 1=Mon..7=Sun
        let delta = (wd == 1) ? 0 : (8 - wd)
        return cal.date(byAdding: .day, value: delta, to: anchor) ?? anchor
    }

    /// 1 = Monday ... 7 = Sunday
    static func isoWeekday(_ date: Date) -> Int {
        let wd = Calendar(identifier: .gregorian).component(.weekday, from: date)
        return wd == 1 ? 7 : wd - 1
    }

    static func weekOf(termStart: Date, date: Date = Date()) -> Int {
        let cal = Calendar(identifier: .gregorian)
        let start = cal.startOfDay(for: termStart)
        let target = cal.startOfDay(for: date)
        let days = cal.dateComponents([.day], from: start, to: target).day ?? 0
        if days < 0 { return 1 }
        return (days / 7) + 1
    }

    static func weekStart(termStart: Date, week: Int) -> Date {
        let cal = Calendar(identifier: .gregorian)
        let offset = max(0, (week - 1) * 7)
        return cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: termStart)) ?? termStart
    }

    static func weekdayName(_ day: Int) -> String {
        switch day {
        case 1: return "周一"
        case 2: return "周二"
        case 3: return "周三"
        case 4: return "周四"
        case 5: return "周五"
        case 6: return "周六"
        case 7: return "周日"
        default: return "周\(day)"
        }
    }
}

enum CourseMerge {
    /// Merge identical slots by unioning weeks, then merge adjacent periods (b.start == a.end + 1).
    static func normalizeAndMerge(_ raw: [CourseBlock]) -> [CourseBlock] {
        // 1. Merge identical (name|day|start|end|place|teacher)
        var bySlot: [String: CourseBlock] = [:]
        var order: [String] = []
        for c in raw {
            let key = "\(c.name)|\(c.dayOfWeek)|\(c.startPeriod)|\(c.endPeriod)|\(c.place)|\(c.teacher)"
            if var existing = bySlot[key] {
                let mergedWeeks = Array(Set(existing.weeks + c.weeks)).sorted()
                existing.weeks = mergedWeeks
                if existing.weeksText.isEmpty { existing.weeksText = c.weeksText }
                bySlot[key] = existing
            } else {
                var copy = c
                copy.weeks = Array(Set(c.weeks)).sorted()
                bySlot[key] = copy
                order.append(key)
            }
        }
        let deduped = order.compactMap { bySlot[$0] }

        // 2. Group by (name, day, place, teacher, campus, weeks, isOneOff) and merge contiguous periods
        struct GroupKey: Hashable {
            let name: String
            let day: Int
            let place: String
            let teacher: String
            let campus: String
            let weeks: [Int]
            let isOneOff: Bool
        }
        var grouped: [GroupKey: [CourseBlock]] = [:]
        for c in deduped {
            let gk = GroupKey(name: c.name, day: c.dayOfWeek, place: c.place, teacher: c.teacher, campus: c.campus, weeks: c.weeks, isOneOff: c.isOneOff)
            grouped[gk, default: []].append(c)
        }

        var result: [CourseBlock] = []
        for (_, list) in grouped {
            let sorted = list.sorted { $0.startPeriod < $1.startPeriod }
            for item in sorted {
                if var last = result.last,
                   last.name == item.name,
                   last.dayOfWeek == item.dayOfWeek,
                   last.place == item.place,
                   last.teacher == item.teacher,
                   last.weeks == item.weeks,
                   last.isOneOff == item.isOneOff,
                   item.startPeriod <= last.endPeriod + 1 {
                    last.endPeriod = max(last.endPeriod, item.endPeriod)
                    result[result.count - 1] = last
                } else {
                    result.append(item)
                }
            }
        }
        return result.sorted {
            if $0.dayOfWeek != $1.dayOfWeek { return $0.dayOfWeek < $1.dayOfWeek }
            if $0.startPeriod != $1.startPeriod { return $0.startPeriod < $1.startPeriod }
            return $0.name < $1.name
        }
    }
}

enum EffectiveCourses {
    static func allCombined(schedule: CachedSchedule?, settings: AppSettings) -> [CourseBlock] {
        if let schedule, schedule.usesCalendar == true { return schedule.courses }
        let base = schedule?.courses ?? []
        let custom = settings.customCourses.map { $0.toCourseBlock() }
        let hidden = Set(settings.hiddenCourses)
        return (base + custom).compactMap { c in
            if hidden.contains(c.stableKey) { return nil }
            var copy = c
            if let override = settings.nameOverrides[c.name], !override.isEmpty {
                copy.name = override
            }
            return copy
        }
    }

    static func forWeek(
        schedule: CachedSchedule?,
        settings: AppSettings,
        adjustments: [CourseAdjustment],
        week: Int,
        includeNonCurrent: Bool = false
    ) -> [ScheduleSlot] {
        let all = allCombined(schedule: schedule, settings: settings)
        if schedule?.usesCalendar == true {
            return all.filter { $0.weeks.contains(week) }.map { ScheduleSlot(course: $0) }
        }
        let weekAdj = adjustments.filter { $0.week == week }
        let adjByKey = Dictionary(grouping: weekAdj, by: { $0.courseKey })

        var slots: [ScheduleSlot] = []
        for c in all {
            let inWeek = c.weeks.isEmpty || c.weeks.contains(week)
            if !inWeek && !includeNonCurrent { continue }
            if inWeek, let adjs = adjByKey[c.stableKey], let adj = adjs.last {
                if adj.kind == "suspend" {
                    slots.append(ScheduleSlot(course: c, suspended: true, movedAway: false))
                } else if adj.kind == "move" {
                    let targetText = "\(TermCalculator.weekdayName(adj.targetDayOfWeek)) 第\(adj.targetStartPeriod)-\(adj.targetEndPeriod)节"
                    slots.append(ScheduleSlot(course: c, suspended: false, movedAway: true, movedToText: targetText))
                    var moved = c
                    moved.dayOfWeek = adj.targetDayOfWeek
                    moved.startPeriod = adj.targetStartPeriod
                    moved.endPeriod = adj.targetEndPeriod
                    if !adj.targetPlace.isEmpty { moved.place = adj.targetPlace }
                    moved.isOneOff = true
                    moved.weeks = [week]
                    slots.append(ScheduleSlot(course: moved))
                }
            } else {
                slots.append(ScheduleSlot(course: c))
            }
        }
        return slots.sorted {
            if $0.course.dayOfWeek != $1.course.dayOfWeek { return $0.course.dayOfWeek < $1.course.dayOfWeek }
            return $0.course.startPeriod < $1.course.startPeriod
        }
    }
}

enum ScheduleDiff {
    static func computeChanges(old: [CourseBlock], new: [CourseBlock]) -> [CourseChange] {
        guard !old.isEmpty else { return [] }
        let oldByName = Dictionary(grouping: old, by: { $0.name })
        let newByName = Dictionary(grouping: new, by: { $0.name })
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        var changes: [CourseChange] = []

        for (name, newList) in newByName {
            if let oldList = oldByName[name] {
                let oldSig = Set(oldList.map { "\($0.dayOfWeek)|\($0.startPeriod)-\($0.endPeriod)|\($0.place)" })
                let newSig = Set(newList.map { "\($0.dayOfWeek)|\($0.startPeriod)-\($0.endPeriod)|\($0.place)" })
                if oldSig != newSig {
                    let detail = newList.map { "\(TermCalculator.weekdayName($0.dayOfWeek)) 第\($0.startPeriod)-\($0.endPeriod)节 \($0.place)" }.joined(separator: "；")
                    changes.append(CourseChange(type: "changed", course: name, detail: "调整为：\(detail)", detectedAt: now))
                }
            } else {
                let detail = newList.map { "\(TermCalculator.weekdayName($0.dayOfWeek)) 第\($0.startPeriod)-\($0.endPeriod)节 \($0.place)" }.joined(separator: "；")
                changes.append(CourseChange(type: "added", course: name, detail: "新增排课：\(detail)", detectedAt: now))
            }
        }
        for (name, _) in oldByName where newByName[name] == nil {
            changes.append(CourseChange(type: "removed", course: name, detail: "该课程已从当前课表中移除", detectedAt: now))
        }
        return changes
    }
}
