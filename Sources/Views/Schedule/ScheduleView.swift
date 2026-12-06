import SwiftUI
import UIKit

struct ScheduleView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var selectedCourse: CourseBlock? = nil
    @State private var selectedBlock: TimetableBlock?
    @State private var selectedBlockCourse: CourseBlock?
    @State private var showAddCustom = false
    @State private var showTermSettings = false
    @State private var showChanges = false

    private let rowHeight: CGFloat = 60
    private let timeColWidth: CGFloat = 36

    private var periods: [PeriodTime] {
        app.settings.resolvedPeriodTimes()
    }

    private var dayCount: Int {
        app.settings.showWeekend ? 7 : 5
    }

    private var termStart: Date {
        let t = app.currentTerm
        return app.settings.effectiveTermStart(xnm: t.xnm, term: t.term)
    }

    private var weekStartDate: Date {
        TermCalculator.weekStart(termStart: termStart, week: app.selectedWeek)
    }

    private var holidayMap: [String: HolidayDay] {
        let hidden = Set(app.settings.holidayHidden)
        var m: [String: HolidayDay] = [:]
        for h in app.holidays where !hidden.contains(h.date) {
            m[h.date] = h
        }
        return m
    }

    private var weekSlots: [ScheduleSlot] {
        EffectiveCourses.forWeek(
            schedule: app.timetable,
            settings: app.settings,
            adjustments: app.adjustments,
            week: app.selectedWeek,
            includeNonCurrent: app.settings.showNonCurrentWeek
        )
    }

    var body: some View {
        NavigationStack(path: $app.schedulePath) {
            VStack(spacing: 0) {
                weekHeaderBar
                dayHeaderRow
                Rectangle()
                    .fill(CDSColors.hairline(scheme))
                    .frame(height: 0.5)
                ScrollView(.vertical, showsIndicators: false) {
                    Group {
                        if app.usesCourseCalendar {
                            if let error = app.courseCalendarError {
                                EmptyStateCard(icon: "calendar.badge.exclamationmark", title: "课程日历暂不可用", subtitle: error)
                                    .padding(16)
                            } else if weekSlots.isEmpty {
                                EmptyStateCard(icon: "calendar.badge.checkmark", title: "本周无课", subtitle: "当前课程日历没有本周的上课安排。")
                                    .padding(16)
                            } else {
                                calendarGrid
                            }
                        } else {
                            timetableGrid
                        }
                    }
                    .padding(.bottom, 24)
                }
                .refreshable { await app.refreshTimetable() }
                .simultaneousGesture(DragGesture(minimumDistance: 28).onEnded { drag in
                    let dx = drag.translation.width
                    guard abs(dx) >= 64, abs(dx) > abs(drag.translation.height) * 1.4 else { return }
                    selectWeek(app.selectedWeek + (dx < 0 ? 1 : -1))
                })
                .accessibilityAction(named: Text("上一周")) { selectWeek(app.selectedWeek - 1) }
                .accessibilityAction(named: Text("下一周")) { selectWeek(app.selectedWeek + 1) }
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("第 \(app.selectedWeek) 周")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        selectWeek(app.currentWeek)
                    } label: {
                        Image(systemName: "calendar.badge.clock")
                            .foregroundStyle(IconAccent.blue.ink(scheme))
                    }
                    .accessibilityLabel("回到本周")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if !app.usesCourseCalendar {
                        Button {
                            HapticFeedback.light()
                            showAddCustom = true
                        } label: {
                            Image(systemName: "plus")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(CDSColors.brandForeground(scheme))
                        }
                    }
                    Menu {
                        if app.usesCourseCalendar {
                            Button {
                                Task { await app.connectCourseCalendar() }
                            } label: { Label("刷新课程日历", systemImage: "arrow.clockwise") }
                        } else {
                            Button {
                                Task { await app.syncFromURP(.schedule) }
                            } label: { Label("从天工大教务同步课表", systemImage: "arrow.clockwise") }
                            .disabled(app.isSyncingURP)
                        }
                        Button {
                            Task { await app.connectCourseCalendar(choose: app.usesCourseCalendar) }
                        } label: {
                            Label(app.usesCourseCalendar ? "更换课程日历" : "连接 iPhone 课程日历", systemImage: "calendar.badge.plus")
                        }
                        if app.courseCalendarError == CampusSourceError.calendarPermission.localizedDescription,
                           let url = URL(string: UIApplication.openSettingsURLString) {
                            Link("打开日历权限设置", destination: url)
                        }

                        Button { showTermSettings = true } label: { Label("学期起始与节次时间", systemImage: "slider.horizontal.3") }

                        Toggle("显示周末", isOn: Binding(
                            get: { app.settings.showWeekend },
                            set: { app.settings.showWeekend = $0; app.saveSettings() }
                        ))
                        if !app.usesCourseCalendar {
                            Button { showChanges = true } label: { Label("课表异动记录 (\(app.changes.count))", systemImage: "clock.arrow.circlepath") }
                            Toggle("显示非本周淡化课程", isOn: Binding(
                                get: { app.settings.showNonCurrentWeek },
                                set: { app.settings.showNonCurrentWeek = $0; app.saveSettings() }
                            ))
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                    }
                }
            }
            .sheet(item: $selectedCourse) { course in
                CourseDetailSheet(course: course, week: app.selectedWeek)
            }
            .sheet(item: $selectedBlock) { block in
                NavigationStack {
                    List {
                        ForEach(Array(block.slots.enumerated()), id: \.offset) { _, slot in
                            Button {
                                selectedBlockCourse = slot.course
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(slot.course.name).foregroundStyle(.primary)
                                        Text(courseSummary(slot))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .navigationTitle("同一时段的课程")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { selectedBlock = nil }
                        }
                    }
                }
                .sheet(item: $selectedBlockCourse) { course in
                    CourseDetailSheet(course: course, week: app.selectedWeek)
                }
            }
            .sheet(isPresented: $showAddCustom) {
                AddCustomCourseSheet()
            }
            .sheet(isPresented: $showTermSettings) {
                TermAndPeriodEditorSheet()
            }
            .sheet(isPresented: $showChanges) {
                CourseChangesSheet()
            }
            .withAppRouteDestinations()
        }
    }

    // MARK: - Week Picker Bar

    private func selectWeek(_ week: Int) {
        let next = min(max(1, app.settings.termWeeks), max(1, week))
        guard next != app.selectedWeek else { return }
        HapticFeedback.selection()
        app.selectedWeek = next
    }

    private func courseSummary(_ slot: ScheduleSlot) -> String {
        let course = slot.course
        if let time = course.calendarTime {
            return [TermCalculator.timeRange(time), course.place].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        let status = slot.suspended ? "停课" : (slot.occurs(in: app.selectedWeek) ? "本周" : "非本周")
        return [status, "第 \(course.startPeriod)–\(course.endPeriod) 节", course.place]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var weekHeaderBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(1...max(1, app.settings.termWeeks), id: \.self) { w in
                        let isSel = (w == app.selectedWeek)
                        let isNow = (w == app.currentWeek)
                        Button {
                            selectWeek(w)
                        } label: {
                            HStack(spacing: 4) {
                                Text("第\(w)周")
                                    .font(.caption.weight(isSel ? .bold : .medium))
                                if isNow {
                                    Circle()
                                        .fill(isSel ? Color.white : CDSColors.brand)
                                        .frame(width: 5, height: 5)
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .foregroundStyle(isSel ? Color.white : CDSColors.inkPrimary(scheme))
                            .background {
                                if isSel {
                                    Capsule().fill(CDSColors.brandGradient)
                                } else {
                                    Capsule().fill(CDSColors.card(scheme))
                                }
                            }
                            .overlay(
                                Capsule().stroke(isSel ? Color.clear : CDSColors.hairline(scheme), lineWidth: 0.5)
                            )
                            .shadow(color: isSel ? CDSColors.brand.opacity(0.26) : .clear, radius: 6, y: 2)
                        }
                        .id(w)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            }
            .onAppear {
                proxy.scrollTo(app.selectedWeek, anchor: .center)
            }
            .onChange(of: app.selectedWeek) { week in
                withAnimation(app.settings.reduceMotion ? nil : .easeOut(duration: 0.23)) {
                    proxy.scrollTo(week, anchor: .center)
                }
            }
        }
    }

    // MARK: - Day Header with Holiday 休/班 tags

    private var dayHeaderRow: some View {
        let cal = Calendar(identifier: .gregorian)
        let todayISO = DateFormatters.isoDay.string(from: Date())

        return HStack(spacing: 0) {
            Text("\(cal.component(.month, from: weekStartDate))月")
                .font(.caption2.weight(.bold))
                .foregroundStyle(CDSColors.inkSecondary(scheme))
                .frame(width: timeColWidth)

            ForEach(0..<dayCount, id: \.self) { offset in
                let dt = cal.date(byAdding: .day, value: offset, to: weekStartDate) ?? weekStartDate
                let iso = DateFormatters.isoDay.string(from: dt)
                let isToday = (iso == todayISO)
                let hol = app.settings.holidayMark ? holidayMap[iso] : nil

                VStack(spacing: 3) {
                    HStack(spacing: 2) {
                        Text(TermCalculator.weekdayName(offset + 1).replacingOccurrences(of: "周", with: ""))
                            .font(.caption.weight(isToday ? .bold : .medium))
                            .foregroundStyle(isToday ? CDSColors.brandForeground(scheme) : CDSColors.inkPrimary(scheme))
                        if let hol = hol, (hol.off || app.settings.holidayRestMark) {
                            Text(hol.off ? "休" : "班")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 3.5)
                                .padding(.vertical, 1)
                                .background(hol.off ? CDSColors.success : CDSColors.warning, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                .onTapGesture {
                                    HapticFeedback.light()
                                    app.settings.holidayHidden.append(iso)
                                    app.saveSettings()
                                    app.showToast("已隐藏 \(iso) 节假日标记")
                                }
                        }
                    }
                    Text("\(cal.component(.day, from: dt))")
                        .font(.caption2.weight(isToday ? .bold : .medium).monospacedDigit())
                        .foregroundStyle(isToday ? Color.white : CDSColors.inkSecondary(scheme))
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 2)
                        .background {
                            if isToday {
                                Capsule().fill(CDSColors.brandGradient)
                            } else {
                                Color.clear
                            }
                        }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
        }
        .background(CDSColors.card(scheme))
    }

    // MARK: - Timetable Grid

    private var calendarGrid: some View {
        let calendar = Calendar.current
        let slots = weekSlots.compactMap { slot -> ScheduleSlot? in
            guard let time = slot.course.calendarTime, slot.course.dayOfWeek <= dayCount else { return nil }
            var slot = slot
            let start = TermCalculator.minuteOfDay(time.start)
            let end = calendar.isDate(time.start, inSameDayAs: time.end) ? TermCalculator.minuteOfDay(time.end) : 1440
            // The timetable stacks overlapping cards. Use minutes as grid indices for Calendar.
            slot.course.startPeriod = start + 1
            slot.course.endPeriod = max(start + 1, end)
            return slot
        }
        let firstHour = min(8, ((slots.map(\.course.startPeriod).min() ?? 481) - 1) / 60)
        let lastHour = max(21, ((slots.map(\.course.endPeriod).max() ?? 1260) + 59) / 60)
        let blocks = TimetableBlock.layout(slots, week: app.selectedWeek, days: dayCount, periods: 1440)

        return GeometryReader { geo in
            let colWidth = max(20, (geo.size.width - timeColWidth) / CGFloat(dayCount))
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(firstHour..<lastHour, id: \.self) { hour in
                        HStack(alignment: .top, spacing: 0) {
                            Text(TermCalculator.clockTime(hour * 60))
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: timeColWidth)
                            Rectangle().fill(CDSColors.hairline(scheme)).frame(height: 0.5)
                        }
                        .frame(height: rowHeight, alignment: .top)
                    }
                }
                ForEach(blocks) { block in
                    let width = colWidth - 4
                    let height = max(14, CGFloat(block.end - block.start + 1) * rowHeight / 60 - 2)
                    let x = timeColWidth + CGFloat(block.day - 1) * colWidth + 2
                    let y = CGFloat(block.start - 1 - firstHour * 60) * rowHeight / 60 + 1
                    courseBlock(block, width: width, height: height)
                        .position(x: x + width / 2, y: y + height / 2)
                }
            }
        }
        .frame(height: CGFloat(lastHour - firstHour) * rowHeight)
    }

    private var timetableGrid: some View {
        let totalHeight = CGFloat(periods.count) * rowHeight

        return GeometryReader { geo in
            let colWidth = max(20, (geo.size.width - timeColWidth) / CGFloat(dayCount))

            ZStack(alignment: .topLeading) {
                // Horizontal period dividers + left period time column
                VStack(spacing: 0) {
                    ForEach(periods) { p in
                        HStack(spacing: 0) {
                            VStack(spacing: 1) {
                                Text("\(p.period)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(CDSColors.inkPrimary(scheme))
                                Text(p.startText)
                                    .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(CDSColors.inkSecondary(scheme))
                                Text(p.endText)
                                    .font(.system(size: 8.5).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(width: timeColWidth, height: rowHeight)

                            Rectangle()
                                .fill(Color.clear)
                                .frame(height: rowHeight)
                                .overlay(alignment: .bottom) {
                                    Rectangle()
                                        .fill(CDSColors.hairline(scheme))
                                        .frame(height: 0.5)
                                }
                        }
                    }
                }

                ForEach(TimetableBlock.layout(weekSlots, week: app.selectedWeek, days: dayCount, periods: periods.count)) { block in
                    let width = colWidth - 4
                    let height = CGFloat(block.end - block.start + 1) * rowHeight - 4
                    let x = timeColWidth + CGFloat(block.day - 1) * colWidth + 2
                    let y = CGFloat(block.start - 1) * rowHeight + 2
                    courseBlock(block, width: width, height: height)
                        .position(x: x + width / 2, y: y + height / 2)
                }
            }
        }
        .frame(height: totalHeight)
    }

    @ViewBuilder
    private func courseBlock(_ block: TimetableBlock, width: CGFloat, height: CGFloat) -> some View {
        if let first = block.slots.first {
            let occurs = first.occurs(in: app.selectedWeek)
            let active = occurs && !first.suspended
            let overlaps = block.slots.count > 1
            let palette = CDSColors.coursePalette(scheme)
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            Button {
                HapticFeedback.light()
                if overlaps { selectedBlock = block } else { selectedCourse = first.course }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(first.course.name)
                        .font(.system(size: 10.5, weight: .bold))
                        .lineLimit(block.end > block.start ? 3 : 2)
                    if overlaps {
                        Text("另 \(block.slots.count - 1) 门")
                            .foregroundStyle(active ? IconAccent.blue.ink(scheme) : .secondary)
                    } else if !first.course.place.isEmpty {
                        Text("@\(first.course.place)").lineLimit(block.end > block.start ? 2 : 1)
                    }
                    if !active { Text(first.suspended ? "停课" : "非本周") }
                }
                .font(.system(size: 9, weight: .medium))
                .multilineTextAlignment(.leading)
                .foregroundStyle(active ? palette.fg : Color.secondary)
                .padding(5)
                .frame(width: width, height: height, alignment: .topLeading)
                .background(active ? palette.bg : Color.secondary.opacity(0.08), in: shape)
                .clipShape(shape)
                .overlay(shape.stroke(palette.border, lineWidth: 0.6))
            }
            .buttonStyle(ScalePressButtonStyle(scale: 0.96))
        }
    }
}
