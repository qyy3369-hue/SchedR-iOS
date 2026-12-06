import SwiftUI
import UIKit

struct AgendaView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var selectedCourse: CourseBlock? = nil
    @State private var daySegment: Int = 0 // 0 = 今日, 1 = 明日
    @State private var now: Date = Date()

    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    private var showTomorrow: Bool { daySegment == 1 }

    private var targetDate: Date {
        showTomorrow ? (Calendar.current.date(byAdding: .day, value: 1, to: now) ?? now) : now
    }

    private var targetWeek: Int {
        let t = app.currentTerm
        let start = app.settings.effectiveTermStart(xnm: t.xnm, term: t.term)
        return max(1, TermCalculator.weekOf(termStart: start, date: targetDate))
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
        NavigationStack(path: $app.agendaPath) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    headerMetaStrip

                    if !showTomorrow {
                        liveStatusHeroCard
                    }

                    quickAppsStrip

                    campusTopPicksCarousel

                    dayTimelineSection
                }
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
            .refreshable {
                do {
                    try await app.syncScheduleFromURP()
                } catch {
                    app.showToast(error.localizedDescription)
                }
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("日程")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        HapticFeedback.light()
                        app.showToolsSheet = true
                    } label: {
                        Image(systemName: "square.grid.2x2")
                    }
                    .accessibilityLabel("快捷工具")

                    Button {
                        HapticFeedback.light()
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
                    .accessibilityLabel("同步课表")
                }
            }
            .onReceive(timer) { now = $0 }
            .sheet(item: $selectedCourse) { course in
                CourseDetailSheet(course: course, week: targetWeek)
            }
            .withAppRouteDestinations()
        }
    }

    // MARK: - Editorial Header Meta + Weather Pill + Day Switcher

    private var headerMetaStrip: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(formattedDayTitle) · 第 \(targetWeek) 周")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(CDSColors.inkPrimary(scheme))

                HStack(spacing: 6) {
                    if let w = app.weather {
                        HStack(spacing: 4) {
                            Image(systemName: "cloud.sun.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(CDSColors.brandForeground(scheme))
                            Text("\(w.placeName.isEmpty ? "" : "\(w.placeName) · ")\(w.line)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(CDSColors.inkSecondary(scheme))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(CDSColors.card(scheme), in: Capsule())
                        .overlay(Capsule().stroke(CDSColors.hairline(scheme), lineWidth: 0.5))
                    } else {
                        Text(app.currentTerm.label)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(CDSColors.inkSecondary(scheme))
                    }
                }
            }

            Spacer(minLength: 8)

            Picker("日期", selection: $daySegment) {
                Text("今日").tag(0)
                Text("明日").tag(1)
            }
            .pickerStyle(.segmented)
            .frame(width: 118)
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Apple Music Featured Hero Card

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
                let progress = min(1.0, max(0.0, Double(nowMin - sp.startMinutes) / Double(max(1, ep.endMinutes - sp.startMinutes))))

                Button {
                    HapticFeedback.light()
                    selectedCourse = cur.course
                } label: {
                    AppleMusicHeroCard(colors: CDSColors.heroLiveGradient) {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                HStack(spacing: 6) {
                                    Circle()
                                        .fill(Color.white)
                                        .frame(width: 7, height: 7)
                                    Text("正在上课")
                                        .font(.caption.weight(.bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.20), in: Capsule())

                                Spacer()

                                Text("还剩 \(remain) 分钟下课")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.95))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.22), in: Capsule())
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text(cur.course.name)
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                HStack(spacing: 14) {
                                    Label("\(sp.startText)-\(ep.endText)", systemImage: "clock.fill")
                                    if !cur.course.place.isEmpty {
                                        Label(cur.course.place, systemImage: "mappin.and.ellipse")
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.white.opacity(0.88))
                                .lineLimit(1)
                            }

                            // Glowing Apple Music Progress Track
                            VStack(spacing: 5) {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.25))
                                        Capsule()
                                            .fill(Color.white)
                                            .frame(width: max(10, geo.size.width * CGFloat(progress)))
                                    }
                                }
                                .frame(height: 5)

                                HStack {
                                    Text("第 \(cur.course.startPeriod)-\(cur.course.endPeriod) 节")
                                    Spacer()
                                    Text("\(Int(progress * 100))%")
                                        .monospacedDigit()
                                }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.white.opacity(0.82))
                            }
                        }
                    }
                }
                .buttonStyle(ScalePressButtonStyle())
            } else if let nxt = nextSlot,
                      let sp = periodMap[nxt.course.startPeriod],
                      let ep = periodMap[nxt.course.endPeriod] {
                let wait = max(1, sp.startMinutes - nowMin)
                let isBreak = wait <= 30

                Button {
                    HapticFeedback.light()
                    selectedCourse = nxt.course
                } label: {
                    AppleMusicHeroCard(colors: CDSColors.heroUpcomingGradient) {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                HStack(spacing: 5) {
                                    Image(systemName: isBreak ? "cup.and.saucer.fill" : "sparkles")
                                        .font(.caption2.weight(.bold))
                                    Text(isBreak ? "课间休息" : "下一节预告")
                                        .font(.caption.weight(.bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.20), in: Capsule())

                                Spacer()

                                Text(wait >= 60 ? "\(wait / 60)小时\(wait % 60)分钟后上课" : "\(wait) 分钟后上课")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.95))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.22), in: Capsule())
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text(nxt.course.name)
                                    .font(.system(size: 23, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                HStack(spacing: 14) {
                                    Label("第\(nxt.course.startPeriod)-\(nxt.course.endPeriod)节 · \(sp.startText)-\(ep.endText)", systemImage: "clock.fill")
                                    if !nxt.course.place.isEmpty {
                                        Label(nxt.course.place, systemImage: "mappin.and.ellipse")
                                    }
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(Color.white.opacity(0.88))
                                .lineLimit(1)
                            }
                        }
                    }
                }
                .buttonStyle(ScalePressButtonStyle())
            } else {
                AppleMusicHeroCard(colors: CDSColors.heroFreeGradient) {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(activeSlots.isEmpty ? "自在时光" : "今日已收工")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.22), in: Capsule())

                            Text(activeSlots.isEmpty ? "今天没有课程安排" : "今日课程已全部结束")
                                .font(.system(size: 21, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)

                            Text("去图书馆刷题、看看电费余额或预习明日课程")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(Color.white.opacity(0.88))
                        }
                        Spacer(minLength: 4)
                        Image(systemName: activeSlots.isEmpty ? "sun.max.fill" : "checkmark.seal.fill")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.92))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Quick Apps Pill Strip

    private var quickAppsStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 9) {
                ForEach(app.settings.quickApps, id: \.self) { rawId in
                    if let item = QuickAppID(rawValue: rawId) {
                        Button {
                            HapticFeedback.light()
                            app.triggerQuickApp(rawId)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: item.systemImage)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(CDSColors.brandForeground(scheme))
                                Text(item.label)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(CDSColors.inkPrimary(scheme))
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .background(CDSColors.card(scheme, style: app.settings.styleMode), in: Capsule())
                            .overlay(Capsule().stroke(CDSColors.hairline(scheme), lineWidth: 0.5))
                            .shadow(color: Color.black.opacity(scheme == .dark ? 0.22 : 0.04), radius: 6, y: 2)
                        }
                        .buttonStyle(ScalePressButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Apple Music "Top Picks" Horizontal Campus Carousel

    private var campusTopPicksCarousel: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("校园精选")
                    .font(.title3.bold())
                    .foregroundStyle(CDSColors.inkPrimary(scheme))
                Spacer()
                Button {
                    HapticFeedback.light()
                    app.showToolsSheet = true
                } label: {
                    Text("全部工具")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CDSColors.brandForeground(scheme))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    campusArtworkTile(
                        route: .power,
                        eyebrow: "DORM POWER",
                        title: "宿舍电费",
                        metric: app.powerState.battery.isEmpty ? "绑定查询" : "\(app.powerState.battery) 度",
                        subtitle: app.powerState.airMoney.isEmpty ? "照明 / 空调电费" : "空调 ¥\(app.powerState.airMoney)",
                        icon: "bolt.fill",
                        colors: [Color(red: 1.0, green: 0.56, blue: 0.05), Color(red: 0.94, green: 0.28, blue: 0.14)]
                    )

                    campusArtworkTile(
                        route: .seat,
                        eyebrow: "LIBRARY",
                        title: "座位预约",
                        metric: "图书馆自习",
                        subtitle: "预约 · 扫码签到 · 暂离",
                        icon: "chair.lounge.fill",
                        colors: [Color(red: 0.16, green: 0.42, blue: 0.96), Color(red: 0.44, green: 0.28, blue: 0.92)]
                    )

                    let unread = app.chaoxingData.notices.filter(\.unread).count
                    campusArtworkTile(
                        route: .chaoxing,
                        eyebrow: "CHAOXING",
                        title: "学习通",
                        metric: app.chaoxingData.loggedIn ? "\(unread) 条未读" : "登录同步",
                        subtitle: "通知中心 · 原生交作业",
                        icon: "bell.badge.fill",
                        colors: [Color(red: 0.98, green: 0.14, blue: 0.24), Color(red: 0.78, green: 0.12, blue: 0.48)]
                    )

                    campusArtworkTile(
                        route: .friends(focusId: nil),
                        eyebrow: "FRIENDS",
                        title: "好友课表",
                        metric: "\(app.friends.count) 位好友",
                        subtitle: "好友码分享 · 找共同空闲",
                        icon: "person.2.fill",
                        colors: [Color(red: 0.10, green: 0.72, blue: 0.45), Color(red: 0.06, green: 0.56, blue: 0.64)]
                    )
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func campusArtworkTile(
        route: AppRoute,
        eyebrow: String,
        title: String,
        metric: String,
        subtitle: String,
        icon: String,
        colors: [Color]
    ) -> some View {
        NavigationLink(value: route) {
            ZStack(alignment: .topTrailing) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))

                RadialGradient(
                    colors: [Color.white.opacity(0.24), Color.clear],
                    center: .topTrailing,
                    startRadius: 4,
                    endRadius: 110
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(eyebrow)
                            .tracking(0.5)
                            .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.82))
                        Spacer()
                        Image(systemName: icon)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.20), in: Circle())
                    }

                    Spacer(minLength: 10)

                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.86))

                    Text(metric)
                        .font(.system(size: 19, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.top, 1)

                    Text(subtitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .lineLimit(1)
                        .padding(.top, 3)
                }
                .padding(14)
            }
            .frame(width: 162, height: 132)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.white.opacity(0.24), lineWidth: 0.5)
            )
            .shadow(color: (colors.first ?? CDSColors.brand).opacity(0.24), radius: 10, y: 5)
        }
        .buttonStyle(ScalePressButtonStyle())
    }

    // MARK: - Day Timeline Section

    private var dayTimelineSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(showTomorrow ? "明日课程" : "今日课程时间轴")
                    .font(.title3.bold())
                    .foregroundStyle(CDSColors.inkPrimary(scheme))
                Spacer()
                PillBadge(text: "\(activeSlots.count) 节", color: CDSColors.brandForeground(scheme))
            }

            if daySlots.isEmpty {
                EmptyStateCard(
                    icon: "calendar.badge.checkmark",
                    title: showTomorrow ? "明天无课" : "今天无课",
                    subtitle: "切换至「课程」标签可查看整周课表或添加自定义课程"
                )
            } else {
                VStack(spacing: 10) {
                    ForEach(daySlots) { slot in
                        let sp = periodMap[slot.course.startPeriod]
                        let ep = periodMap[slot.course.endPeriod]
                        let noteCount = app.courseNotes.filter { $0.course == slot.course.name && !$0.done }.count

                        Button {
                            HapticFeedback.light()
                            selectedCourse = slot.course
                        } label: {
                            HStack(spacing: 12) {
                                CourseArtworkTile(
                                    name: slot.course.name,
                                    size: 44,
                                    cornerRadius: 12,
                                    icon: slot.suspended ? "pause.fill" : "book.closed.fill",
                                    muted: slot.suspended
                                )

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(slot.course.name)
                                            .font(.subheadline.weight(.bold))
                                            .strikethrough(slot.suspended)
                                            .foregroundStyle(slot.suspended ? CDSColors.inkSecondary(scheme) : CDSColors.inkPrimary(scheme))
                                            .lineLimit(1)
                                        if slot.suspended {
                                            PillBadge(text: "停课", color: .secondary)
                                        } else if slot.course.isOneOff {
                                            PillBadge(text: "调课", color: CDSColors.warning)
                                        }
                                        if noteCount > 0 {
                                            PillBadge(text: "\(noteCount) 笔记", color: CDSColors.brandForeground(scheme))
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
                                    .foregroundStyle(CDSColors.inkSecondary(scheme))
                                    .lineLimit(1)
                                }

                                Spacer(minLength: 4)

                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(sp?.startText ?? "第\(slot.course.startPeriod)节")
                                        .font(.caption.monospacedDigit().weight(.bold))
                                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                                    Text(ep?.endText ?? "第\(slot.course.endPeriod)节")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(CDSColors.inkSecondary(scheme))
                                }

                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .cdsCard(style: app.settings.styleMode, padding: 12)
                        }
                        .buttonStyle(ScalePressButtonStyle())
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var formattedDayTitle: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 EEEE"
        return df.string(from: targetDate)
    }
}
