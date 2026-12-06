import SwiftUI
import UIKit

struct MainTabView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    private var visibleTabs: [TabItemID] {
        let v = app.settings.bottomBar.visible
        return v.count >= 2 ? v : TabItemID.allCases
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            CDSColors.canvas(scheme).ignoresSafeArea()

            // Active Tab Content
            Group {
                switch app.selectedTab {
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom) {
                Color.clear.frame(height: 82)
            }

            // Floating Liquid Glass Bottom Bar + Swipe-Up Handle
            VStack(spacing: 4) {
                Button {
                    app.showToolsSheet = true
                } label: {
                    Capsule()
                        .fill(Color.secondary.opacity(0.45))
                        .frame(width: 42, height: 5)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .gesture(
                    DragGesture(minimumDistance: 14)
                        .onEnded { value in
                            if value.translation.height < -18 {
                                app.showToolsSheet = true
                            }
                        }
                )

                HStack(spacing: 4) {
                    ForEach(visibleTabs) { tab in
                        let active = (app.selectedTab == tab)
                        Button {
                            if app.settings.reduceMotion {
                                app.selectedTab = tab
                            } else {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                    app.selectedTab = tab
                                }
                            }
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: tab.systemImage)
                                    .font(.system(size: 18, weight: active ? .semibold : .regular))
                                Text(tab.label)
                                    .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                            }
                            .foregroundStyle(active ? CDSColors.brandForeground(scheme) : CDSColors.inkSecondary(scheme))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                active
                                    ? AnyShapeStyle(CDSColors.brandSoft(scheme))
                                    : AnyShapeStyle(Color.clear),
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule().stroke(CDSColors.hairline(scheme), lineWidth: 0.8)
                )
                .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.10), radius: 14, y: 6)
                .padding(.horizontal, 18)
            }
            .padding(.bottom, 6)
        }
        .sheet(isPresented: $app.showToolsSheet) {
            QuickToolsDrawerSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $app.activeOverlay) { overlay in
            switch overlay {
            case .power:
                PowerView()
            case .seat:
                SeatView()
            case .friends(let fid):
                FriendsView(initialFriendId: fid)
            case .chaoxing:
                ChaoxingHubView()
            case .homework:
                HomeworkListScreen()
            }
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
}

private struct QuickToolsDrawerSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    private let cols = [GridItem(.adaptive(minimum: 82), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("常用工具")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: cols, spacing: 12) {
                        ForEach(app.settings.sheetTools, id: \.self) { rawId in
                            if let item = QuickAppID(rawValue: rawId) {
                                Button {
                                    app.triggerQuickApp(rawId)
                                } label: {
                                    VStack(spacing: 8) {
                                        Image(systemName: item.systemImage)
                                            .font(.title3)
                                            .foregroundStyle(CDSColors.brandForeground(scheme))
                                            .frame(width: 44, height: 44)
                                            .background(CDSColors.brandSoft(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        Text(item.label)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(CDSColors.inkPrimary(scheme))
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    Divider()

                    Text("快递取件快捷入口")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(PickupLauncher.all) { target in
                            Button {
                                app.showToolsSheet = false
                                PickupLauncher.open(id: target.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Text(target.badge)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 28, height: 28)
                                        .background(CDSColors.brand, in: RoundedRectangle(cornerRadius: 8))
                                    Text(target.title)
                                        .font(.subheadline)
                                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                                    Spacer()
                                }
                                .padding(10)
                                .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("快捷工具抽屉")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { app.showToolsSheet = false }
                }
            }
        }
    }
}
