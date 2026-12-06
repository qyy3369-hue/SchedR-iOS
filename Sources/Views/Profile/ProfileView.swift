import SwiftUI
import UIKit

struct ProfileView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var showLoginSheet = false
    @State private var showLogoutConfirm = false
    @State private var checkingUpdate = false

    private var displayName: String {
        if !app.settings.nickname.isEmpty { return app.settings.nickname }
        if !app.settings.account.isEmpty { return "学号 \(app.settings.account)" }
        return "访客模式"
    }

    var body: some View {
        NavigationStack {
            List {
                // Apple Music Style Account Hero Section
                Section {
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
                                .foregroundStyle(.white)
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
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(CDSColors.brandGradient, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }

                // Campus Features Hub
                Section("校园工具") {
                    Button {
                        HapticFeedback.light()
                        app.activeOverlay = .power
                    } label: {
                        iconRow(title: "宿舍电费（照明 / 空调）", systemImage: "bolt.fill", color: .orange)
                    }

                    Button {
                        HapticFeedback.light()
                        app.activeOverlay = .seat
                    } label: {
                        iconRow(title: "图书馆座位预约与扫码签到", systemImage: "chair.lounge.fill", color: .indigo)
                    }

                    Button {
                        HapticFeedback.light()
                        app.activeOverlay = .chaoxing
                    } label: {
                        iconRow(title: "学习通通知中心", systemImage: "bell.badge.fill", color: CDSColors.brand)
                    }

                    Button {
                        HapticFeedback.light()
                        app.activeOverlay = .homework
                    } label: {
                        iconRow(title: "学习通作业作答与提交", systemImage: "pencil.and.list.clipboard", color: .pink)
                    }

                    Button {
                        HapticFeedback.light()
                        app.activeOverlay = .friends(focusId: nil)
                    } label: {
                        iconRow(title: "好友课表与共同空闲", systemImage: "person.2.fill", color: .green)
                    }
                }

                // Pickup Shortcuts
                Section("快递取件码") {
                    ForEach(PickupLauncher.all) { t in
                        Button {
                            HapticFeedback.light()
                            PickupLauncher.open(id: t.id)
                        } label: {
                            HStack(spacing: 12) {
                                Text(t.badge)
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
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

                // Settings & Customization
                Section("个性化与系统设置") {
                    NavigationLink { AppearanceSettingsView() } label: {
                        iconRow(title: "外观主题与底栏排序", systemImage: "paintbrush.fill", color: .purple)
                    }
                    NavigationLink { QuickAppsSettingsView() } label: {
                        iconRow(title: "常用工具与抽屉配置", systemImage: "square.grid.2x2.fill", color: .blue)
                    }
                    NavigationLink { ReminderSettingsView() } label: {
                        iconRow(title: "上课本地通知提醒", systemImage: "bell.and.waves.left.and.right.fill", color: .red)
                    }
                    NavigationLink { BackupSettingsView() } label: {
                        iconRow(title: "数据整包备份与恢复 (ZIP)", systemImage: "externaldrive.badge.timemachine", color: .teal)
                    }
                    NavigationLink { OCRAndAdvancedSettingsView() } label: {
                        iconRow(title: "验证码 OCR 诊断与高级设置", systemImage: "waveform.path.ecg", color: .gray)
                    }
                }

                // Update & Account Actions
                Section("关于与更新") {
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
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showLoginSheet) { LoginView() }
            .confirmationDialog("确认退出教务账号？", isPresented: $showLogoutConfirm, titleVisibility: .visible) {
                Button("退出并清除本机教务缓存", role: .destructive) {
                    app.logoutURP()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func iconRow(title: String, systemImage: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
                .foregroundStyle(CDSColors.inkPrimary(scheme))
        }
    }
}
