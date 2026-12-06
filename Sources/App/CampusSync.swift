import Foundation
import BackgroundTasks
import WidgetKit

extension AppState {
    static let courseRefreshTaskID = "com.schedule.rachelding.ios.course-refresh"

    func refreshTimetable() async {
        if usesCourseCalendar { await connectCourseCalendar() }
        else { await syncFromURP(.schedule) }
    }

    func connectCourseCalendar(choose: Bool = false) async {
        do {
            guard try await campusEventStore.requestRead(.event) else { throw CampusSourceError.calendarPermission }
            courseCalendarChoices = campusEventStore.courseCalendars()
            if !choose && !usesCourseCalendar {
                let matches = courseCalendarChoices.filter { $0.title == "课程表" }
                if matches.count == 1, let match = matches.first {
                    chooseCourseCalendar(match)
                    return
                }
            }
            syncCourseCalendar()
            if choose || !usesCourseCalendar || courseCalendarError != nil {
                showCourseCalendarPicker = true
            } else {
                showToast("已同步课程日历")
            }
        } catch {
            courseCalendarError = error.localizedDescription
            showToast(error.localizedDescription)
        }
    }

    func chooseCourseCalendar(_ choice: CourseCalendarChoice) {
        settings.courseCalendarID = choice.id
        saveSettings()
        scheduleCampusRefresh()
        showCourseCalendarPicker = false
        if courseCalendarError == nil { showToast("已连接「\(choice.title)」日历") }
    }

    func useSchoolTimetable() {
        settings.courseCalendarID = nil
        calendarCourses = nil
        courseCalendarError = nil
        if !campusEventStore.canRead(.reminder) {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.courseRefreshTaskID)
        }
        saveSettings()
        showCourseCalendarPicker = false
    }

    func scheduleCampusRefresh() {
        guard (usesCourseCalendar && campusEventStore.canRead(.event)) || campusEventStore.canRead(.reminder) else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.courseRefreshTaskID)
        request.earliestBeginDate = Date().addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func refreshCampusInBackground() async {
        scheduleCampusRefresh()
        syncCourseCalendar()
        await refreshExamReminders(interactive: false)
    }

    @discardableResult
    func syncCourseCalendar() -> Bool {
        guard let id = settings.courseCalendarID else { return false }
        guard campusEventStore.canRead(.event) else {
            courseCalendarError = CampusSourceError.calendarPermission.localizedDescription
            if calendarCourses != nil {
                calendarCourses = nil
                resyncNotifications()
                return true
            }
            return false
        }
        let term = currentTerm
        let start = settings.effectiveTermStart(xnm: term.xnm, term: term.term)
        do {
            let courses = try campusEventStore.courses(calendarID: id, termStart: start, weeks: max(1, settings.termWeeks),
                                                       periods: settings.resolvedPeriodTimes())
            let snapshot = CachedSchedule(xnm: term.xnm, term: term.term, fetchedAt: 0, courses: courses, usesCalendar: true)
            courseCalendarError = nil
            if snapshot != calendarCourses {
                calendarCourses = snapshot
                resyncNotifications()
                return true
            }
        } catch {
            courseCalendarError = error.localizedDescription
            if calendarCourses != nil {
                calendarCourses = nil
                resyncNotifications()
                return true
            }
        }
        return false
    }

    func refreshExamReminders(interactive: Bool = true) async {
        guard !refreshingExamReminders else { return }
        refreshingExamReminders = true
        defer { refreshingExamReminders = false }
        do {
            if interactive {
                guard try await campusEventStore.requestRead(.reminder) else { throw CampusSourceError.remindersPermission }
            } else {
                guard campusEventStore.canRead(.reminder) else {
                    examReminders = []
                    hasResolvedExamReminders = true
                    publishExamWidget()
                    return
                }
            }
            let items = try await campusEventStore.examReminders()
            guard campusEventStore.canRead(.reminder) else { throw CampusSourceError.remindersPermission }
            examReminders = items
            examReminderError = nil
            hasResolvedExamReminders = true
            publishExamWidget()
            if interactive { showToast("已同步「考试」中的 \(items.count) 项提醒") }
        } catch {
            examReminderError = error.localizedDescription
            if let sourceError = error as? CampusSourceError, sourceError != .remindersUnavailable {
                examReminders = []
                hasResolvedExamReminders = true
                publishExamWidget()
            }
        }
    }

    func publishExamWidget() {
        guard hasResolvedExamReminders else { return }
        let now = Date()
        let today = Calendar.current.startOfDay(for: now)
        let exams = ExamCountdown.merge(reminders: examReminders, official: examsSnapshot.items, today: now)
            .compactMap { exam -> WidgetExam? in
                guard let date = exam.date, date >= today else { return nil }
                return WidgetExam(title: exam.title, date: date)
            }
        let needsSync = !campusEventStore.canRead(.reminder) || examReminderError == CampusSourceError.examListMissing.localizedDescription
        let snapshot = ExamWidgetSnapshot(exams: exams, showsSyncPrompt: needsSync)
        do {
            if try WidgetStorage.write(snapshot, to: ExamWidgetSnapshot.url) {
                WidgetCenter.shared.reloadTimelines(ofKind: ExamWidgetSnapshot.kind)
            }
        } catch {
            NSLog("SchedR: could not update the exam countdown widget: %@", error.localizedDescription)
        }
    }
}
