import SwiftUI
import UIKit

struct StudyView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    private let tabs = ["成绩", "考试", "四六级", "考研", "洞察"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AppleMusicSegmentBar(
                    titles: tabs,
                    selection: $app.studySubTab,
                    reduceMotion: app.settings.reduceMotion
                )
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 10)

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
                    Button {
                        HapticFeedback.light()
                        app.activeOverlay = .homework
                    } label: {
                        Image(systemName: "pencil.and.list.clipboard")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                    }
                    Button {
                        HapticFeedback.light()
                        app.activeOverlay = .chaoxing
                    } label: {
                        Image(systemName: "bell.badge.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                    }
                }
            }
        }
    }
}
