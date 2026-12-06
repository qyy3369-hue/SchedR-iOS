import SwiftUI
import UIKit

struct ScheduleView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var selectedCourse: CourseBlock? = nil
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
            schedule: app.schedule,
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
                    timetableGrid
                        .padding(.bottom, 24)
                }
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("第 \(app.selectedWeek) 周")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        HapticFeedback.selection()
                        app.selectedWeek = app.currentWeek
                    } label: {
                        Text(app.selectedWeek == app.currentWeek ? "本周" : "回本周")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(
                                app.selectedWeek == app.currentWeek
                                    ? CDSColors.inkSecondary(scheme)
                                    : CDSColors.brandForeground(scheme)
                            )
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                app.selectedWeek == app.currentWeek
                                    ? CDSColors.elevatedSurface(scheme)
                                    : CDSColors.brandSoft(scheme),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        HapticFeedback.light()
                        showAddCustom = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CDSColors.brandForeground(scheme))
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
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CDSColors.brandForeground(scheme))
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
            .withAppRouteDestinations()
        }
    }

    // MARK: - Week Picker Bar

    private var weekHeaderBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(1...max(1, app.settings.termWeeks), id: \.self) { w in
                        let isSel = (w == app.selectedWeek)
                        let isNow = (w == app.currentWeek)
                        Button {
                            HapticFeedback.selection()
                            if app.settings.reduceMotion {
                                app.selectedWeek = w
                            } else {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.82)) {
                                    app.selectedWeek = w
                                }
                            }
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

                // Course blocks
                ForEach(weekSlots) { slot in
                    if slot.course.dayOfWeek <= dayCount && !slot.movedAway {
                        let inCurrentWeek = slot.course.weeks.isEmpty || slot.course.weeks.contains(app.selectedWeek)
                        let startIdx = max(0, slot.course.startPeriod - 1)
                        let span = max(1, slot.course.endPeriod - slot.course.startPeriod + 1)
                        let x = timeColWidth + CGFloat(slot.course.dayOfWeek - 1) * colWidth + 2
                        let y = CGFloat(startIdx) * rowHeight + 2
                        let w = colWidth - 4
                        let h = CGFloat(span) * rowHeight - 4
                        let palette = CDSColors.coursePalette(for: slot.course.name, scheme: scheme)
                        let isActive = inCurrentWeek && !slot.suspended

                        Button {
                            HapticFeedback.light()
                            selectedCourse = slot.course
                        } label: {
                            VStack(alignment: .leading, spacing: 2.5) {
                                Text(slot.course.name)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .lineLimit(span >= 2 ? 3 : 2)
                                    .multilineTextAlignment(.leading)
                                if !slot.course.place.isEmpty {
                                    Text("@\(slot.course.place)")
                                        .font(.system(size: 9, weight: .medium))
                                        .lineLimit(2)
                                        .opacity(0.86)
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
                            .padding(.horizontal, 5)
                            .padding(.vertical, 5)
                            .frame(width: w, height: h, alignment: .topLeading)
                            .foregroundStyle(isActive ? palette.fg : Color.secondary)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(isActive ? palette.bg : Color.secondary.opacity(0.11))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isActive ? palette.border : Color.secondary.opacity(0.22), lineWidth: 0.6)
                            )
                            .opacity(isActive ? 1.0 : 0.48)
                        }
                        .buttonStyle(ScalePressButtonStyle(scale: 0.96))
                        .position(x: x + w / 2, y: y + h / 2)
                    }
                }
            }
        }
        .frame(height: totalHeight)
    }
}
