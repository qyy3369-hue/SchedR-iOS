import SwiftUI
import Charts
import UIKit

struct ScoresSubView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var selectedTerm: String = "全部"
    @State private var searchText: String = ""
    private var isLoading: Bool { app.activeURPSync == .scores }

    private var allTerms: [String] {
        let terms = Array(Set(app.scoresSnapshot.items.map(\.term).filter { !$0.isEmpty })).sorted(by: >)
        return ["全部"] + terms
    }

    private var filtered: [ScoreItem] {
        app.scoresSnapshot.items.filter { item in
            let termOK = selectedTerm == "全部" || item.term == selectedTerm
            let q = searchText.trimmingCharacters(in: .whitespaces)
            let qOK = q.isEmpty || item.course.localizedCaseInsensitiveContains(q) || item.teacher.localizedCaseInsensitiveContains(q)
            return termOK && qOK
        }
    }

    var body: some View {
        let stats = ScoreStats.compute(filtered)

        ScrollView {
            VStack(spacing: 14) {
                // Summary metrics
                HStack(spacing: 10) {
                    MetricBox(title: "加权平均分", value: stats.weightedAverage.map { String(format: "%.2f", $0) } ?? "--", accent: CDSColors.brandForeground(scheme))
                    MetricBox(title: "加权绩点", value: stats.weightedGPA.map { String(format: "%.3f", $0) } ?? "--", accent: CDSColors.inkPrimary(scheme))
                    MetricBox(title: "总学分", value: String(format: "%.1f", stats.totalCredits), accent: CDSColors.inkPrimary(scheme))
                }

                // Distribution chart
                if stats.numericCount > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("成绩分布")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(String(format: "通过率 %.0f%% · 专业课 %.0f%%", stats.passRate * 100, stats.majorRatio * 100))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        let bands = [
                            ("90+", stats.excellentCount),
                            ("80-89", stats.goodCount),
                            ("70-79", stats.middleCount),
                            ("60-69", stats.passBandCount),
                            ("<60", stats.failBandCount)
                        ]
                        Chart(bands, id: \.0) { label, count in
                            BarMark(x: .value("分数段", label), y: .value("门数", count))
                                .foregroundStyle(label == "<60" ? CDSColors.danger : CDSColors.inkSecondary(scheme))
                                .cornerRadius(6)
                        }
                        .frame(height: 140)
                    }
                    .cdsCard(style: app.settings.styleMode)
                }

                // Controls
                HStack(spacing: 10) {
                    Picker("学期", selection: $selectedTerm) {
                        ForEach(allTerms, id: \.self) { t in Text(t).tag(t) }
                    }
                    .pickerStyle(.menu)

                    Spacer()

                    Button {
                        Task { await app.syncFromURP(.scores) }
                    } label: {
                        Label(isLoading ? "同步中..." : "刷新成绩", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CDSColors.brand)
                    .disabled(isLoading)
                }

                TextField("搜索课程或教师...", text: $searchText)
                    .padding(10)
                    .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 10))

                if filtered.isEmpty {
                    EmptyStateCard(
                        icon: "chart.bar.doc.horizontal",
                        title: "暂无成绩记录",
                        subtitle: "点击「刷新成绩」从天工大教务系统同步全部已通过及本学期成绩"
                    )
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.course)
                                        .font(.subheadline.weight(.semibold))
                                    HStack(spacing: 8) {
                                        if !item.term.isEmpty { Text(item.term) }
                                        if !item.credit.isEmpty { Text("\(item.credit) 学分") }
                                        if !item.nature.isEmpty { Text(item.nature) }
                                    }
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    let pass = (item.numericScore ?? 60) >= 60
                                    Text(item.score.isEmpty ? "--" : item.score)
                                        .font(.title3.bold().monospacedDigit())
                                        .foregroundStyle(pass ? CDSColors.inkPrimary(scheme) : CDSColors.danger)
                                    if !item.gpa.isEmpty {
                                        Text("绩点 \(item.gpa)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .cdsCard(style: app.settings.styleMode, padding: 12)
                        }
                    }
                }
            }
            .padding(16)
        }
        .refreshable {
            await app.syncFromURP(.scores)
        }
    }
}

private struct MetricBox: View {
    let title: String
    let value: String
    let accent: Color

    var body: some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(accent)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .cdsCard(padding: 10)
    }
}

// MARK: - Exams SubView

struct ExamsSubView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            TimelineView(.everyMinute) { timeline in
                let exams = ExamCountdown.merge(reminders: app.examReminders, official: app.examsSnapshot.items, today: timeline.date)
                VStack(spacing: 12) {
                    toolbar(count: exams.count)

                    if let error = app.examReminderError {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(error, systemImage: "exclamationmark.circle")
                                .font(.subheadline)
                            if error == CampusSourceError.remindersPermission.localizedDescription,
                               let url = URL(string: UIApplication.openSettingsURLString) {
                                Button("打开提醒事项权限设置") { openURL(url) }
                                    .font(.subheadline.weight(.medium))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cdsCard(style: app.settings.styleMode)
                    }

                    if exams.isEmpty && !app.refreshingExamReminders && app.activeURPSync != .exams {
                        EmptyStateCard(
                            icon: "calendar.badge.clock",
                            title: "暂无考试安排",
                            subtitle: "点「刷新」同步教务考试安排与提醒事项。"
                        )
                    }
                    ForEach(exams) { exam in
                        examCard(exam, date: timeline.date)
                    }
                }
                .padding(16)
            }
        }
        .task { await app.refreshExamReminders(interactive: false) }
        .refreshable { await refreshAllExams() }
    }

    private var isRefreshingExams: Bool {
        app.refreshingExamReminders || app.activeURPSync == .exams
    }

    private func refreshAllExams() async {
        await app.refreshExamReminders()
        if !app.settings.account.isEmpty {
            await app.syncFromURP(.exams)
        }
    }

    private func toolbar(count: Int) -> some View {
        HStack {
            Text("共 \(count) 项考试")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                Task { await refreshAllExams() }
            } label: {
                Label(isRefreshingExams ? "同步中" : "刷新", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(CDSColors.brand)
            .disabled(isRefreshingExams)

            Menu {
                Button("仅刷新教务考试") {
                    Task { await app.syncFromURP(.exams) }
                }
                .disabled(app.activeURPSync == .exams)
                Button("仅刷新提醒事项") {
                    Task { await app.refreshExamReminders() }
                }
                .disabled(app.refreshingExamReminders)
            } label: {
                Image(systemName: "ellipsis.circle").font(.title3)
            }
            .accessibilityLabel("考试来源")
        }
    }

    private func examCard(_ exam: ExamCountdown, date: Date) -> some View {
        let days = exam.days(from: date)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top) {
                Text(exam.title).font(.headline)
                Spacer(minLength: 8)
                if let days {
                    PillBadge(text: days < 0 ? "已过期" : (days == 0 ? "今天" : "还有 \(days) 天"),
                              color: days < 0 ? .secondary : (days <= 3 ? CDSColors.danger : CDSColors.brand))
                } else {
                    PillBadge(text: "日期待定", color: .secondary)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                if !exam.timeText.isEmpty { Label(exam.timeText, systemImage: "clock") }
                if !exam.notes.isEmpty { Text(exam.notes) }
                if !exam.place.isEmpty && !exam.notes.contains(exam.place) {
                    Label(exam.place, systemImage: "mappin.and.ellipse")
                }
                if !exam.seat.isEmpty && !exam.notes.contains("座位") {
                    Label("座位 \(exam.seat)", systemImage: "number")
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)

            Text(exam.isReminder ? "提醒事项" : "教务系统")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cdsCard(style: app.settings.styleMode)
    }
}

// MARK: - CET-4/6 & Study Notes SubView

struct CETAndNotesSubView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var newNoteTitle = ""
    @State private var newNoteContent = ""
    @State private var noteSection: StudySection = .six
    @State private var showDateEditor = false
    @State private var cetDate = Date()

    private var cetDaysLeft: Int {
        let target = DateFormatters.isoDay.date(from: app.settings.cetExamDateISO) ?? Date()
        return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: target)).day ?? 0
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                // CET Countdown Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        PillBadge(text: "四六级倒计时", color: CDSColors.brand)
                        Spacer()
                        Button("修改日期") {
                            cetDate = DateFormatters.isoDay.date(from: app.settings.cetExamDateISO) ?? Date()
                            showDateEditor = true
                        }
                        .font(.caption)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(app.settings.cetExamName)
                            .font(.headline)
                        Spacer()
                        Text(cetDaysLeft >= 0 ? "\(cetDaysLeft)" : "已过")
                            .font(.system(size: 36, weight: .bold).monospacedDigit())
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                        if cetDaysLeft >= 0 {
                            Text("天").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Text("目标日期：\(app.settings.cetExamDateISO)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .cdsCard(style: app.settings.styleMode)

                // Study Notes
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("学习便签")
                            .font(.headline)
                        Spacer()
                        Picker("分类", selection: $noteSection) {
                            ForEach(StudySection.allCases, id: \.self) { s in Text(s.label).tag(s) }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                    }

                    TextField("标题（如：听力精听 / 作文模板）", text: $newNoteTitle)
                        .padding(10)
                        .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                    TextField("内容详情...", text: $newNoteContent, axis: .vertical)
                        .lineLimit(2...4)
                        .padding(10)
                        .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                    Button("添加便签") {
                        let t = newNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        let c = newNoteContent.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !t.isEmpty || !c.isEmpty else { return }
                        app.studyNotes.insert(StudyNote(section: noteSection, title: t.isEmpty ? "学习笔记" : t, content: c), at: 0)
                        app.saveStudyNotes()
                        newNoteTitle = ""; newNoteContent = ""
                        app.showToast("已保存学习便签")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CDSColors.brand)
                }
                .cdsCard(style: app.settings.styleMode)

                let list = app.studyNotes
                    .filter { $0.section == noteSection }
                    .sorted { ($0.pinned ? 1 : 0, $0.updatedAt) > ($1.pinned ? 1 : 0, $1.updatedAt) }

                ForEach(list) { note in
                    HStack(alignment: .top, spacing: 10) {
                        Button {
                            if let i = app.studyNotes.firstIndex(where: { $0.id == note.id }) {
                                app.studyNotes[i].done.toggle()
                                app.saveStudyNotes()
                            }
                        } label: {
                            Image(systemName: note.done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(note.done ? CDSColors.success : .secondary)
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                if note.pinned { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(CDSColors.warning) }
                                Text(note.title).font(.subheadline.weight(.semibold)).strikethrough(note.done)
                            }
                            if !note.content.isEmpty {
                                Text(note.content).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button {
                            if let i = app.studyNotes.firstIndex(where: { $0.id == note.id }) {
                                app.studyNotes[i].pinned.toggle()
                                app.saveStudyNotes()
                            }
                        } label: {
                            Image(systemName: note.pinned ? "pin.slash" : "pin")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        Button(role: .destructive) {
                            app.studyNotes.removeAll { $0.id == note.id }
                            app.saveStudyNotes()
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .cdsCard(style: app.settings.styleMode, padding: 12)
                }
            }
            .padding(16)
        }
        .sheet(isPresented: $showDateEditor) {
            NavigationStack {
                Form {
                    TextField("考试名称", text: $app.settings.cetExamName)
                    DatePicker("考试日期", selection: $cetDate, displayedComponents: .date)
                }
                .navigationTitle("设置四六级倒计时")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { showDateEditor = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            app.settings.cetExamDateISO = DateFormatters.isoDay.string(from: cetDate)
                            app.saveSettings()
                            showDateEditor = false
                        }
                    }
                }
            }
        }
    }
}
