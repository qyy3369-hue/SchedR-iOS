import SwiftUI

struct AddCustomCourseSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var place = ""
    @State private var teacher = ""
    @State private var dayOfWeek = 1
    @State private var startPeriod = 1
    @State private var endPeriod = 2
    @State private var startWeek = 1
    @State private var endWeek = 16
    @State private var parityMode = 0 // 0=全周, 1=单周, 2=双周

    var body: some View {
        NavigationStack {
            Form {
                Section("课程内容") {
                    TextField("课程名称", text: $name)
                    TextField("上课教室", text: $place)
                    TextField("任课教师（可选）", text: $teacher)
                }
                Section("时间与周次") {
                    Picker("星期", selection: $dayOfWeek) {
                        ForEach(1...7, id: \.self) { d in Text(TermCalculator.weekdayName(d)).tag(d) }
                    }
                    Stepper("起始节：第 \(startPeriod) 节", value: $startPeriod, in: 1...12)
                    Stepper("结束节：第 \(endPeriod) 节", value: $endPeriod, in: startPeriod...12)
                    Stepper("开始周：第 \(startWeek) 周", value: $startWeek, in: 1...30)
                    Stepper("结束周：第 \(endWeek) 周", value: $endWeek, in: startWeek...30)
                    Picker("单双周", selection: $parityMode) {
                        Text("每周").tag(0)
                        Text("仅单周").tag(1)
                        Text("仅双周").tag(2)
                    }
                    .pickerStyle(.segmented)
                }

                if !app.settings.customCourses.isEmpty {
                    Section("已添加的自定义课程") {
                        ForEach(app.settings.customCourses) { c in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.name).font(.subheadline.weight(.semibold))
                                Text("\(TermCalculator.weekdayName(c.dayOfWeek)) 第\(c.startPeriod)-\(c.endPeriod)节 · \(c.startWeek)-\(c.endWeek)周 \(c.place)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { idxs in
                            app.settings.customCourses.remove(atOffsets: idxs)
                            app.saveSettings()
                        }
                    }
                }
            }
            .navigationTitle("添加自定义课程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let c = CustomCourse(
                            name: trimmed,
                            place: place.trimmingCharacters(in: .whitespaces),
                            teacher: teacher.trimmingCharacters(in: .whitespaces),
                            dayOfWeek: dayOfWeek,
                            startPeriod: startPeriod,
                            endPeriod: max(startPeriod, endPeriod),
                            startWeek: startWeek,
                            endWeek: max(startWeek, endWeek),
                            oddOnly: parityMode == 1,
                            evenOnly: parityMode == 2
                        )
                        app.settings.customCourses.append(c)
                        app.saveSettings()
                        app.showToast("已添加自定义课程")
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

struct TermAndPeriodEditorSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var termStartDate: Date = Date()
    @State private var termWeeks: Int = 18
    @State private var periods: [PeriodTime] = PeriodTime.tguDefaults

    var body: some View {
        NavigationStack {
            Form {
                Section("学期设置") {
                    DatePicker("第 1 周周一日期", selection: $termStartDate, displayedComponents: .date)
                    Stepper("本学期总周数：\(termWeeks) 周", value: $termWeeks, in: 4...30)
                    Button("恢复天工大默认节次时间") {
                        periods = PeriodTime.tguDefaults
                    }
                }

                Section("每节课起止时间") {
                    ForEach($periods) { $p in
                        HStack {
                            Text("第 \(p.period) 节")
                                .font(.subheadline.weight(.medium))
                                .frame(width: 60, alignment: .leading)
                            Spacer()
                            TimeMiniPicker(hour: $p.startHour, minute: $p.startMinute)
                            Text("-")
                            TimeMiniPicker(hour: $p.endHour, minute: $p.endMinute)
                        }
                    }
                }
            }
            .navigationTitle("学期与作息时间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        app.settings.termStartISO = DateFormatters.isoDay.string(from: termStartDate)
                        app.settings.termWeeks = termWeeks
                        app.settings.periodTimes = periods
                        app.saveSettings()
                        app.selectedWeek = app.currentWeek
                        app.showToast("作息与学期设置已保存")
                        dismiss()
                    }
                }
            }
            .onAppear {
                let t = app.currentTerm
                termStartDate = app.settings.effectiveTermStart(xnm: t.xnm, term: t.term)
                termWeeks = app.settings.termWeeks
                periods = app.settings.resolvedPeriodTimes()
            }
        }
    }
}

private struct TimeMiniPicker: View {
    @Binding var hour: Int
    @Binding var minute: Int

    var body: some View {
        HStack(spacing: 2) {
            Picker("", selection: $hour) {
                ForEach(6...23, id: \.self) { h in Text(String(format: "%02d", h)).tag(h) }
            }
            .labelsHidden()
            .frame(width: 48)
            Text(":")
            Picker("", selection: $minute) {
                ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { m in Text(String(format: "%02d", m)).tag(m) }
            }
            .labelsHidden()
            .frame(width: 48)
        }
    }
}

struct CourseChangesSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if app.changes.isEmpty {
                    Text("每次从教务同步课表后，系统会自动比对并在此留档新增、取消与时间/教室调整。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(app.changes) { ch in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                PillBadge(
                                    text: ch.type == "added" ? "新增" : (ch.type == "removed" ? "移除" : "调整"),
                                    color: ch.type == "added" ? CDSColors.success : (ch.type == "removed" ? CDSColors.danger : CDSColors.warning)
                                )
                                Text(ch.course).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(DateFormatters.cnDateTime.string(from: Date(timeIntervalSince1970: Double(ch.detectedAt) / 1000)))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(ch.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("课表异动留档")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if !app.changes.isEmpty {
                    ToolbarItem(placement: .destructiveAction) {
                        Button("清空") {
                            app.changes = []
                            JSONFileStore.save(app.changes, fileName: "course_changes.json")
                        }
                    }
                }
            }
        }
    }
}
