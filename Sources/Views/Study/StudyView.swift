import SwiftUI

struct StudyView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    private let tabs = ["成绩", "考试", "四六级", "考研", "洞察"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("学习模块", selection: $app.studySubTab) {
                    ForEach(0..<tabs.count, id: \.self) { idx in
                        Text(tabs[idx]).tag(idx)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                Group {
                    switch app.studySubTab {
                    case 0:
                        ScoresSubView()
                    case 1:
                        ExamsSubView()
                    case 2:
                        CETAndNotesSubView()
                    case 3:
                        KaoyanSubView()
                    default:
                        InsightsSubView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("学习")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        app.activeOverlay = .homework
                    } label: {
                        Label("学习通作业", systemImage: "pencil.and.list.clipboard")
                    }
                    Button {
                        app.activeOverlay = .chaoxing
                    } label: {
                        Image(systemName: "bell.badge")
                    }
                }
            }
        }
    }
}
