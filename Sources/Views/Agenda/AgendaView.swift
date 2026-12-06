import SwiftUI

struct AgendaView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var selectedCourse: CourseBlock? = nil
    @State private var showTomorrow: Bool = false
    @State private var now: Date = Date()

    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var targetDate: Date {
        showTomorrow ? (Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now) : now
    }

    private var targetWeek: Int {
        let t = app.currentTerm
        let start = app.settings.effectiveTermStart(xnm: t.xnm, term: t.term)
        return TermCalculator.weekOf(termStart: start, date: targetDate)
    }

    private var daySlots: [ScheduleSlot] {
        let wd = TermCalculator.isoWeekday(targetDate)
        return EffectiveCourses.forWeek(
            schedule: app.schedule,
            settings: app.settings,
            adjustments: app.adjustments,
            week: targetWeek
        ).filter { $0.course.dayOfWeek == wd && !$0.movedAway }
    }

    private var activeSlots: [ScheduleSlot] {
        daySlots.filter { !$0.suspended }
    }

    private var periodMap: [Int: PeriodTime] {
        Dictionary(uniqueKeysWithValues: app.settings.resolvedPeriodTimes().map { ($0.period, $0) })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    headerCard
                    if !showTomorrow {
                        liveStatusHeroCard
                    }
                    quickAppsCard
                    dayTimelineSection
                    campusShortcutsCard
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 20)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("日程")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            do {
                                try await app.syncScheduleFromURP()
                            } catch {
                                app.showToast(error.localizedDescription)
                            }
                        }
                    } label: {
                        if app.isSyncingURP {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
            }
            .onReceive(timer) { now = $0 }
            .sheet(item: $selectedCourse) { course in
                CourseDetailSheet(course: course, week: targetWeek)
            }
        }
    }

    // MARK: - Header + Weather

    private var headerCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(formattedDayTitle) · 第 \(targetWeek) 周")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CDSColors.inkPrimary(scheme))
                if let w = app.weather {
                    Text("\(w.placeName.isEmpty ? "" : "\(w.placeName) · ")\(w.line)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(app.currentTerm.label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Picker("", selection: $showTomorrow) {
                Text("今日").tag(false)
                Text("明日").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 112)
        }
        .cdsCard(style: app.settings.styleMode, padding: 12)
    }

    // MARK: - Live Status Hero (正在上课 / 课间 / 下节预告 / 全部结束)

    private var liveStatusHeroCard: some View {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: now)
        let nowMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)

        var currentSlot: ScheduleSlot? = nil
        var nextSlot: ScheduleSlot? = nil
        for slot in activeSlots {
            guard let sp = periodMap[slot.course.startPeriod],
                  let ep = periodMap[slot.course.endPeriod] else { continue }
            if nowMin >= sp.startMinutes && nowMin < ep.endMinutes {
                currentSlot = slot
                break
            } else if sp.startMinutes > nowMin && nextSlot == nil {
                nextSlot = slot
            }
        }

        return Group {
            if let cur = currentSlot,
               let sp = periodMap[cur.course.startPeriod],
               let ep = periodMap[cur.course.endPeriod] {
                let remain = max(1, ep.endMinutes - nowMin)
                let progress = Double(nowMin - sp.startMinutes) / Double(max(1, ep.endMinutes - sp.startMinutes))
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        PillBadge(text: "正在上课", color: CDSColors.brand)
                        Spacer()
                        Text("还剩 \(remain) 分钟下课")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                    }
                    Text(cur.course.name)
                        .font(.title3.bold())
                    HStack(spacing: 12) {
                        Label("\(sp.startText)-\(ep.endText)", systemImage: "clock")
                        if !cur.course.place.isEmpty {
                            Label(cur.course.place, systemImage: "mappin.and.ellipse")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    ProgressView(value: min(1, max(0, progress)))
                        .tint(CDSColors.brand)
                }
                .cdsCard(style: app.settings.styleMode)
                .onTapGesture { selectedCourse = cur.course }
            } else if let nxt = nextSlot,
                      let sp = periodMap[nxt.course.startPeriod],
                      let ep = periodMap[nxt.course.endPeriod] {
                let wait = max(1, sp.startMinutes - nowMin)
                let isBreak = wait <= 30
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        PillBadge(text: isBreak ? "课间休息" : "下一节预告", color: isBreak ? CDSColors.warning : CDSColors.brandAccent)
                        Spacer()
                        Text(wait >= 60 ? "\(wait / 60)小时\(wait % 60)分钟后上课" : "\(wait) 分钟后上课")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(nxt.course.name)
                        .font(.title3.bold())
                    HStack(spacing: 12) {
                        Label("第\(nxt.course.startPeriod)-\(nxt.course.endPeriod)节 · \(sp.startText)-\(ep.endText)", systemImage: "clock")
                        if !nxt.course.place.isEmpty {
                            Label(nxt.course.place, systemImage: "mappin.and.ellipse")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .cdsCard(style: app.settings.styleMode)
                .onTapGesture { selectedCourse = nxt.course }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: activeSlots.isEmpty ? "sun.max.fill" : "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(CDSColors.success)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activeSlots.isEmpty ? "今天没有课程安排" : "今日课程已全部结束")
                            .font(.headline)
                        Text("可以去图书馆刷题、看看电费余额或预习明日课程")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .cdsCard(style: app.settings.styleMode)
            }
        }
    }

    // MARK: - Quick Apps Row

    private var quickAppsCard: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(app.settings.quickApps, id: \.self) { rawId in
                    if let item = QuickAppID(rawValue: rawId) {
                        Button {
                            app.triggerQuickApp(rawId)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.systemImage)
                                    .font(.caption.weight(.semibold))
                                Text(item.label)
                                    .font(.caption.weight(.medium))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                            .background(CDSColors.card(scheme, style: app.settings.styleMode), in: Capsule())
                            .overlay(Capsule().stroke(CDSColors.hairline(scheme), lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Day Timeline

    private var dayTimelineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(showTomorrow ? "明日课程" : "今日课程时间轴")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(activeSlots.count) 节")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if daySlots.isEmpty {
                EmptyStateCard(
                    icon: "calendar.badge.checkmark",
                    title: showTomorrow ? "明天无课" : "今天无课",
                    subtitle: "切换至「课程」标签可查看整周课表或添加自定义课程"
                )
            } else {
                ForEach(daySlots) { slot in
                    let palette = CDSColors.coursePalette(for: slot.course.name, scheme: scheme)
                    let sp = periodMap[slot.course.startPeriod]
                    let ep = periodMap[slot.course.endPeriod]
                    let noteCount = app.courseNotes.filter { $0.course == slot.course.name && !$0.done }.count

                    Button {
                        selectedCourse = slot.course
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(sp?.startText ?? "第\(slot.course.startPeriod)节")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                Text(ep?.endText ?? "第\(slot.course.endPeriod)节")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .frame(width: 44)

                            RoundedRectangle(cornerRadius: 3)
                                .fill(slot.suspended ? Color.secondary.opacity(0.4) : palette.fg)
                                .frame(width: 4)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(slot.course.name)
                                        .font(.subheadline.weight(.semibold))
                                        .strikethrough(slot.suspended)
                                        .foregroundStyle(slot.suspended ? .secondary : CDSColors.inkPrimary(scheme))
                                    if slot.suspended {
                                        PillBadge(text: "本周停课", color: .secondary)
                                    } else if slot.course.isOneOff {
                                        PillBadge(text: "调课", color: CDSColors.warning)
                                    }
                                    if noteCount > 0 {
                                        PillBadge(text: "\(noteCount) 条笔记", color: CDSColors.brand)
                                    }
                                }
                                HStack(spacing: 10) {
                                    if !slot.course.place.isEmpty {
                                        Label(slot.course.place, systemImage: "mappin")
                                    }
                                    if !slot.course.teacher.isEmpty {
                                        Label(slot.course.teacher, systemImage: "person")
                                    }
                                    Text("第\(slot.course.startPeriod)-\(slot.course.endPeriod)节")
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .cdsCard(style: app.settings.styleMode, padding: 12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Campus Status Mini-Cards (Power / Seat / Chaoxing / Friends)

    private var campusShortcutsCard: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            Button { app.activeOverlay = .power } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "bolt.fill").foregroundStyle(CDSColors.warning)
                        Text("宿舍电费").font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    Text(app.powerState.battery.isEmpty ? "点击绑定查询" : "\(app.powerState.battery) 度")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                    Text(app.powerState.airMoney.isEmpty ? "照明 / 空调电费" : "空调 ¥\(app.powerState.airMoney)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .cdsCard(style: app.settings.styleMode, padding: 12)
            }
            .buttonStyle(.plain)

            Button { app.activeOverlay = .seat } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "chair.lounge.fill").foregroundStyle(CDSColors.brandAccent)
                        Text("座位预约").font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    Text("图书馆自习")
                        .font(.title3.bold())
                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                    Text("预约 / 扫码签到 / 暂离")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .cdsCard(style: app.settings.styleMode, padding: 12)
            }
            .buttonStyle(.plain)

            Button { app.activeOverlay = .chaoxing } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "bell.badge.fill").foregroundStyle(CDSColors.danger)
                        Text("学习通").font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    let unread = app.chaoxingData.notices.filter(\.unread).count
                    Text(app.chaoxingData.loggedIn ? "\(unread) 条未读通知" : "点击登录同步")
                        .font(.subheadline.bold())
                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                    Text("通知中心 · 原生交作业")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .cdsCard(style: app.settings.styleMode, padding: 12)
            }
            .buttonStyle(.plain)

            Button { app.activeOverlay = .friends(focusId: nil) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Image(systemName: "person.2.fill").foregroundStyle(CDSColors.success)
                        Text("好友课表").font(.subheadline.weight(.semibold))
                        Spacer()
                    }
                    Text("\(app.friends.count) 位好友")
                        .font(.subheadline.bold())
                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                    Text("好友码分享 · 找共同空闲")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .cdsCard(style: app.settings.styleMode, padding: 12)
            }
            .buttonStyle(.plain)
        }
    }

    private var formattedDayTitle: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 EEEE"
        return df.string(from: targetDate)
    }
}
