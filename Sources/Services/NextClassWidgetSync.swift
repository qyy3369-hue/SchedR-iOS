import Foundation
import WidgetKit

enum NextClassWidgetSync {
    static func publish(settings: AppSettings, schedule: CachedSchedule?, adjustments: [CourseAdjustment]) {
        let snapshot = makeSnapshot(settings: settings, schedule: schedule, adjustments: adjustments)
        do {
            if try WidgetStorage.write(snapshot, to: NextClassSnapshot.storageURL()) {
                WidgetCenter.shared.reloadTimelines(ofKind: NextClassSnapshot.widgetKind)
            }
        } catch {
            NSLog("SchedR: could not update the next class widget data: %@", error.localizedDescription)
        }
    }

    static func makeSnapshot(
        settings: AppSettings, schedule: CachedSchedule?, adjustments: [CourseAdjustment], now: Date = Date()
    ) -> NextClassSnapshot {
        let term = schedule.map { TermSpec(xnm: $0.xnm, term: $0.term) } ?? TermCalculator.autoTerm(for: now)
        let termStart = settings.effectiveTermStart(xnm: term.xnm, term: term.term)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let firstWeek = TermCalculator.weekOf(termStart: termStart, date: today)
        guard firstWeek <= settings.termWeeks else { return NextClassSnapshot(classes: []) }
        let periods = Dictionary(settings.resolvedPeriodTimes().map { ($0.period, $0) }, uniquingKeysWith: { first, _ in first })

        var classes: [WidgetClass] = []
        for week in firstWeek...settings.termWeeks {
            let weekStart = TermCalculator.weekStart(termStart: termStart, week: week)
            let slots = EffectiveCourses.forWeek(schedule: schedule, settings: settings, adjustments: adjustments, week: week)
            for slot in slots where !slot.suspended && !slot.movedAway {
                let course = slot.course
                guard (1...7).contains(course.dayOfWeek),
                      let day = calendar.date(byAdding: .day, value: course.dayOfWeek - 1, to: weekStart), day >= today,
                      let time = course.timing(on: day, periods: periods, calendar: calendar) else { continue }
                classes.append(WidgetClass(name: course.name, place: course.place, startsAt: time.start))
            }
        }
        return NextClassSnapshot(classes: classes.sorted { ($0.startsAt, $0.name, $0.place) < ($1.startsAt, $1.name, $1.place) })
    }
}
