import SwiftUI
import Charts

struct InsightsSubView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme
    @State private var showTuitionEditor = false
    @State private var tuitionText = ""

    var body: some View {
        let data = StatsCalculator.compute(
            schedule: app.timetable,
            settings: app.settings,
            adjustments: app.adjustments,
            week: app.selectedWeek
        )

        ScrollView {
            VStack(spacing: 14) {
                // Tuition Burn Hero
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("今日学费消耗").font(.subheadline.weight(.medium))
                        Spacer()
                        Button("年学费 ¥\(app.settings.tuitionFee)") {
                            tuitionText = String(app.settings.tuitionFee)
                            showTuitionEditor = true
                        }
                        .font(.caption)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(String(format: "¥%.1f", data.dailyTuitionBurn))
                            .font(.system(size: 34, weight: .bold).monospacedDigit())
                            .foregroundStyle(.primary)
                        Text("今日 \(data.todayPeriods) 节 · 每节约 ¥\(String(format: "%.1f", data.perLessonCost))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("本学期总排课 \(data.totalSemesterPeriods) 节")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .cdsCard(style: app.settings.styleMode)

                // Health & Prison Index
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("作息健康指数").font(.caption).foregroundStyle(.secondary)
                        Text("\(data.healthIndex) / 100")
                            .font(.title2.bold().monospacedDigit())
                            .foregroundStyle(data.healthIndex >= 70 ? CDSColors.inkPrimary(scheme) : CDSColors.warning)
                        ProgressView(value: Double(data.healthIndex) / 100.0)
                            .tint(CDSColors.inkSecondary(scheme))
                        Text("早八 \(data.early8Days) 天 · 晚课 \(data.lateDays) 天")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cdsCard(style: app.settings.styleMode)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("满课压力指数").font(.caption).foregroundStyle(.secondary)
                        Text("\(data.prisonIndex) / 100")
                            .font(.title2.bold().monospacedDigit())
                            .foregroundStyle(data.prisonIndex >= 60 ? CDSColors.danger : CDSColors.inkPrimary(scheme))
                        ProgressView(value: Double(data.prisonIndex) / 100.0)
                            .tint(data.prisonIndex >= 60 ? CDSColors.danger : CDSColors.inkSecondary(scheme))
                        Text("最长连堂 \(data.maxConsecutive) 节 · 尴尬空档 \(data.awkwardGaps)")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cdsCard(style: app.settings.styleMode)
                }

                // Weekly distribution chart
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("第 \(app.selectedWeek) 周每日节数分布").font(.subheadline.weight(.semibold))
                        Spacer()
                        if let dd = data.deathDay {
                            Text("最忙：\(TermCalculator.weekdayName(dd))").font(.caption).foregroundStyle(CDSColors.danger)
                        }
                    }
                    let chartRows = (0..<7).map { (TermCalculator.weekdayName($0 + 1), data.dailyLessons[$0]) }
                    Chart(chartRows, id: \.0) { day, count in
                        BarMark(x: .value("星期", day), y: .value("节数", count))
                            .foregroundStyle(CDSColors.inkSecondary(scheme))
                            .cornerRadius(6)
                    }
                    .frame(height: 150)

                    HStack {
                        Text("上午 \(data.morningLessons) 节")
                        Spacer()
                        Text("下午 \(data.afternoonLessons) 节")
                        Spacer()
                        Text("晚间 \(data.eveningLessons) 节")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .cdsCard(style: app.settings.styleMode)

                // Free blocks & Course Type Portrait
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("课间空闲块").font(.subheadline.weight(.semibold))
                        Text("碎片 (≤30分): \(data.fragFreeCount) 段").font(.caption)
                        Text("短空档 (0.5-2h): \(data.shortFreeCount) 段").font(.caption)
                        Text("整块 (>2h): \(data.bigFreeCount) 段").font(.caption)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cdsCard(style: app.settings.styleMode)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("课程画像").font(.subheadline.weight(.semibold))
                        ForEach(["major", "pub", "exp", "ele"], id: \.self) { k in
                            Text("\(CourseMeta.typeLabel(k)): \(data.typeCounts[k] ?? 0) 门").font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cdsCard(style: app.settings.styleMode)
                }
            }
            .padding(16)
        }
        .alert("设置年学费（元）", isPresented: $showTuitionEditor) {
            TextField("例如 6000", text: $tuitionText).keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("保存") {
                if let val = Int(tuitionText), val > 0 {
                    app.settings.tuitionFee = val
                    app.saveSettings()
                }
            }
        }
    }
}
