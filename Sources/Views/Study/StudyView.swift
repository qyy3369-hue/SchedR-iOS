import SwiftUI
import UIKit

struct StudyView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    private let tabs = ["成绩", "考试", "四六级", "考研", "洞察"]

    var body: some View {
        NavigationStack(path: $app.studyPath) {
            VStack(spacing: 0) {
                Picker("学习模块", selection: $app.studySubTab) {
                    ForEach(0..<tabs.count, id: \.self) { idx in
                        Text(tabs[idx]).tag(idx)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 8)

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
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    NavigationLink(value: AppRoute.homework) {
                        Image(systemName: "pencil.and.list.clipboard")
                            .foregroundStyle(IconAccent.purple.ink(scheme))
                    }
                    .accessibilityLabel("学习通作业")

                    NavigationLink(value: AppRoute.chaoxing) {
                        Image(systemName: "bell.badge.fill")
                            .foregroundStyle(IconAccent.purple.ink(scheme))
                    }
                    .accessibilityLabel("学习通通知")
                }
            }
            .withAppRouteDestinations()
        }
    }
}
