import SwiftUI

struct CourseCalendarPicker: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if app.courseCalendarChoices.isEmpty {
                        Text("请先在 iPhone 日历中添加课程日历。").foregroundStyle(.secondary)
                    }
                    ForEach(app.courseCalendarChoices) { choice in
                        Button {
                            app.chooseCourseCalendar(choice)
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(choice.title).foregroundStyle(.primary)
                                    Text(choice.account).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if app.settings.courseCalendarID == choice.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } header: {
                    Text("选择存放课程的日历")
                } footer: {
                    Text("首页、课程表和锁屏小组件会使用所选日历的上课时间和地点。")
                }
                if app.usesCourseCalendar {
                    Section {
                        Button("切回教务课表") { app.useSchoolTimetable() }
                    }
                }
            }
            .navigationTitle("iPhone 课程日历")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
