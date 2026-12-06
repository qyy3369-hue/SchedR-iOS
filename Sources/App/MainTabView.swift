import SwiftUI
import UIKit

struct MainTabView: View {
    @EnvironmentObject private var app: AppState
    @State private var showWidgetSchedule = false
    @State private var showWidgetStudy = false

    private var visibleTabs: [TabItemID] {
        let v = app.settings.bottomBar.visible
        return v.count >= 2 ? v : TabItemID.allCases
    }

    var body: some View {
        TabView(selection: $app.selectedTab) {
            ForEach(visibleTabs) { tab in
                tabRootView(for: tab)
                    .tabItem {
                        Label(tab.label, systemImage: tab.systemImage)
                    }
                    .tag(tab)
            }
        }
        .tint(CDSColors.brand)
        .onOpenURL { url in
            if url == ExamWidgetSnapshot.launchURL {
                app.studyPath.removeAll()
                app.studySubTab = 1
                if visibleTabs.contains(.study) {
                    app.selectedTab = .study
                } else {
                    showWidgetStudy = true
                }
                return
            }
            guard url == NextClassSnapshot.launchURL else { return }
            let date = NextClassSnapshot.read()?.nextClass(at: Date())?.startsAt ?? Date()
            let term = app.currentTerm
            let start = app.settings.effectiveTermStart(xnm: term.xnm, term: term.term)
            app.selectedWeek = min(max(1, app.settings.termWeeks), TermCalculator.weekOf(termStart: start, date: date))
            app.schedulePath.removeAll()
            if visibleTabs.contains(.course) {
                app.selectedTab = .course
            } else {
                showWidgetSchedule = true
            }
        }
        .sheet(isPresented: $showWidgetSchedule) {
            ScheduleView()
        }
        .sheet(isPresented: $showWidgetStudy) {
            StudyView()
        }
        .sheet(isPresented: $app.showToolsSheet) {
            QuickToolsDrawerSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .alert("发现新版本 \(app.pendingUpdate?.version ?? "")", isPresented: Binding(
            get: { app.pendingUpdate != nil },
            set: { if !$0 { app.pendingUpdate = nil } }
        )) {
            Button("前往下载 IPA") {
                if let urlStr = app.pendingUpdate?.downloadUrl, let url = URL(string: urlStr) {
                    UIApplication.shared.open(url)
                }
                app.pendingUpdate = nil
            }
            Button("跳过此版本", role: .cancel) {
                if let v = app.pendingUpdate?.version {
                    app.settings.skippedUpdateVersion = v
                    app.saveSettings()
                }
                app.pendingUpdate = nil
            }
        } message: {
            Text(app.pendingUpdate?.notes.isEmpty == false ? app.pendingUpdate!.notes : "有新的 SchedR iOS 构建可供 SideStore 更新安装。")
        }
    }

    @ViewBuilder
    private func tabRootView(for tab: TabItemID) -> some View {
        switch tab {
        case .schedule:
            AgendaView()
        case .course:
            ScheduleView()
        case .ujing:
            UJingView()
        case .study:
            StudyView()
        case .profile:
            ProfileView()
        }
    }
}

// MARK: - Quick Tools Drawer Sheet

private struct QuickToolsDrawerSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    private let cols = [GridItem(.adaptive(minimum: 78), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("常用工具")
                        .font(.title3.bold())
                        .foregroundStyle(CDSColors.inkPrimary(scheme))

                    LazyVGrid(columns: cols, spacing: 16) {
                        ForEach(app.settings.sheetTools, id: \.self) { rawId in
                            if let item = QuickAppID(rawValue: rawId) {
                                Button {
                                    HapticFeedback.light()
                                    app.triggerQuickApp(rawId)
                                } label: {
                                    VStack(spacing: 8) {
                                        Image(systemName: item.systemImage)
                                            .font(.title3.weight(.medium))
                                            .foregroundStyle(item.iconAccent.ink(scheme))
                                            .frame(width: 48, height: 48)
                                            .background(item.iconAccent.wash(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                            .accessibilityHidden(true)

                                        Text(item.label)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(CDSColors.inkPrimary(scheme))
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(ScalePressButtonStyle())
                            }
                        }
                    }

                    Divider()

                    Text("快递取件快捷入口")
                        .font(.title3.bold())
                        .foregroundStyle(CDSColors.inkPrimary(scheme))

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(PickupLauncher.all) { target in
                            Button {
                                HapticFeedback.light()
                                app.showToolsSheet = false
                                PickupLauncher.open(id: target.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: target.title.contains("待取") ? "tray" : "qrcode")
                                        .foregroundStyle(IconAccent.amber.ink(scheme))
                                        .frame(width: 24)
                                        .accessibilityHidden(true)
                                    Text(target.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(CDSColors.inkSecondary(scheme))
                                }
                                .padding(12)
                                .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(CDSColors.hairline(scheme), lineWidth: 0.5)
                                )
                            }
                            .buttonStyle(ScalePressButtonStyle())
                        }
                    }
                }
                .padding(20)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("快捷工具")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { app.showToolsSheet = false }
                }
            }
        }
    }
}
