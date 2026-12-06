import SwiftUI
import UIKit

struct AgendaView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var selectedCourse: CourseBlock? = nil
    @State private var daySegment: Int = 0 // 0 = 今日, 1 = 明日
    @State private var now: Date = Date()
    @State private var editingCampusTools = false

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

                    campusToolsSection

                    if showTomorrow || !daySlots.isEmpty {
                        dayTimelineSection
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
            .refreshable {
                await app.syncFromURP(.schedule)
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
                        Task { await app.syncFromURP(.schedule) }
                    } label: {
                        if app.isSyncingURP {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(app.isSyncingURP)
                    .accessibilityLabel("同步课表")
                }
            }
            .onReceive(timer) { now = $0 }
            .sheet(item: $selectedCourse) { course in
                CourseDetailSheet(course: course, week: targetWeek)
            }
            .sheet(isPresented: $editingCampusTools) {
                NavigationStack { CampusToolsEditor(presentedAsSheet: true) }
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
                                .foregroundStyle(IconAccent.blue.ink(scheme))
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

    // MARK: - Current or next class

    private var liveStatusHeroCard: some View {
        let components = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        let next = activeSlots.first { slot in
            (periodMap[slot.course.endPeriod]?.endMinutes ?? 0) > minute
        }

        return Group {
            if let next, let start = periodMap[next.course.startPeriod], let end = periodMap[next.course.endPeriod] {
                let isInClass = start.startMinutes <= minute
                let remaining = max(1, (isInClass ? end.endMinutes : start.startMinutes) - minute)
                Button {
                    HapticFeedback.light()
                    selectedCourse = next.course
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(isInClass ? "正在上课" : "下一节课", systemImage: "clock")
                                .foregroundStyle(isInClass ? CDSColors.brandForeground(scheme) : .secondary)
                            Spacer()
                            Text(isInClass ? "还剩 \(remaining) 分钟" : "\(remaining) 分钟后开始")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .font(.subheadline.weight(.medium))

                        Text(next.course.name)
                            .font(.title2.bold())
                            .foregroundStyle(.primary)

                        HStack(spacing: 12) {
                            Text("\(start.startText)–\(end.endText)").monospacedDigit()
                            if !next.course.place.isEmpty {
                                Label(next.course.place, systemImage: "mappin")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                        if isInClass {
                            ProgressView(value: Double(minute - start.startMinutes), total: Double(max(1, end.endMinutes - start.startMinutes)))
                                .accessibilityLabel("本节课进度")
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .cdsCard(style: app.settings.styleMode, padding: 16)
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 13) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.title2)
                        .foregroundStyle(IconAccent.blue.ink(scheme))
                        .accessibilityHidden(true)
                    Text(activeSlots.isEmpty ? "今天无课" : "今天的课程已结束")
                        .font(.headline)
                    Spacer(minLength: 0)
                }
                .cdsCard(style: app.settings.styleMode, padding: 16)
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
                                    .foregroundStyle(item.iconAccent.ink(scheme))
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

    // MARK: - Campus tools

    private var campusToolsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("校园工具")
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("编辑") { editingCampusTools = true }
                    .font(.subheadline)
                Button("全部工具") {
                    HapticFeedback.light()
                    app.showToolsSheet = true
                }
                .font(.subheadline)
            }

            if app.settings.resolvedCampusTools.isEmpty {
                Button {
                    editingCampusTools = true
                } label: {
                    Label("添加校园工具", systemImage: "plus.circle")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cdsCard(style: app.settings.styleMode)
                }
                .buttonStyle(.plain)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 10)], spacing: 10) {
                    ForEach(app.settings.resolvedCampusTools) { item in
                        campusTool(item)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private func campusTool(_ item: QuickAppID) -> some View {
        let content: (title: String, detail: String?, icon: String)
        switch item {
        case .power:
            content = ("宿舍电费", app.powerState.battery.isEmpty ? "照明与空调" : "\(app.powerState.battery) 度", "bolt")
        case .seat:
            content = ("图书馆", "座位预约", "chair.lounge")
        case .notices:
            let unread = app.chaoxingData.notices.filter(\.unread).count
            content = ("学习通", app.chaoxingData.loggedIn ? "\(unread) 条未读通知" : "登录同步", "bell")
        case .friends:
            content = (item.label, "\(app.friends.count) 位好友", "person.2")
        default:
            content = (item.label, nil, item.systemImage)
        }

        return Button {
            HapticFeedback.light()
            app.triggerQuickApp(item.rawValue)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: content.icon)
                        .font(.body.weight(.medium))
                        .foregroundStyle(item.iconAccent.ink(scheme))
                        .frame(width: 34, height: 34)
                        .background(item.iconAccent.wash(scheme), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .accessibilityHidden(true)
                Text(content.title).font(.headline).foregroundStyle(.primary)
                if let detail = content.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
            .multilineTextAlignment(.leading)
            .cdsCard(style: app.settings.styleMode)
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
