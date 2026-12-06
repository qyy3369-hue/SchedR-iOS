import Foundation
import UserNotifications

enum LocalNotifier {
    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            return false
        }
    }

    /// Reschedules rolling local notifications for upcoming classes (next 7 days)
    /// and course notes, staying safely within iOS's 64 pending notifications cap.
    static func syncAll(
        settings: AppSettings,
        schedule: CachedSchedule?,
        adjustments: [CourseAdjustment],
        notes: [CourseNote]
    ) {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()

        var requests: [UNNotificationRequest] = []
        let now = Date()
        let cal = Calendar.current

        // 1. Course Note reminders (high priority, reserve up to 16 slots)
        let pendingNotes = notes
            .filter { !$0.done && ($0.remindAt ?? 0) > now.timeIntervalSince1970 * 1000 }
            .sorted { ($0.remindAt ?? 0) < ($1.remindAt ?? 0) }
            .prefix(16)

        for note in pendingNotes {
            guard let ms = note.remindAt else { continue }
            let fireDate = Date(timeIntervalSince1970: ms / 1000.0)
            let content = UNMutableNotificationContent()
            content.title = "课程便签 · \(note.course)"
            content.body = note.remindText.isEmpty ? note.content : note.remindText
            content.sound = .default
            let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            requests.append(UNNotificationRequest(identifier: "note-\(note.id)", content: content, trigger: trigger))
        }

        // 2. Class reminders (next 7 days, capped to stay <= 60 total)
        if settings.classReminderEnabled, let schedule = schedule {
            let termStart = settings.effectiveTermStart(xnm: schedule.xnm, term: schedule.term)
            let periods = settings.resolvedPeriodTimes()
            let periodMap = Dictionary(uniqueKeysWithValues: periods.map { ($0.period, $0) })
            let advance = max(1, settings.classReminderAdvanceMinutes)

            for dayOffset in 0..<7 {
                guard let dayDate = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: now)) else { continue }
                let week = TermCalculator.weekOf(termStart: termStart, date: dayDate)
                guard week >= 1 && week <= settings.termWeeks else { continue }
                let isoWeekday = TermCalculator.isoWeekday(dayDate)
                let slots = EffectiveCourses.forWeek(
                    schedule: schedule,
                    settings: settings,
                    adjustments: adjustments,
                    week: week
                ).filter { $0.course.dayOfWeek == isoWeekday && !$0.suspended && !$0.movedAway }

                for slot in slots {
                    guard let startP = periodMap[slot.course.startPeriod],
                          let endP = periodMap[slot.course.endPeriod] else { continue }

                    if settings.classReminderBefore {
                        if let startDt = cal.date(bySettingHour: startP.startHour, minute: startP.startMinute, second: 0, of: dayDate),
                           let fireDt = cal.date(byAdding: .minute, value: -advance, to: startDt),
                           fireDt > now, requests.count < 58 {
                            let content = UNMutableNotificationContent()
                            content.title = "\(advance)分钟后上课 · \(slot.course.name)"
                            content.body = "\(startP.startText)-\(endP.endText) \(slot.course.place.isEmpty ? "" : "· \(slot.course.place)")"
                            content.sound = .default
                            let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fireDt)
                            requests.append(UNNotificationRequest(
                                identifier: "cls-pre-\(dayOffset)-\(slot.course.stableKey)",
                                content: content,
                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                            ))
                        }
                    }

                    if settings.classReminderOnStart {
                        if let fireDt = cal.date(bySettingHour: startP.startHour, minute: startP.startMinute, second: 0, of: dayDate),
                           fireDt > now, requests.count < 58 {
                            let content = UNMutableNotificationContent()
                            content.title = "正在上课 · \(slot.course.name)"
                            content.body = slot.course.place.isEmpty ? "\(startP.startText)-\(endP.endText)" : "教室：\(slot.course.place)"
                            content.sound = .default
                            let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fireDt)
                            requests.append(UNNotificationRequest(
                                identifier: "cls-start-\(dayOffset)-\(slot.course.stableKey)",
                                content: content,
                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                            ))
                        }
                    }

                    if settings.classReminderOnEnd {
                        if let fireDt = cal.date(bySettingHour: endP.endHour, minute: endP.endMinute, second: 0, of: dayDate),
                           fireDt > now, requests.count < 58 {
                            let content = UNMutableNotificationContent()
                            content.title = "下课啦 · \(slot.course.name)"
                            content.body = "本节课程已结束，记得收拾物品"
                            content.sound = .default
                            let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fireDt)
                            requests.append(UNNotificationRequest(
                                identifier: "cls-end-\(dayOffset)-\(slot.course.stableKey)",
                                content: content,
                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                            ))
                        }
                    }
                }
            }
        }

        for req in requests {
            center.add(req)
        }
    }

    static func sendImmediate(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}
