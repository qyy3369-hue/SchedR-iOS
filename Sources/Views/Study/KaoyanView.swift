import SwiftUI

struct KaoyanSubView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var mode: Int = 0 // 0=择校推荐, 1=分数线库, 2=408目录, 3=院校库, 4=复习计划
    @State private var keyword: String = ""
    @State private var onlyDoubleFirst: Bool = false
    @State private var filterTier: SchoolTier? = nil
    @State private var newTaskTitle: String = ""
    @State private var newTaskStage: Int = 0

    private let repo = KaoyanRepository.shared
    private let stageTitles = ["基础阶段 (3-6月)", "强化阶段 (7-9月)", "冲刺阶段 (10-11月)", "押题阶段 (12月)"]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([(0, "择校推荐"), (1, "分数线库"), (2, "408目录"), (3, "院校库"), (4, "复习计划")], id: \.0) { idx, title in
                        Button {
                            mode = idx
                        } label: {
                            Text(title)
                                .font(.caption.weight(mode == idx ? .bold : .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .foregroundStyle(mode == idx ? .white : CDSColors.inkPrimary(scheme))
                                .background(mode == idx ? CDSColors.brand : CDSColors.card(scheme), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
            }

            ScrollView {
                VStack(spacing: 12) {
                    switch mode {
                    case 0: recommendView
                    case 1: scoreDBView
                    case 2: offeringsView
                    case 3: unitsView
                    default: planView
                    }
                }
                .padding(16)
            }
        }
    }

    // MARK: - 0. Recommend Engine

    private var recommendView: some View {
        let results = repo.recommend(profile: app.kaoyanProfile, limit: 40)
        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                Text("择校画像配置（离线匹配 \(repo.schoolScores.count) 条专业数据）")
                    .font(.subheadline.weight(.semibold))

                HStack {
                    Text("本科层次").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $app.kaoyanProfile.undergraduateTier) {
                        ForEach(SchoolTier.allCases, id: \.self) { t in Text(t.rawValue).tag(t) }
                    }
                    .onChange(of: app.kaoyanProfile.undergraduateTier) { _ in app.saveKaoyan() }
                }
                HStack {
                    Text("报考倾向").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $app.kaoyanProfile.ambition) {
                        ForEach(KaoyanAmbition.allCases, id: \.self) { a in Text(a.rawValue).tag(a) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                    .onChange(of: app.kaoyanProfile.ambition) { _ in app.saveKaoyan() }
                }
                HStack(spacing: 8) {
                    TextField("意向专业/代码（如 计算机 / 0812）", text: $app.kaoyanProfile.major)
                        .padding(8)
                        .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                        .onChange(of: app.kaoyanProfile.major) { _ in app.saveKaoyan() }
                    TextField("意向地区", text: $app.kaoyanProfile.region)
                        .frame(width: 96)
                        .padding(8)
                        .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                        .onChange(of: app.kaoyanProfile.region) { _ in app.saveKaoyan() }
                }
                Toggle("接受考数学", isOn: $app.kaoyanProfile.acceptMath)
                    .font(.caption)
                    .onChange(of: app.kaoyanProfile.acceptMath) { _ in app.saveKaoyan() }
            }
            .cdsCard(style: app.settings.styleMode)

            LazyVStack(spacing: 8) {
                ForEach(results) { rec in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            PillBadge(
                                text: rec.tier.rawValue,
                                color: rec.tier == .reach ? CDSColors.danger : (rec.tier == .match ? CDSColors.brand : CDSColors.success)
                            )
                            Text(rec.school.name).font(.subheadline.weight(.bold))
                            PillBadge(text: rec.school.tier.rawValue, color: .secondary)
                            Spacer()
                            Text("\(rec.score)分").font(.caption.bold()).foregroundStyle(CDSColors.brandForeground(scheme))
                        }
                        Text("\(rec.school.majorCode) \(rec.school.majorName) · \(rec.school.province)")
                            .font(.caption)
                        HStack(spacing: 12) {
                            if rec.school.averageScore > 0 { Text("均线 \(rec.school.averageScore)") }
                            if rec.school.quota > 0 { Text("拟招 \(rec.school.quota) 人") }
                            if rec.school.admitRatio > 0 { Text(String(format: "报录比 %.1f:1", rec.school.admitRatio)) }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        if !rec.reasons.isEmpty {
                            Text(rec.reasons.joined(separator: " · "))
                                .font(.caption2)
                                .foregroundStyle(CDSColors.brandForeground(scheme))
                        }
                    }
                    .cdsCard(style: app.settings.styleMode, padding: 12)
                }
            }
        }
    }

    // MARK: - 1. Score Database (schools.json)

    private var scoreDBView: some View {
        let items = Array(repo.searchScores(keyword: keyword, tier: filterTier, province: "").prefix(80))
        return VStack(spacing: 10) {
            HStack {
                TextField("搜索院校 / 专业 / 省份 / 代码...", text: $keyword)
                    .padding(10)
                    .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 10))
                Picker("层次", selection: $filterTier) {
                    Text("全部").tag(SchoolTier?.none)
                    ForEach(SchoolTier.allCases, id: \.self) { t in Text(t.rawValue).tag(SchoolTier?.some(t)) }
                }
                .pickerStyle(.menu)
            }
            Text("离线收录 \(repo.schoolScores.count) 条专业分数线，展示前 \(items.count) 条")
                .font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)

            LazyVStack(spacing: 8) {
                ForEach(items) { s in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(s.name).font(.subheadline.weight(.bold))
                            PillBadge(text: s.tier.rawValue, color: CDSColors.brand)
                            Spacer()
                            Text("\(s.province)").font(.caption2).foregroundStyle(.secondary)
                        }
                        Text("\(s.majorCode) \(s.majorName)").font(.caption)
                        HStack(spacing: 10) {
                            Text("近年复试线: \(s.scoreLast) / \(s.scorePrev)")
                            Text("计划 \(s.quota)")
                            if s.admitRatio > 0 { Text(String(format: "报录比 %.1f", s.admitRatio)) }
                        }
                        .font(.caption2).foregroundStyle(.secondary)
                    }
                    .cdsCard(style: app.settings.styleMode, padding: 12)
                }
            }
        }
    }

    // MARK: - 2. 408 Offerings (offerings.json)

    private var offeringsView: some View {
        let items = Array(repo.searchOfferings(keyword: keyword, onlyDoubleFirst: onlyDoubleFirst).prefix(80))
        return VStack(spacing: 10) {
            TextField("搜索 408 院校 / 学院 / 专业 / 地区...", text: $keyword)
                .padding(10)
                .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 10))
            Toggle("仅看双一流高校", isOn: $onlyDoubleFirst).font(.caption)

            LazyVStack(spacing: 8) {
                ForEach(items) { o in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(o.school).font(.subheadline.weight(.bold))
                            PillBadge(text: o.degreeType, color: CDSColors.brandAccent)
                            Spacer()
                            Text(o.region).font(.caption2).foregroundStyle(.secondary)
                        }
                        Text("\(o.college)").font(.caption).foregroundStyle(.secondary)
                        Text("\(o.majorCode) \(o.majorName) · \(o.p)").font(.caption)
                    }
                    .cdsCard(style: app.settings.styleMode, padding: 12)
                }
            }
        }
    }

    // MARK: - 3. Units Directory (units.json)

    private var unitsView: some View {
        let items = Array(repo.searchUnits(keyword: keyword, onlyDoubleFirst: onlyDoubleFirst).prefix(100))
        return VStack(spacing: 10) {
            TextField("搜索全国 \(repo.units.count) 所研招单位 / 省市...", text: $keyword)
                .padding(10)
                .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 10))
            Toggle("仅看双一流", isOn: $onlyDoubleFirst).font(.caption)

            LazyVStack(spacing: 8) {
                ForEach(items) { u in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(u.name).font(.subheadline.weight(.semibold))
                            Text("\(u.region) · \(u.department)").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 4) {
                            if u.selfMarking { PillBadge(text: "自划线", color: CDSColors.danger) }
                            if u.doubleFirstClass { PillBadge(text: "双一流", color: CDSColors.brand) }
                            if u.hasGraduateSchool { PillBadge(text: "研院", color: CDSColors.success) }
                        }
                    }
                    .cdsCard(style: app.settings.styleMode, padding: 12)
                }
            }
        }
    }

    // MARK: - 4. Four-Stage Study Plan

    private var planView: some View {
        let examDate = DateFormatters.isoDay.date(from: app.kaoyanPlan.target.examDate) ?? Date()
        let daysLeft = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: examDate)).day ?? 0
        let doneCount = app.kaoyanPlan.tasks.filter(\.done).count

        return VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    PillBadge(text: "考研初试倒计时", color: CDSColors.danger)
                    Spacer()
                    Text("\(doneCount)/\(app.kaoyanPlan.tasks.count) 已完成").font(.caption).foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(app.kaoyanPlan.target.school.isEmpty ? "目标院校待填写" : "\(app.kaoyanPlan.target.school) · \(app.kaoyanPlan.target.major)")
                        .font(.headline)
                    Spacer()
                    Text(daysLeft >= 0 ? "\(daysLeft) 天" : "已结束")
                        .font(.title2.bold().monospacedDigit())
                        .foregroundStyle(CDSColors.brandForeground(scheme))
                }
                HStack(spacing: 8) {
                    TextField("目标院校", text: $app.kaoyanPlan.target.school)
                        .padding(8).background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                        .onChange(of: app.kaoyanPlan.target.school) { _ in app.saveKaoyan() }
                    TextField("目标专业", text: $app.kaoyanPlan.target.major)
                        .padding(8).background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                        .onChange(of: app.kaoyanPlan.target.major) { _ in app.saveKaoyan() }
                }
            }
            .cdsCard(style: app.settings.styleMode)

            HStack {
                TextField("添加自定义复习任务...", text: $newTaskTitle)
                    .padding(10).background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 10))
                Picker("", selection: $newTaskStage) {
                    ForEach(0..<4, id: \.self) { i in Text("阶段\(i + 1)").tag(i) }
                }
                .pickerStyle(.menu)
                Button("添加") {
                    let t = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !t.isEmpty else { return }
                    app.kaoyanPlan.tasks.append(KaoyanPlanTask(stage: newTaskStage, title: t))
                    app.saveKaoyan()
                    newTaskTitle = ""
                }
                .buttonStyle(.borderedProminent)
                .tint(CDSColors.brand)
            }

            ForEach(0..<4, id: \.self) { stage in
                let tasks = app.kaoyanPlan.tasks.filter { $0.stage == stage }
                VStack(alignment: .leading, spacing: 8) {
                    Text(stageTitles[stage]).font(.subheadline.weight(.bold))
                    ForEach(tasks) { task in
                        HStack {
                            Button {
                                if let idx = app.kaoyanPlan.tasks.firstIndex(where: { $0.id == task.id }) {
                                    app.kaoyanPlan.tasks[idx].done.toggle()
                                    app.saveKaoyan()
                                }
                            } label: {
                                Image(systemName: task.done ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(task.done ? CDSColors.success : .secondary)
                            }
                            .buttonStyle(.plain)
                            Text(task.title).font(.subheadline).strikethrough(task.done)
                            Spacer()
                        }
                    }
                }
                .cdsCard(style: app.settings.styleMode)
            }
        }
    }
}
