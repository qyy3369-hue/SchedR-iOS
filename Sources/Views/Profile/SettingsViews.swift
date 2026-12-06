import SwiftUI
import UniformTypeIdentifiers

// MARK: - Appearance & Bottom Bar Customization

struct AppearanceSettingsView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Form {
            Section("显示外观") {
                TextField("个人昵称（好友分享用）", text: $app.settings.nickname)
                    .onChange(of: app.settings.nickname) { _ in app.saveSettings() }

                Picker("明暗主题", selection: $app.settings.themeMode) {
                    ForEach(ThemeMode.allCases, id: \.self) { m in Text(m.label).tag(m) }
                }
                .pickerStyle(.segmented)
                .onChange(of: app.settings.themeMode) { _ in app.saveSettings() }

                Picker("界面风格", selection: $app.settings.styleMode) {
                    ForEach(StyleMode.allCases, id: \.self) { s in Text(s.label).tag(s) }
                }
                .pickerStyle(.segmented)
                .onChange(of: app.settings.styleMode) { _ in app.saveSettings() }

                Toggle("减弱动态效果", isOn: $app.settings.reduceMotion)
                    .onChange(of: app.settings.reduceMotion) { _ in app.saveSettings() }
            }

            Section("底栏标签排序（拖动可调整顺序）") {
                ForEach(app.settings.bottomBar.visible) { tab in
                    HStack {
                        Image(systemName: tab.systemImage).foregroundStyle(CDSColors.brand)
                        Text(tab.label)
                    }
                }
                .onMove { from, to in
                    app.settings.bottomBar.visible.move(fromOffsets: from, toOffset: to)
                    app.saveSettings()
                }
            }
            .environment(\.editMode, .constant(.active))
        }
        .navigationTitle("外观与底栏")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - QuickApps & SheetTools

struct QuickAppsSettingsView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Form {
            Section {
                NavigationLink("编辑首页校园工具") { CampusToolsEditor() }
            }
            Section("首页快捷胶囊（最多 8 个）") {
                ForEach(QuickAppID.allCases) { item in
                    let on = app.settings.quickApps.contains(item.rawValue)
                    Toggle(isOn: Binding(
                        get: { on },
                        set: { enabled in
                            if enabled {
                                if app.settings.quickApps.count < 8 && !app.settings.quickApps.contains(item.rawValue) {
                                    app.settings.quickApps.append(item.rawValue)
                                }
                            } else {
                                app.settings.quickApps.removeAll { $0 == item.rawValue }
                            }
                            app.saveSettings()
                        }
                    )) {
                        Label(item.label, systemImage: item.systemImage)
                    }
                }
            }

            Section("底部上滑抽屉工具（最多 8 个）") {
                ForEach(QuickAppID.allCases) { item in
                    let on = app.settings.sheetTools.contains(item.rawValue)
                    Toggle(isOn: Binding(
                        get: { on },
                        set: { enabled in
                            if enabled {
                                if app.settings.sheetTools.count < 8 && !app.settings.sheetTools.contains(item.rawValue) {
                                    app.settings.sheetTools.append(item.rawValue)
                                }
                            } else {
                                app.settings.sheetTools.removeAll { $0 == item.rawValue }
                            }
                            app.saveSettings()
                        }
                    )) {
                        Label(item.label, systemImage: item.systemImage)
                    }
                }
            }
        }
        .navigationTitle("快捷工具配置")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CampusToolsEditor: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    var presentedAsSheet = false

    var body: some View {
        let selected = app.settings.resolvedCampusTools
        Form {
            Section {
                if selected.isEmpty {
                    Text("还没有添加工具").foregroundStyle(.secondary)
                }
                ForEach(selected) { item in
                    row(item)
                }
                .onDelete { offsets in
                    var items = selected
                    items.remove(atOffsets: offsets)
                    save(items)
                }
                .onMove { from, to in
                    var items = selected
                    items.move(fromOffsets: from, toOffset: to)
                    save(items)
                }
            } header: {
                Text("显示在首页")
            } footer: {
                Text("点「编辑」拖动排序或删除，也可以向左滑动删除。")
            }

            Section("可添加的工具") {
                ForEach(QuickAppID.allCases.filter { !selected.contains($0) }) { item in
                    Button {
                        save(selected + [item])
                    } label: {
                        HStack {
                            row(item)
                            Spacer()
                            Image(systemName: "plus.circle").accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel("添加\(item.label)")
                }
            }
        }
        .navigationTitle("编辑校园工具")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if presentedAsSheet {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            ToolbarItem(placement: .primaryAction) { EditButton() }
        }
    }

    private func row(_ item: QuickAppID) -> some View {
        Label {
            Text(item.label).foregroundStyle(.primary)
        } icon: {
            Image(systemName: item.systemImage).foregroundStyle(item.iconAccent.ink(scheme))
        }
    }

    private func save(_ items: [QuickAppID]) {
        app.settings.campusTools = items.map(\.rawValue)
        app.saveSettings()
    }
}

// MARK: - Notifications

struct ReminderSettingsView: View {
    @EnvironmentObject private var app: AppState

    var body: some View {
        Form {
            Section("上课本地提醒（UNUserNotificationCenter）") {
                Toggle("启用上课本地通知提醒", isOn: $app.settings.classReminderEnabled)
                    .onChange(of: app.settings.classReminderEnabled) { enabled in
                        if enabled {
                            Task { _ = await LocalNotifier.requestAuthorization() }
                        }
                        app.saveSettings()
                    }
                if app.settings.classReminderEnabled {
                    Toggle("课前提前提醒", isOn: $app.settings.classReminderBefore)
                        .onChange(of: app.settings.classReminderBefore) { _ in app.saveSettings() }
                    if app.settings.classReminderBefore {
                        Stepper("提前 \(app.settings.classReminderAdvanceMinutes) 分钟", value: $app.settings.classReminderAdvanceMinutes, in: 5...60, step: 5)
                            .onChange(of: app.settings.classReminderAdvanceMinutes) { _ in app.saveSettings() }
                    }
                    Toggle("上课时准点提醒", isOn: $app.settings.classReminderOnStart)
                        .onChange(of: app.settings.classReminderOnStart) { _ in app.saveSettings() }
                    Toggle("下课时提醒", isOn: $app.settings.classReminderOnEnd)
                        .onChange(of: app.settings.classReminderOnEnd) { _ in app.saveSettings() }
                }
            }

            Section {
                Button("立即刷新未来 7 天课表提醒队列") {
                    Task {
                        let ok = await LocalNotifier.requestAuthorization()
                        app.resyncNotifications()
                        app.showToast(ok ? "已重新排程未来 7 天本地通知" : "请在系统设置允许 SchedR 发送通知")
                    }
                }
            } footer: {
                Text("受 iOS 系统限制，单 App 最多挂起 64 条本地通知；每次打开 SchedR 会自动滚动续排未来 7 天的课程与便签提醒，息屏一样准时。")
            }
        }
        .navigationTitle("上课提醒")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Backup & Restore (ZIP)

struct BackupSettingsView: View {
    @EnvironmentObject private var app: AppState
    @State private var backups: [BackupRecord] = []
    @State private var includeAccounts = true
    @State private var showImporter = false

    var body: some View {
        Form {
            Section("创建整包 ZIP 备份") {
                Toggle("备份中包含账号与会话状态", isOn: $includeAccounts)
                Toggle("每天自动本地备份（保留最近 8 份）", isOn: $app.settings.autoBackupEnabled)
                    .onChange(of: app.settings.autoBackupEnabled) { _ in app.saveSettings() }

                Button("立即导出新备份") {
                    if let rec = BackupManager.createBackup(includeAccounts: includeAccounts, auto: false) {
                        backups = BackupManager.listBackups()
                        app.showToast("已创建备份 \(rec.fileName)")
                    }
                }

                Button("从文件导入 ZIP 备份并恢复") {
                    showImporter = true
                }
            }

            Section("本机历史备份（\(backups.count)）") {
                if backups.isEmpty {
                    Text("暂无备份文件").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(backups) { rec in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.fileName).font(.caption.weight(.semibold))
                                Text("\(DateFormatters.fullDateTime.string(from: rec.createdAt)) · \(ByteCountFormatter.string(fromByteCount: rec.sizeBytes, countStyle: .file))")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            ShareLink(item: rec.url) {
                                Image(systemName: "square.and.arrow.up")
                            }
                            .buttonStyle(.borderless)
                            Button("恢复") {
                                do {
                                    let count = try BackupManager.restoreBackup(from: rec.url)
                                    app.reloadAllFromDisk()
                                    app.showToast("已恢复 \(count) 个数据文件")
                                } catch {
                                    app.showToast(error.localizedDescription)
                                }
                            }
                            .buttonStyle(.borderless)
                            .font(.caption.weight(.semibold))
                        }
                    }
                    .onDelete { idxs in
                        for i in idxs { try? FileManager.default.removeItem(at: backups[i].url) }
                        backups = BackupManager.listBackups()
                    }
                }
            }
        }
        .navigationTitle("备份与恢复")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { backups = BackupManager.listBackups() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.zip]) { result in
            switch result {
            case .success(let url):
                let granted = url.startAccessingSecurityScopedResource()
                defer { if granted { url.stopAccessingSecurityScopedResource() } }
                do {
                    let count = try BackupManager.restoreBackup(from: url)
                    app.reloadAllFromDisk()
                    backups = BackupManager.listBackups()
                    app.showToast("已从文件恢复 \(count) 项数据")
                } catch {
                    app.showToast(error.localizedDescription)
                }
            case .failure(let err):
                app.showToast(err.localizedDescription)
            }
        }
    }
}

// MARK: - OCR Probe & Advanced Settings

struct OCRAndAdvancedSettingsView: View {
    @EnvironmentObject private var app: AppState
    @State private var ocrStats: OCRHealthStats? = nil
    @State private var probing = false

    var body: some View {
        Form {
            Section("天工大教务与验证码 OCR") {
                TextField("URP 地址", text: $app.settings.baseUrl)
                    .textInputAutocapitalization(.never)
                    .onChange(of: app.settings.baseUrl) { _ in app.saveSettings() }
                Toggle("启用远程验证码自动识别", isOn: $app.settings.ocrEnabled)
                    .onChange(of: app.settings.ocrEnabled) { _ in app.saveSettings() }
                TextField("OCR 服务地址", text: $app.settings.ocrBaseUrl)
                    .textInputAutocapitalization(.never)
                    .onChange(of: app.settings.ocrBaseUrl) { _ in app.saveSettings() }
                TextField("OCR Token", text: $app.settings.ocrToken)
                    .textInputAutocapitalization(.never)
                    .onChange(of: app.settings.ocrToken) { _ in app.saveSettings() }

                Button {
                    Task {
                        probing = true
                        defer { probing = false }
                        ocrStats = await URPClient.probeOCR(ocrBase: app.settings.ocrBaseUrl, ocrToken: app.settings.ocrToken)
                    }
                } label: {
                    HStack {
                        Text("测试远程 OCR 服务连通性与准确率")
                        Spacer()
                        if probing { ProgressView() }
                    }
                }

                if let st = ocrStats {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(st.message).font(.subheadline.weight(.semibold))
                            .foregroundStyle(st.ok ? CDSColors.success : CDSColors.danger)
                        Text(String(format: "样本数：%d · 四位识别率：%.1f%% · 自动登录准确率：%.1f%%", st.samples, st.ok4Rate * 100, st.autoAccuracy * 100))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            Section("节假日与隐藏课程管理") {
                Toggle("在课表表头显示法定节假日「休/班」", isOn: $app.settings.holidayMark)
                    .onChange(of: app.settings.holidayMark) { _ in app.saveSettings() }
                if !app.settings.holidayHidden.isEmpty {
                    Button("恢复已隐藏的 \(app.settings.holidayHidden.count) 条节假日标记") {
                        app.settings.holidayHidden = []
                        app.saveSettings()
                        app.showToast("已恢复全部节假日标记")
                    }
                }
                if !app.settings.hiddenCourses.isEmpty {
                    Button("恢复已隐藏的 \(app.settings.hiddenCourses.count) 条课程") {
                        app.settings.hiddenCourses = []
                        app.saveSettings()
                        app.showToast("已恢复全部隐藏课程")
                    }
                }
            }

            Section("天气与更新源") {
                Toggle("使用 GPS 定位获取天气", isOn: $app.settings.weatherUseGPS)
                    .onChange(of: app.settings.weatherUseGPS) { _ in app.saveSettings() }
                TextField("自定义更新源 URL", text: $app.settings.updateManifestUrl)
                    .textInputAutocapitalization(.never)
                    .onChange(of: app.settings.updateManifestUrl) { _ in app.saveSettings() }
            }
        }
        .navigationTitle("OCR 与高级设置")
        .navigationBarTitleDisplayMode(.inline)
    }
}
