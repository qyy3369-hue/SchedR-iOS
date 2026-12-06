import SwiftUI

struct CourseDetailSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    let course: CourseBlock
    let week: Int

    @State private var noteContent = ""
    @State private var noteKind: NoteKind = .note
    @State private var enableRemind = false
    @State private var remindDate = Date().addingTimeInterval(3600)
    @State private var showMoveSheet = false
    @State private var moveDay = 1
    @State private var moveStart = 1
    @State private var moveEnd = 2
    @State private var movePlace = ""
    @State private var courseType: String = "major"
    @State private var customAlias: String = ""

    private var notesForCourse: [CourseNote] {
        app.courseNotes.filter { $0.course == course.name }.sorted { $0.updatedAt > $1.updatedAt }
    }

    private var currentWeekAdjustment: CourseAdjustment? {
        app.adjustments.last { $0.courseKey == course.stableKey && $0.week == week }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("课程信息") {
                    LabeledContent("课程名称", value: course.name)
                    if let time = course.calendarTime {
                        LabeledContent("上课时间", value: "\(TermCalculator.weekdayName(course.dayOfWeek)) \(TermCalculator.timeRange(time))")
                    } else {
                        LabeledContent("上课时间", value: "\(TermCalculator.weekdayName(course.dayOfWeek)) 第\(course.startPeriod)-\(course.endPeriod)节")
                    }
                    if !course.place.isEmpty { LabeledContent("教室地点", value: course.place) }
                    if !course.teacher.isEmpty { LabeledContent("任课教师", value: course.teacher) }
                    if !course.campus.isEmpty { LabeledContent("校区", value: course.campus) }
                    LabeledContent("周次", value: course.weeksText.isEmpty ? course.weeks.map(String.init).joined(separator: ",") + "周" : course.weeksText)
                }

                if course.calendarTime == nil {
                    Section("第 \(week) 周临时调课 / 停课") {
                        if let adj = currentWeekAdjustment {
                            HStack {
                                Text(adj.kind == "suspend" ? "已设置本周停课" : "已调至 \(TermCalculator.weekdayName(adj.targetDayOfWeek)) 第\(adj.targetStartPeriod)-\(adj.targetEndPeriod)节")
                                    .font(.subheadline)
                                Spacer()
                                Button("撤销", role: .destructive) {
                                    app.adjustments.removeAll { $0.id == adj.id }
                                    app.saveAdjustments()
                                    app.showToast("已撤销本周调课")
                                }
                            }
                        } else {
                            Button {
                                let adj = CourseAdjustment(courseKey: course.stableKey, courseName: course.name, week: week, kind: "suspend")
                                app.adjustments.append(adj)
                                app.saveAdjustments()
                                app.showToast("已标记第 \(week) 周停课")
                            } label: {
                                Label("标记第 \(week) 周停课", systemImage: "pause.circle")
                            }

                            Button {
                                moveDay = course.dayOfWeek
                                moveStart = course.startPeriod
                                moveEnd = course.endPeriod
                                movePlace = course.place
                                showMoveSheet = true
                            } label: {
                                Label("调课至其他时间 / 教室", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                    }
                }

                Section("课程笔记与提醒") {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("类型", selection: $noteKind) {
                            ForEach(NoteKind.allCases, id: \.self) { k in
                                Text(k.label).tag(k)
                            }
                        }
                        .pickerStyle(.segmented)

                        TextField("记录作业、重点或课堂笔记...", text: $noteContent, axis: .vertical)
                            .lineLimit(2...4)

                        Toggle("设置到期本地提醒", isOn: $enableRemind)
                        if enableRemind {
                            DatePicker("提醒时间", selection: $remindDate, in: Date()...)
                        }

                        Button("保存笔记") {
                            let text = noteContent.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !text.isEmpty else { return }
                            let note = CourseNote(
                                course: course.name,
                                kind: noteKind,
                                content: text,
                                remindAt: enableRemind ? remindDate.timeIntervalSince1970 * 1000 : nil,
                                remindText: text
                            )
                            app.courseNotes.insert(note, at: 0)
                            app.saveCourseNotes()
                            noteContent = ""
                            enableRemind = false
                            app.showToast("已保存课程笔记")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CDSColors.brand)
                        .disabled(noteContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    ForEach(notesForCourse) { note in
                        HStack(alignment: .top, spacing: 10) {
                            Button {
                                if let idx = app.courseNotes.firstIndex(where: { $0.id == note.id }) {
                                    app.courseNotes[idx].done.toggle()
                                    app.saveCourseNotes()
                                }
                            } label: {
                                Image(systemName: note.done ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(note.done ? CDSColors.success : .secondary)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    PillBadge(text: note.kind.label, color: CDSColors.brand)
                                    if let r = note.remindAt {
                                        Text(DateFormatters.cnDateTime.string(from: Date(timeIntervalSince1970: r / 1000)))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(note.content)
                                    .font(.subheadline)
                                    .strikethrough(note.done)
                            }
                        }
                    }
                    .onDelete { idxs in
                        let ids = idxs.map { notesForCourse[$0].id }
                        app.courseNotes.removeAll { ids.contains($0.id) }
                        app.saveCourseNotes()
                    }
                }

                Section("分类与显示") {
                    Picker("课程分类（用于课表洞察）", selection: $courseType) {
                        Text("专业课").tag("major")
                        Text("公共课").tag("pub")
                        Text("选修课").tag("ele")
                        Text("实验/实训").tag("exp")
                    }
                    .onChange(of: courseType) { newVal in
                        var meta = app.settings.courseMeta[course.name] ?? CourseMeta(type: newVal)
                        meta.type = newVal
                        app.settings.courseMeta[course.name] = meta
                        app.saveSettings()
                    }

                    if course.calendarTime == nil {
                        HStack {
                            TextField("自定义简称（可选）", text: $customAlias)
                            Button("应用") {
                                let trimmed = customAlias.trimmingCharacters(in: .whitespaces)
                                if trimmed.isEmpty {
                                    app.settings.nameOverrides.removeValue(forKey: course.name)
                                } else {
                                    app.settings.nameOverrides[course.name] = trimmed
                                }
                                app.saveSettings()
                                app.showToast("已更新课程显示名")
                            }
                        }

                        Button("在课表中隐藏此排课", role: .destructive) {
                            if !app.settings.hiddenCourses.contains(course.stableKey) {
                                app.settings.hiddenCourses.append(course.stableKey)
                                app.saveSettings()
                                app.showToast("已隐藏该课程，可在设置中恢复")
                                dismiss()
                            }
                        }
                    }
                }
            }
            .navigationTitle("课程详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                courseType = app.settings.courseMeta[course.name]?.type ?? CourseMeta.inferType(for: course.name)
                customAlias = app.settings.nameOverrides[course.name] ?? ""
            }
            .sheet(isPresented: $showMoveSheet) {
                NavigationStack {
                    Form {
                        Picker("调整到星期", selection: $moveDay) {
                            ForEach(1...7, id: \.self) { d in Text(TermCalculator.weekdayName(d)).tag(d) }
                        }
                        Stepper("起始节：第 \(moveStart) 节", value: $moveStart, in: 1...12)
                        Stepper("结束节：第 \(moveEnd) 节", value: $moveEnd, in: moveStart...12)
                        TextField("新教室（留空保持原教室）", text: $movePlace)
                    }
                    .navigationTitle("第 \(week) 周调课")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { showMoveSheet = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("保存") {
                                let adj = CourseAdjustment(
                                    courseKey: course.stableKey,
                                    courseName: course.name,
                                    week: week,
                                    kind: "move",
                                    targetDayOfWeek: moveDay,
                                    targetStartPeriod: moveStart,
                                    targetEndPeriod: max(moveStart, moveEnd),
                                    targetPlace: movePlace.trimmingCharacters(in: .whitespaces)
                                )
                                app.adjustments.append(adj)
                                app.saveAdjustments()
                                showMoveSheet = false
                                app.showToast("已保存第 \(week) 周调课")
                            }
                        }
                    }
                }
            }
        }
    }
}
