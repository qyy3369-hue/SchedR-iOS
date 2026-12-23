import SwiftUI
import UIKit

struct ProfileView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var showLoginSheet = false
    @State private var showLogoutConfirm = false
    @State private var checkingUpdate = false

    private static let sideStoreSourceURL = "https://edgeone.gh-proxy.org/https://raw.githubusercontent.com/qyy3369-hue/SchedR-iOS/main/source.json"
    private static let sideStoreDeepLink = "sidestore://source?url=https://edgeone.gh-proxy.org/https://raw.githubusercontent.com/qyy3369-hue/SchedR-iOS/main/source.json"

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
                        Image(systemName: app.settings.account.isEmpty ? "person.crop.circle" : "person.crop.circle.fill")
                            .font(.system(size: 48))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(IconAccent.blue.ink(scheme))
                            .accessibilityHidden(true)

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
                        NavigationLink(value: AppRoute.express(initialTab: 0)) {
                            linkRow(title: "快递聚合（身份码 · 包裹查件）", systemImage: "shippingbox.fill", accent: AppRoute.express(initialTab: 0).iconAccent)
                        }

                        NavigationLink(value: AppRoute.freeClassroom) {
                            linkRow(title: "空闲教室查询（实时空位）", systemImage: "building.2.fill", accent: AppRoute.freeClassroom.iconAccent)
                        }

                        NavigationLink(value: AppRoute.power) {
                            linkRow(title: "宿舍电费（照明 / 空调）", systemImage: "bolt.fill", accent: AppRoute.power.iconAccent)
                        }

                        NavigationLink(value: AppRoute.seat) {
                            linkRow(title: "图书馆座位预约与扫码签到", systemImage: "chair.lounge.fill", accent: AppRoute.seat.iconAccent)
                        }

                        NavigationLink(value: AppRoute.chaoxing) {
                            linkRow(title: "学习通通知中心", systemImage: "bell.badge.fill", accent: AppRoute.chaoxing.iconAccent)
                        }

                        NavigationLink(value: AppRoute.homework) {
                            linkRow(title: "学习通作业作答与提交", systemImage: "pencil.and.list.clipboard", accent: AppRoute.homework.iconAccent)
                        }

                        NavigationLink(value: AppRoute.friends(focusId: nil)) {
                            linkRow(title: "好友课表与共同空闲", systemImage: "person.2.fill", accent: AppRoute.friends(focusId: nil).iconAccent)
                        }
                    }

                    profileSection("快递取件码") {
                        NavigationLink(value: AppRoute.express(initialTab: 1)) {
                            linkRow(title: "多平台包裹与身份码（拼多多/淘宝/京东/顺丰）", systemImage: "qrcode.viewfinder", accent: .amber)
                        }
                        ForEach(PickupLauncher.all) { t in
                            Button {
                                HapticFeedback.light()
                                PickupLauncher.open(id: t.id)
                            } label: {
                                HStack(spacing: 12) {
                                    iconRow(title: t.title, systemImage: t.title.contains("待取") ? "tray" : "qrcode", accent: .amber)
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
                            linkRow(title: "外观主题与底栏排序", systemImage: "paintbrush.fill", accent: .rose)
                        }
                        NavigationLink { QuickAppsSettingsView() } label: {
                            linkRow(title: "常用工具与抽屉配置", systemImage: "square.grid.2x2.fill", accent: .blue)
                        }
                        NavigationLink { ReminderSettingsView() } label: {
                            linkRow(title: "上课本地通知提醒", systemImage: "bell.and.waves.left.and.right.fill", accent: .amber)
                        }
                        NavigationLink { BackupSettingsView() } label: {
                            linkRow(title: "数据整包备份与恢复 (ZIP)", systemImage: "externaldrive.badge.timemachine", accent: .teal)
                        }
                        NavigationLink { OCRAndAdvancedSettingsView() } label: {
                            linkRow(title: "验证码 OCR 诊断与高级设置", systemImage: "waveform.path.ecg", accent: .purple)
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
                                iconRow(title: "在 SideStore 中订阅软件源", systemImage: "plus.app.fill", accent: .teal)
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
                                iconRow(title: "复制 SideStore 软件源地址", systemImage: "doc.on.doc.fill", accent: .blue)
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
                                iconRow(title: "检查新版本 IPA", systemImage: "arrow.down.circle.fill", accent: .teal)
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
                                iconRow(title: "重新登录 / 切换教务账号", systemImage: "arrow.clockwise.circle", accent: .purple)
                            }

                            Button(role: .destructive) {
                                showLogoutConfirm = true
                            } label: {
                                Label("退出教务账号", systemImage: "rectangle.portrait.and.arrow.right")
                                    .foregroundStyle(CDSColors.danger)
                                    .frame(minHeight: 44)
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

    private func linkRow(title: String, systemImage: String, accent: IconAccent) -> some View {
        HStack {
            iconRow(title: title, systemImage: systemImage, accent: accent)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func iconRow(title: String, systemImage: String, accent: IconAccent) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(accent.ink(scheme))
                .frame(width: 30, height: 30)
                .background(accent.wash(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .foregroundStyle(.primary)
        }
        .frame(minHeight: 44)
    }
}
