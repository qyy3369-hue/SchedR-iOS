import SwiftUI

struct ProfileView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var showLoginSheet = false
    @State private var showLogoutConfirm = false
    @State private var checkingUpdate = false

    var body: some View {
        NavigationStack {
            List {
                // Account Header
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 46))
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(app.settings.nickname.isEmpty ? (app.settings.account.isEmpty ? "访客模式" : "学号 \(app.settings.account)") : app.settings.nickname)
                                .font(.headline)
                            Text("天津工业大学 · \(app.currentTerm.label)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if app.settings.lastSyncAt > 0 {
                                Text("上次同步：\(DateFormatters.cnDateTime.string(from: Date(timeIntervalSince1970: Double(app.settings.lastSyncAt) / 1000)))")
                                    .font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        Spacer()
                        if app.settings.account.isEmpty {
                            Button("登录教务") { showLoginSheet = true }
                                .buttonStyle(.borderedProminent).tint(CDSColors.brand).font(.caption)
                        }
                    }
                    .padding(.vertical, 4)
                }

                // Campus Features Hub
                Section("校园工具") {
                    Button { app.activeOverlay = .power } label: {
                        Label("宿舍电费（照明 / 空调）", systemImage: "bolt.fill")
                    }
                    Button { app.activeOverlay = .seat } label: {
                        Label("图书馆座位预约与扫码签到", systemImage: "chair.lounge.fill")
                    }
                    Button { app.activeOverlay = .chaoxing } label: {
                        Label("学习通通知中心", systemImage: "bell.badge.fill")
                    }
                    Button { app.activeOverlay = .homework } label: {
                        Label("学习通作业作答与提交", systemImage: "pencil.and.list.clipboard")
                    }
                    Button { app.activeOverlay = .friends(focusId: nil) } label: {
                        Label("好友课表与共同空闲", systemImage: "person.2.fill")
                    }
                }

                // Pickup Shortcuts
                Section("快递取件码") {
                    ForEach(PickupLauncher.all) { t in
                        Button {
                            PickupLauncher.open(id: t.id)
                        } label: {
                            HStack {
                                Text(t.badge)
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 24)
                                    .background(CDSColors.brand, in: RoundedRectangle(cornerRadius: 6))
                                Text(t.title).foregroundStyle(CDSColors.inkPrimary(scheme))
                                Spacer()
                                Image(systemName: "arrow.up.right.square").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                // Settings & Customization
                Section("个性化与系统设置") {
                    NavigationLink { AppearanceSettingsView() } label: {
                        Label("外观主题与底栏排序", systemImage: "paintbrush.fill")
                    }
                    NavigationLink { QuickAppsSettingsView() } label: {
                        Label("常用工具与抽屉配置", systemImage: "square.grid.2x2.fill")
                    }
                    NavigationLink { ReminderSettingsView() } label: {
                        Label("上课本地通知提醒", systemImage: "bell.and.waves.left.and.right.fill")
                    }
                    NavigationLink { BackupSettingsView() } label: {
                        Label("数据整包备份与恢复 (ZIP)", systemImage: "externaldrive.badge.timemachine")
                    }
                    NavigationLink { OCRAndAdvancedSettingsView() } label: {
                        Label("验证码 OCR 诊断与高级设置", systemImage: "waveform.path.ecg")
                    }
                }

                // Update & Account Actions
                Section("关于与更新") {
                    Button {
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
                            Label("检查新版本 IPA", systemImage: "arrow.down.circle")
                            Spacer()
                            if checkingUpdate { ProgressView() }
                            else {
                                Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }

                    if !app.settings.account.isEmpty {
                        Button("重新登录 / 切换教务账号") { showLoginSheet = true }
                        Button("退出教务账号", role: .destructive) { showLogoutConfirm = true }
                    }
                }
            }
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
}
