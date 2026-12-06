import SwiftUI
import UIKit

struct MainTabView: View {
    @EnvironmentObject private var app: AppState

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

    private func toolTint(for item: QuickAppID) -> [Color] {
        switch item {
        case .timetable: return [Color(red: 0.98, green: 0.14, blue: 0.24), Color(red: 1.0, green: 0.34, blue: 0.45)]
        case .grades, .exams: return [Color(red: 0.25, green: 0.45, blue: 0.98), Color(red: 0.44, green: 0.35, blue: 0.94)]
        case .cet, .kaoyan: return [Color(red: 0.58, green: 0.25, blue: 0.92), Color(red: 0.85, green: 0.24, blue: 0.62)]
        case .ujing: return [Color(red: 0.06, green: 0.62, blue: 0.92), Color(red: 0.14, green: 0.76, blue: 0.78)]
        case .power: return [Color(red: 1.0, green: 0.58, blue: 0.0), Color(red: 0.96, green: 0.36, blue: 0.12)]
        case .seat: return [Color(red: 0.15, green: 0.72, blue: 0.42), Color(red: 0.08, green: 0.60, blue: 0.56)]
        case .friends: return [Color(red: 0.95, green: 0.22, blue: 0.48), Color(red: 1.0, green: 0.44, blue: 0.28)]
        case .notices, .homework: return [Color(red: 0.92, green: 0.18, blue: 0.30), Color(red: 0.72, green: 0.16, blue: 0.58)]
        default: return [CDSColors.brand, CDSColors.brandAccent]
        }
    }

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
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                                .fill(
                                                    LinearGradient(
                                                        colors: toolTint(for: item),
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                            Image(systemName: item.systemImage)
                                                .font(.system(size: 20, weight: .semibold))
                                                .foregroundStyle(Color.white)
                                        }
                                        .frame(width: 52, height: 52)
                                        .shadow(color: (toolTint(for: item).first ?? CDSColors.brand).opacity(0.28), radius: 8, y: 4)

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
                                    Text(target.badge)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(Color.white)
                                        .frame(width: 30, height: 30)
                                        .background(CDSColors.brandGradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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
