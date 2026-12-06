import SwiftUI
import UIKit

struct ProfileView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var showLoginSheet = false
    @State private var showLogoutConfirm = false
    @State private var checkingUpdate = false

    private static let sideStoreSourceURL = "https://raw.githubusercontent.com/qyy3369-hue/SchedR-iOS/main/source.json"
    private static let sideStoreDeepLink = "sidestore://source?url=https://raw.githubusercontent.com/qyy3369-hue/SchedR-iOS/main/source.json"

    private var displayName: String {
        if !app.settings.nickname.isEmpty { return app.settings.nickname }
        if !app.settings.account.isEmpty { return "学号 \(app.settings.account)" }
        return "访客模式"
    }

    var body: some View {
        NavigationStack(path: $app.profilePath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: CDSColors.heroLiveGradient,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 56, height: 56)
                                .shadow(color: CDSColors.brand.opacity(0.30), radius: 10, y: 4)
                            Image(systemName: app.settings.account.isEmpty ? "person.fill" : "graduationcap.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundStyle(Color.white)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(displayName)
                                .font(.title3.bold())
                                .foregroundStyle(CDSColors.inkPrimary(scheme))
                            Text("天津工业大学 · \(app.currentTerm.label)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(CDSColors.inkSecondary(scheme))
                            if app.settings.lastSyncAt > 0 {
                                Text("上次同步：\(DateFormatters.cnDateTime.string(from: Date(timeIntervalSince1970: Double(app.settings.lastSyncAt) / 1000)))")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        Spacer(minLength: 4)
                        if app.settings.account.isEmpty {
                            Button {
                                HapticFeedback.light()
                                showLoginSheet = true
                            } label: {
                                Text("登录教务")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(CDSColors.brandGradient, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .cdsCard(style: app.settings.styleMode, padding: 16)

                    profileSection("校园工具") {
                        NavigationLink(value: AppRoute.power) {
                            linkRow(title: "宿舍电费（照明 / 空调）", systemImage: "bolt.fill", color: .orange)
                        }

                        NavigationLink(value: AppRoute.seat) {
                            linkRow(title: "图书馆座位预约与扫码签到", systemImage: "chair.lounge.fill", color: .indigo)
                        }

                        NavigationLink(value: AppRoute.chaoxing) {
                            linkRow(title: "学习通通知中心", systemImage: "bell.badge.fill", color: CDSColors.brand)
                        }

                        NavigationLink(value: AppRoute.homework) {
                            linkRow(title: "学习通作业作答与提交", systemImage: "pencil.and.list.clipboard", color: .pink)
                        }

                        NavigationLink(value: AppRoute.friends(focusId: nil)) {
                            linkRow(title: "好友课表与共同空闲", systemImage: "person.2.fill", color: .green)
                        }
                    }

                    profileSection("快递取件码") {
                        ForEach(PickupLauncher.all) { t in
                            Button {
                                HapticFeedback.light()
                                PickupLauncher.open(id: t.id)
                            } label: {
                                HStack(spacing: 12) {
                                    Text(t.badge)
                                        .font(.caption.bold())
                                        .foregroundStyle(Color.white)
                                        .frame(width: 28, height: 28)
                                        .background(CDSColors.brandGradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    Text(t.title)
                                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                                    Spacer()
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.caption)
                                        .foregroundStyle(CDSColors.inkSecondary(scheme))
                                }
                            }
                        }
                    }

                    profileSection("个性化与系统设置") {
                        NavigationLink { AppearanceSettingsView() } label: {
                            linkRow(title: "外观主题与底栏排序", systemImage: "paintbrush.fill", color: .purple)
                        }
                        NavigationLink { QuickAppsSettingsView() } label: {
                            linkRow(title: "常用工具与抽屉配置", systemImage: "square.grid.2x2.fill", color: .blue)
                        }
                        NavigationLink { ReminderSettingsView() } label: {
                            linkRow(title: "上课本地通知提醒", systemImage: "bell.and.waves.left.and.right.fill", color: .red)
                        }
                        NavigationLink { BackupSettingsView() } label: {
                            linkRow(title: "数据整包备份与恢复 (ZIP)", systemImage: "externaldrive.badge.timemachine", color: .teal)
                        }
                        NavigationLink { OCRAndAdvancedSettingsView() } label: {
                            linkRow(title: "验证码 OCR 诊断与高级设置", systemImage: "waveform.path.ecg", color: .gray)
                        }
                    }

                    profileSection("关于与更新") {
                        Button {
                            HapticFeedback.light()
                            if let url = URL(string: Self.sideStoreDeepLink) {
                                UIApplication.shared.open(url, options: [:]) { opened in
                                    if !opened {
                                        DispatchQueue.main.async {
                                            app.showToast("未检测到 SideStore，可复制软件源地址手动添加")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                iconRow(title: "在 SideStore 中订阅软件源", systemImage: "plus.app.fill", color: .indigo)
                                Spacer()
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption)
                                    .foregroundStyle(CDSColors.inkSecondary(scheme))
                            }
                        }

                        Button {
                            HapticFeedback.light()
                            UIPasteboard.general.string = Self.sideStoreSourceURL
                            app.showToast("已复制 SideStore 软件源地址")
                        } label: {
                            HStack {
                                iconRow(title: "复制 SideStore 软件源地址", systemImage: "doc.on.doc.fill", color: .blue)
                                Spacer()
                                Text("source.json")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(CDSColors.inkSecondary(scheme))
                            }
                        }

                        Button {
                            HapticFeedback.light()
                            Task {
                                checkingUpdate = true
                                defer { checkingUpdate = false }
                                if let info = await UpdateChecker.check(customURL: app.settings.updateManifestUrl) {
                                    if info.newer {
                                        app.pendingUpdate = info
                                    } else {
                                        app.showToast("当前已是最新版本 (\(info.version))")
                                    }
                                } else {
                                    app.showToast("检查更新失败，请稍后重试")
                                }
                            }
                        } label: {
                            HStack {
                                iconRow(title: "检查新版本 IPA", systemImage: "arrow.down.circle.fill", color: CDSColors.brand)
                                Spacer()
                                if checkingUpdate {
                                    ProgressView()
                                } else {
                                    Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(CDSColors.inkSecondary(scheme))
                                }
                            }
                        }

                        if !app.settings.account.isEmpty {
                            Button {
                                HapticFeedback.light()
                                showLoginSheet = true
                            } label: {
                                Text("重新登录 / 切换教务账号")
                                    .foregroundStyle(CDSColors.brandForeground(scheme))
                            }

                            Button("退出教务账号", role: .destructive) {
                                showLogoutConfirm = true
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .buttonStyle(.plain)
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showLoginSheet) { LoginView() }
            .confirmationDialog("确认退出教务账号？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
                Button("退出并清除本机教务缓存", role: .destructive) {
                    app.logoutURP()
                }
                Button("取消", role: .cancel) {}
            }
            .withAppRouteDestinations()
        }
    }

    private func profileSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)

            VStack(alignment: .leading, spacing: 12, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cdsCard(style: app.settings.styleMode)
        }
    }

    private func linkRow(title: String, systemImage: String, color: Color) -> some View {
        HStack {
            iconRow(title: title, systemImage: systemImage, color: color)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func iconRow(title: String, systemImage: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 28, height: 28)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(title)
                .foregroundStyle(CDSColors.inkPrimary(scheme))
        }
    }
}
