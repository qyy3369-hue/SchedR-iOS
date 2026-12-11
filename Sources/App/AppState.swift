import Foundation
import SwiftUI

enum AppRoute: Identifiable, Hashable {
    case express(initialTab: Int)
    case freeClassroom
    case power
    case seat
    case friends(focusId: String?)
    case chaoxing
    case homework

    var id: String {
        switch self {
        case .express(let t): return "express-\(t)"
        case .freeClassroom: return "free_classroom"
        case .power: return "power"
        case .seat: return "seat"
        case .friends(let f): return "friends-\(f ?? "")"
        case .chaoxing: return "chaoxing"
        case .homework: return "homework"
        }
    }
}

enum URPSyncTarget: Hashable {
    case schedule, scores, exams

    var name: String {
        switch self {
        case .schedule: return "课表"
        case .scores: return "成绩"
        case .exams: return "考试安排"
        }
    }
}

struct URPVerificationRequest: Identifiable {
    let id = UUID()
    let account: String
    let client: URPClient
}

@MainActor
final class AppState: ObservableObject {
    // Core persistent state
    @Published var settings: AppSettings
    @Published var schedule: CachedSchedule?
    @Published var adjustments: [CourseAdjustment]
    @Published var changes: [CourseChange]
    @Published var courseNotes: [CourseNote]
    @Published var studyNotes: [StudyNote]
    @Published var scoresSnapshot: ScoresSnapshot
    @Published var examsSnapshot: ExamsSnapshot {
        didSet { publishExamWidget() }
    }
    @Published var calendarCourses: CachedSchedule?
    @Published var courseCalendarChoices: [CourseCalendarChoice] = []
    @Published var courseCalendarError: String?
    @Published var showCourseCalendarPicker = false
    @Published var examReminders: [ExamReminder] = []
    @Published var examReminderError: String?
    @Published var refreshingExamReminders = false
    var hasResolvedExamReminders = false
    let campusEventStore = CampusEventStore()
    @Published var holidays: [HolidayDay]
    @Published var weather: WeatherNow?
    @Published var friends: [FriendRecord]
    @Published var powerState: PowerAccountState
    @Published var lightPowerHistory: [PowerHistoryPoint]
    @Published var airPowerHistory: [PowerHistoryPoint]
    @Published var chaoxingData: ChaoxingLocalData
    @Published var ujingData: UJingLocalData
    @Published var kaoyanProfile: KaoyanProfile
    @Published var kaoyanPlan: KaoyanPlanState

    // Navigation & transient UI state
    @Published var selectedTab: TabItemID = .schedule
    @Published var studySubTab: Int = 0 // 0=成绩 1=考试 2=四六级 3=考研 4=洞察
    @Published var agendaPath: [AppRoute] = []
    @Published var schedulePath: [AppRoute] = []
    @Published var ujingPath: [AppRoute] = []
    @Published var studyPath: [AppRoute] = []
    @Published var profilePath: [AppRoute] = []
    @Published var showToolsSheet: Bool = false
    @Published var selectedWeek: Int = 1
    @Published private(set) var activeURPSync: URPSyncTarget?
    @Published private(set) var urpVerification: URPVerificationRequest?
    @Published private(set) var urpVerificationVersion: Int = 0

    var isSyncingURP: Bool { activeURPSync == .schedule }
    @Published var toastMessage: String? = nil
    @Published var pendingUpdate: UpdateInfo? = nil

    func pushRoute(_ route: AppRoute) {
        switch selectedTab {
        case .schedule:
            if agendaPath.last != route { agendaPath.append(route) }
        case .course:
            if schedulePath.last != route { schedulePath.append(route) }
        case .ujing:
            if ujingPath.last != route { ujingPath.append(route) }
        case .study:
            if studyPath.last != route { studyPath.append(route) }
        case .profile:
            if profilePath.last != route { profilePath.append(route) }
        }
    }

    private var cachedURPClient: URPClient?
    private var cachedURPBaseURL: String = ""
    private var urpSyncTask: Task<Void, Never>?
    private var pendingURPSyncs: [URPSyncTarget] = []

    var urpClient: URPClient {
        let normalized = URPClient.normalizeBaseURL(settings.baseUrl)
        if let existing = cachedURPClient,
           cachedURPBaseURL == normalized || existing.baseURL == normalized {
            return existing
        }
        let client = URPClient(baseURL: normalized)
        cachedURPClient = client
        cachedURPBaseURL = normalized
        return client
    }

    func syncURPBaseURLIfNeeded(from client: URPClient) {
        let effective = URPClient.normalizeBaseURL(client.baseURL)
        cachedURPBaseURL = effective
        if URPClient.normalizeBaseURL(settings.baseUrl) != effective {
            settings.baseUrl = effective
            saveSettings()
        }
    }

    var isLoggedIn: Bool {
        !settings.account.isEmpty && (schedule != nil || !KeychainStore.load(forKey: "urp_password").isEmpty)
    }

    var currentTerm: TermSpec {
        if let s = schedule { return TermSpec(xnm: s.xnm, term: s.term) }
        return TermCalculator.autoTerm()
    }

    var usesCourseCalendar: Bool { settings.courseCalendarID != nil }

    var timetable: CachedSchedule? {
        guard usesCourseCalendar else { return schedule }
        let term = currentTerm
        return calendarCourses ?? CachedSchedule(xnm: term.xnm, term: term.term, fetchedAt: 0, usesCalendar: true)
    }

    var currentWeek: Int {
        let t = currentTerm
        let start = settings.effectiveTermStart(xnm: t.xnm, term: t.term)
        return max(1, min(settings.termWeeks, TermCalculator.weekOf(termStart: start)))
    }

    init() {
        var loadedSettings = JSONFileStore.load(AppSettings.self, fileName: "settings.json", defaultValue: AppSettings())
        let needsBaseUrlMigration = URPClient.normalizeBaseURL(loadedSettings.baseUrl).lowercased() == "https://jwxs.tiangong.edu.cn"
        if needsBaseUrlMigration {
            loadedSettings.baseUrl = URPClient.defaultBaseURL
            JSONFileStore.save(loadedSettings, fileName: "settings.json")
        }
        let loadedSchedule = JSONFileStore.loadOptional(CachedSchedule.self, fileName: "schedule_cache.json")
        self.settings = loadedSettings
        self.schedule = loadedSchedule
        self.adjustments = JSONFileStore.load([CourseAdjustment].self, fileName: "course_adjustments.json", defaultValue: [])
        self.changes = JSONFileStore.load([CourseChange].self, fileName: "course_changes.json", defaultValue: [])
        self.courseNotes = JSONFileStore.load([CourseNote].self, fileName: "course_notes.json", defaultValue: [])
        self.studyNotes = JSONFileStore.load([StudyNote].self, fileName: "study_notes.json", defaultValue: [])
        self.scoresSnapshot = JSONFileStore.load(ScoresSnapshot.self, fileName: "scores_cache.json", defaultValue: ScoresSnapshot())
        self.examsSnapshot = JSONFileStore.load(ExamsSnapshot.self, fileName: "exams_cache.json", defaultValue: ExamsSnapshot())
        let yr = Calendar(identifier: .gregorian).component(.year, from: Date())
        self.holidays = JSONFileStore.load([HolidayDay].self, fileName: "holidays_\(yr).json", defaultValue: [])
        self.friends = JSONFileStore.load([FriendRecord].self, fileName: "friends.json", defaultValue: [])
        self.powerState = JSONFileStore.load(PowerAccountState.self, fileName: "power.json", defaultValue: PowerAccountState())
        self.lightPowerHistory = PowerHistoryStore.load(series: "light")
        self.airPowerHistory = PowerHistoryStore.load(series: "air")
        self.chaoxingData = JSONFileStore.load(ChaoxingLocalData.self, fileName: "chaoxing.json", defaultValue: ChaoxingLocalData())
        self.ujingData = JSONFileStore.load(UJingLocalData.self, fileName: "ujing.json", defaultValue: UJingLocalData())
        self.kaoyanProfile = JSONFileStore.load(KaoyanProfile.self, fileName: "kaoyan_profile.json", defaultValue: KaoyanProfile())
        var plan = JSONFileStore.load(KaoyanPlanState.self, fileName: "kaoyan_plan.json", defaultValue: KaoyanPlanState())
        if plan.tasks.isEmpty { plan = KaoyanRepository.defaultKaoyanPlan() }
        self.kaoyanPlan = plan

        self.selectedTab = loadedSettings.bottomBar.visible.first ?? .schedule
        let term = loadedSchedule.map { TermSpec(xnm: $0.xnm, term: $0.term) } ?? TermCalculator.autoTerm()
        let start = loadedSettings.effectiveTermStart(xnm: term.xnm, term: term.term)
        self.selectedWeek = max(1, min(loadedSettings.termWeeks, TermCalculator.weekOf(termStart: start)))
    }

    // MARK: - Persistence Helpers

    func saveSettings() {
        JSONFileStore.save(settings, fileName: "settings.json")
        if !syncCourseCalendar() { resyncNotifications() }
    }

    func saveSchedule(_ newSchedule: CachedSchedule) {
        if let old = schedule {
            let diff = ScheduleDiff.computeChanges(old: old.courses, new: newSchedule.courses)
            if !diff.isEmpty {
                changes = diff + changes
                if changes.count > 100 { changes = Array(changes.prefix(100)) }
                JSONFileStore.save(changes, fileName: "course_changes.json")
            }
        }
        // Align periods if schedule has > existing periods
        let maxP = newSchedule.courses.map(\.endPeriod).max() ?? 10
        if settings.periodsFollowSync && maxP > settings.periodTimes.count {
            var list = settings.resolvedPeriodTimes()
            while list.count < maxP {
                let prev = list.last ?? PeriodTime(period: list.count, startHour: 20, startMinute: 0, endHour: 20, endMinute: 40)
                let nextStart = prev.endMinutes + 5
                let nextEnd = nextStart + 40
                list.append(PeriodTime(
                    period: list.count + 1,
                    startHour: (nextStart / 60) % 24,
                    startMinute: nextStart % 60,
                    endHour: (nextEnd / 60) % 24,
                    endMinute: nextEnd % 60
                ))
            }
            settings.periodTimes = list
        }
        self.schedule = newSchedule
        settings.lastXnm = newSchedule.xnm
        settings.lastTerm = newSchedule.term
        settings.lastSyncAt = newSchedule.fetchedAt
        JSONFileStore.save(newSchedule, fileName: "schedule_cache.json")
        saveSettings()
    }

    func saveAdjustments() {
        JSONFileStore.save(adjustments, fileName: "course_adjustments.json")
        resyncNotifications()
    }

    func saveCourseNotes() {
        JSONFileStore.save(courseNotes, fileName: "course_notes.json")
        resyncNotifications()
    }

    func saveStudyNotes() {
        JSONFileStore.save(studyNotes, fileName: "study_notes.json")
    }

    func saveFriends() {
        JSONFileStore.save(friends, fileName: "friends.json")
    }

    func savePower() {
        JSONFileStore.save(powerState, fileName: "power.json")
        lightPowerHistory = PowerHistoryStore.load(series: "light")
        airPowerHistory = PowerHistoryStore.load(series: "air")
    }

    func saveChaoxing() {
        JSONFileStore.save(chaoxingData, fileName: "chaoxing.json")
    }

    func saveUJing() {
        JSONFileStore.save(ujingData, fileName: "ujing.json")
    }

    func saveKaoyan() {
        JSONFileStore.save(kaoyanProfile, fileName: "kaoyan_profile.json")
        JSONFileStore.save(kaoyanPlan, fileName: "kaoyan_plan.json")
    }

    func reloadAllFromDisk() {
        urpSyncTask?.cancel()
        cancelURPVerification()
        pendingURPSyncs.removeAll()
        var loadedSettings = JSONFileStore.load(AppSettings.self, fileName: "settings.json", defaultValue: AppSettings())
        if URPClient.normalizeBaseURL(loadedSettings.baseUrl).lowercased() == "https://jwxs.tiangong.edu.cn" {
            loadedSettings.baseUrl = URPClient.defaultBaseURL
            JSONFileStore.save(loadedSettings, fileName: "settings.json")
        }
        self.settings = loadedSettings
        self.cachedURPClient = nil
        self.cachedURPBaseURL = ""
        self.schedule = JSONFileStore.loadOptional(CachedSchedule.self, fileName: "schedule_cache.json")
        self.adjustments = JSONFileStore.load([CourseAdjustment].self, fileName: "course_adjustments.json", defaultValue: [])
        self.changes = JSONFileStore.load([CourseChange].self, fileName: "course_changes.json", defaultValue: [])
        self.courseNotes = JSONFileStore.load([CourseNote].self, fileName: "course_notes.json", defaultValue: [])
        self.studyNotes = JSONFileStore.load([StudyNote].self, fileName: "study_notes.json", defaultValue: [])
        self.scoresSnapshot = JSONFileStore.load(ScoresSnapshot.self, fileName: "scores_cache.json", defaultValue: ScoresSnapshot())
        self.examsSnapshot = JSONFileStore.load(ExamsSnapshot.self, fileName: "exams_cache.json", defaultValue: ExamsSnapshot())
        self.friends = JSONFileStore.load([FriendRecord].self, fileName: "friends.json", defaultValue: [])
        self.powerState = JSONFileStore.load(PowerAccountState.self, fileName: "power.json", defaultValue: PowerAccountState())
        self.lightPowerHistory = PowerHistoryStore.load(series: "light")
        self.airPowerHistory = PowerHistoryStore.load(series: "air")
        self.chaoxingData = JSONFileStore.load(ChaoxingLocalData.self, fileName: "chaoxing.json", defaultValue: ChaoxingLocalData())
        self.ujingData = JSONFileStore.load(UJingLocalData.self, fileName: "ujing.json", defaultValue: UJingLocalData())
        self.kaoyanProfile = JSONFileStore.load(KaoyanProfile.self, fileName: "kaoyan_profile.json", defaultValue: KaoyanProfile())
        self.kaoyanPlan = JSONFileStore.load(KaoyanPlanState.self, fileName: "kaoyan_plan.json", defaultValue: KaoyanRepository.defaultKaoyanPlan())
        if !syncCourseCalendar() { resyncNotifications() }
    }

    func resyncNotifications() {
        LocalNotifier.syncAll(settings: settings, schedule: timetable, adjustments: adjustments, notes: courseNotes)
        NextClassWidgetSync.publish(settings: settings, schedule: timetable, adjustments: adjustments)
    }

    func showToast(_ message: String) {
        toastMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            if self?.toastMessage == message {
                self?.toastMessage = nil
            }
        }
    }

    // MARK: - Bootstrap & Background Refresh

    func onAppLaunch() async {
        selectedWeek = currentWeek
        if !syncCourseCalendar() { resyncNotifications() }

        // Weather
        async let w = WeatherService.fetchWeather(settings: settings)
        // Holidays for current year
        let yr = Calendar(identifier: .gregorian).component(.year, from: Date())
        async let h = HolidayService.fetchYear(yr)

        self.weather = await w
        let fetchedHols = await h
        if !fetchedHols.isEmpty { self.holidays = fetchedHols }

        // Daily auto-backup
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if settings.autoBackupEnabled && (nowMs - settings.lastAutoBackupAt) > 24 * 3600 * 1000 {
            if BackupManager.createBackup(includeAccounts: true, auto: true) != nil {
                settings.lastAutoBackupAt = nowMs
                saveSettings()
            }
        }

        // Update check (12h cooldown)
        if (nowMs - settings.lastUpdateCheckAt) > 12 * 3600 * 1000 {
            settings.lastUpdateCheckAt = nowMs
            saveSettings()
            if let info = await UpdateChecker.check(customURL: settings.updateManifestUrl),
               info.newer, info.version != settings.skippedUpdateVersion {
                self.pendingUpdate = info
            }
        }
    }

    // MARK: - URP Sync Actions

    func syncFromURP(_ target: URPSyncTarget) async {
        guard !settings.account.isEmpty else {
            showToast("请先登录教务系统，再同步\(target.name)")
            return
        }
        if activeURPSync != target, !pendingURPSyncs.contains(target) {
            pendingURPSyncs.append(target)
        }
        await drainURPSyncs()
    }

    private func drainURPSyncs() async {
        guard urpVerification == nil else { return }
        if let urpSyncTask {
            await urpSyncTask.value
            return
        }

        // The queue stays alive when a pull-to-refresh view disappears.
        let task = Task {
            defer {
                activeURPSync = nil
                urpSyncTask = nil
            }
            while !pendingURPSyncs.isEmpty, !Task.isCancelled {
                let target = pendingURPSyncs.removeFirst()
                activeURPSync = target
                let account = settings.account
                let client = urpClient
                do {
                    guard try await client.isSessionAlive() else { throw URPError.needLogin }
                    try requireCurrentURPSession(account: account, client: client)
                    try await fetchURP(target, account: account, client: client)
                } catch URPError.needLogin {
                    guard !Task.isCancelled, settings.account == account, urpClient === client else { continue }
                    pendingURPSyncs.insert(target, at: 0)
                    urpVerification = URPVerificationRequest(account: account, client: client)
                    return
                } catch is CancellationError {
                    continue
                } catch {
                    if !Task.isCancelled {
                        showToast(error.localizedDescription)
                    }
                }
            }
        }
        urpSyncTask = task
        await task.value
    }

    private func requireCurrentURPSession(account: String, client: URPClient) throws {
        try Task.checkCancellation()
        guard settings.account == account, urpClient === client else { throw CancellationError() }
    }

    private func fetchURP(_ target: URPSyncTarget, account: String, client: URPClient) async throws {
        switch target {
        case .schedule:
            let fetched = try await client.fetchSchedule(account: account)
            try requireCurrentURPSession(account: account, client: client)
            saveSchedule(fetched)
            showToast("课表已同步，共 \(fetched.courses.count) 条排课")
        case .scores:
            let items = try await client.fetchScores()
            try requireCurrentURPSession(account: account, client: client)
            let oldCount = scoresSnapshot.items.count
            scoresSnapshot = ScoresSnapshot(items: items, fetchedAt: Int64(Date().timeIntervalSince1970 * 1000))
            JSONFileStore.save(scoresSnapshot, fileName: "scores_cache.json")
            if oldCount > 0 && items.count > oldCount {
                LocalNotifier.sendImmediate(title: "发现新成绩", body: "教务系统新增 \(items.count - oldCount) 门成绩记录")
            }
            showToast("已更新 \(items.count) 条成绩")
        case .exams:
            let items = try await client.fetchExams()
            try requireCurrentURPSession(account: account, client: client)
            examsSnapshot = ExamsSnapshot(items: items, fetchedAt: Int64(Date().timeIntervalSince1970 * 1000))
            JSONFileStore.save(examsSnapshot, fileName: "exams_cache.json")
            showToast("已更新 \(items.count) 条考试安排")
        }
        syncURPBaseURLIfNeeded(from: client)
    }

    func promptURPVerification() {
        guard !settings.account.isEmpty else {
            showToast("请先登录天工大教务系统")
            return
        }
        guard urpVerification == nil else { return }
        urpVerification = URPVerificationRequest(account: settings.account, client: urpClient)
    }

    func finishURPVerification(_ request: URPVerificationRequest, enteredPassword: String?) throws {
        try requireCurrentURPSession(account: request.account, client: request.client)
        guard urpVerification?.id == request.id else { throw CancellationError() }
        if let enteredPassword, settings.rememberPassword {
            KeychainStore.save(enteredPassword, forKey: "urp_password")
        }
        syncURPBaseURLIfNeeded(from: request.client)
        urpVerification = nil
        urpVerificationVersion += 1
        Task { await drainURPSyncs() }
    }

    func cancelURPVerification() {
        guard urpVerification != nil else { return }
        urpVerification = nil
        pendingURPSyncs.removeAll()
    }

    func logoutURP() {
        urpSyncTask?.cancel()
        cancelURPVerification()
        pendingURPSyncs.removeAll()
        urpClient.jar.clear()
        KeychainStore.delete(forKey: "urp_password")
        settings.account = ""
        settings.guestMode = false
        schedule = nil
        JSONFileStore.delete(fileName: "schedule_cache.json")
        saveSettings()
    }

    // MARK: - Quick Action Dispatcher

    func triggerQuickApp(_ id: String) {
        let fromSheet = showToolsSheet
        showToolsSheet = false

        func navigate(_ route: AppRoute) {
            if fromSheet {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    self?.pushRoute(route)
                }
            } else {
                pushRoute(route)
            }
        }

        if id.hasPrefix("friend:") {
            let fid = String(id.dropFirst("friend:".count))
            navigate(.friends(focusId: fid))
            return
        }
        guard let appId = QuickAppID(rawValue: id) else { return }
        switch appId {
        case .timetable: selectedTab = .course
        case .grades: studySubTab = 0; selectedTab = .study
        case .exams: studySubTab = 1; selectedTab = .study
        case .cet: studySubTab = 2; selectedTab = .study
        case .kaoyan: studySubTab = 3; selectedTab = .study
        case .ujing: selectedTab = .ujing
        case .express: navigate(.express(initialTab: 0))
        case .freeClassroom: navigate(.freeClassroom)
        case .power: navigate(.power)
        case .seat: navigate(.seat)
        case .friends: navigate(.friends(focusId: nil))
        case .notices: navigate(.chaoxing)
        case .homework: navigate(.homework)
        case .pddCode: PickupLauncher.open(id: "pinduoduo")
        case .pddPending: PickupLauncher.open(id: "pinduoduo_pending")
        case .tbCode: PickupLauncher.open(id: "taobao")
        case .tbPending: PickupLauncher.open(id: "taobao_pending")
        case .cainiao: PickupLauncher.open(id: "cainiao")
        case .jd: PickupLauncher.open(id: "jd")
        case .xhs: PickupLauncher.open(id: "xhs")
        }
    }
}
