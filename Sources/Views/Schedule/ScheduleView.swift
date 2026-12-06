import SwiftUI

struct ScheduleView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var selectedCourse: CourseBlock? = nil
    @State private var showAddCustom = false
    @State private var showTermSettings = false
    @State private var showChanges = false

    private let rowHeight: CGFloat = 58
    private let timeColWidth: CGFloat = 34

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
            schedule: app.schedule,
            settings: app.settings,
            adjustments: app.adjustments,
            week: app.selectedWeek,
            includeNonCurrent: app.settings.showNonCurrentWeek
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                weekHeaderBar
                dayHeaderRow
                Divider()
                ScrollView(.vertical, showsIndicators: false) {
                    timetableGrid
                        .padding(.bottom, 20)
                }
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("第 \(app.selectedWeek) 周")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        app.selectedWeek = app.currentWeek
                    } label: {
                        Text(app.selectedWeek == app.currentWeek ? "本周" : "回本周")
                            .font(.caption.weight(.semibold))
                    }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        showAddCustom = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    Menu {
                        Button {
                            Task {
                                do { try await app.syncScheduleFromURP() }
                                catch { app.showToast(error.localizedDescription) }
                            }
                        } label: { Label("从天工大教务同步课表", systemImage: "arrow.clockwise") }

                        Button { showTermSettings = true } label: { Label("学期起始与节次时间", systemImage: "slider.horizontal.3") }
                        Button { showChanges = true } label: { Label("课表异动记录 (\(app.changes.count))", systemImage: "clock.arrow.circlepath") }

                        Toggle("显示周末", isOn: Binding(
                            get: { app.settings.showWeekend },
                            set: { app.settings.showWeekend = $0; app.saveSettings() }
                        ))
                        Toggle("显示非本周淡化课程", isOn: Binding(
                            get: { app.settings.showNonCurrentWeek },
                            set: { app.settings.showNonCurrentWeek = $0; app.saveSettings() }
                        ))
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(item: $selectedCourse) { course in
                CourseDetailSheet(course: course, week: app.selectedWeek)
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
        }
    }

    // MARK: - Week Picker Bar

    private var weekHeaderBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(1...max(1, app.settings.termWeeks), id: \.self) { w in
                        let isSel = (w == app.selectedWeek)
                        let isNow = (w == app.currentWeek)
                        Button {
                            app.selectedWeek = w
                        } label: {
                            VStack(spacing: 1) {
                                Text("第\(w)周")
                                    .font(.caption.weight(isSel ? .bold : .medium))
                                if isNow {
                                    Circle()
                                        .fill(isSel ? Color.white : CDSColors.brand)
                                        .frame(width: 4, height: 4)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSel ? .white : CDSColors.inkPrimary(scheme))
                            .background(
                                isSel ? CDSColors.brand : CDSColors.card(scheme),
                                in: Capsule()
                            )
                        }
                        .id(w)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .onAppear {
                proxy.scrollTo(app.selectedWeek, anchor: .center)
            }
        }
    }

    // MARK: - Day Header with Holiday 休/班 tags

    private var dayHeaderRow: some View {
        let cal = Calendar(identifier: .gregorian)
        let todayISO = DateFormatters.isoDay.string(from: Date())

        return HStack(spacing: 0) {
            Text("\(cal.component(.month, from: weekStartDate))月")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: timeColWidth)

            ForEach(0..<dayCount, id: \.self) { offset in
                let dt = cal.date(byAdding: .day, value: offset, to: weekStartDate) ?? weekStartDate
                let iso = DateFormatters.isoDay.string(from: dt)
                let isToday = (iso == todayISO)
                let hol = app.settings.holidayMark ? holidayMap[iso] : nil

                VStack(spacing: 2) {
                    HStack(spacing: 2) {
                        Text(TermCalculator.weekdayName(offset + 1).replacingOccurrences(of: "周", with: ""))
                            .font(.caption.weight(isToday ? .bold : .medium))
                        if let hol = hol, (hol.off || app.settings.holidayRestMark) {
                            Text(hol.off ? "休" : "班")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 3)
                                .padding(.vertical, 1)
                                .background(hol.off ? CDSColors.success : CDSColors.warning, in: RoundedRectangle(cornerRadius: 3))
                                .onTapGesture {
                                    app.settings.holidayHidden.append(iso)
                                    app.saveSettings()
                                    app.showToast("已隐藏 \(iso) 节假日标记")
                                }
                        }
                    }
                    Text("\(cal.component(.day, from: dt))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isToday ? .white : .secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(isToday ? CDSColors.brand : Color.clear, in: Capsule())
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
        }
        .background(CDSColors.card(scheme))
    }

    // MARK: - Timetable Grid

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
                                    .font(.caption2.bold())
                                Text(p.startText)
                                    .font(.system(size: 8.5).monospacedDigit())
                                    .foregroundStyle(.secondary)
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

                // Course blocks
                ForEach(weekSlots) { slot in
                    if slot.course.dayOfWeek <= dayCount && !slot.movedAway {
                        let inCurrentWeek = slot.course.weeks.isEmpty || slot.course.weeks.contains(app.selectedWeek)
                        let startIdx = max(0, slot.course.startPeriod - 1)
                        let span = max(1, slot.course.endPeriod - slot.course.startPeriod + 1)
                        let x = timeColWidth + CGFloat(slot.course.dayOfWeek - 1) * colWidth + 1.5
                        let y = CGFloat(startIdx) * rowHeight + 1.5
                        let w = colWidth - 3
                        let h = CGFloat(span) * rowHeight - 3
                        let palette = CDSColors.coursePalette(for: slot.course.name, scheme: scheme)

                        Button {
                            selectedCourse = slot.course
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(slot.course.name)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .lineLimit(span >= 2 ? 3 : 2)
                                    .multilineTextAlignment(.leading)
                                if !slot.course.place.isEmpty {
                                    Text("@\(slot.course.place)")
                                        .font(.system(size: 9))
                                        .lineLimit(2)
                                        .opacity(0.85)
                                }
                                if !inCurrentWeek {
                                    Text("非本周")
                                        .font(.system(size: 8, weight: .bold))
                                        .opacity(0.75)
                                } else if slot.suspended {
                                    Text("停课")
                                        .font(.system(size: 8, weight: .bold))
                                }
                            }
                            .padding(4)
                            .frame(width: w, height: h, alignment: .topLeading)
                            .foregroundStyle(inCurrentWeek && !slot.suspended ? palette.fg : .secondary)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(inCurrentWeek && !slot.suspended ? palette.bg : Color.secondary.opacity(0.12))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(inCurrentWeek && !slot.suspended ? palette.border : Color.secondary.opacity(0.25), lineWidth: 0.6)
                            )
                            .opacity(inCurrentWeek && !slot.suspended ? 1.0 : 0.45)
                        }
                        .buttonStyle(.plain)
                        .position(x: x + w / 2, y: y + h / 2)
                    }
                }
            }
        }
        .frame(height: totalHeight)
    }
}
