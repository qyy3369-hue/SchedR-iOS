import SwiftUI
import UIKit

struct WelcomeView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    private let features: [(String, String, String)] = [
        ("calendar", "天工大 URP 教务一键同步", "自动识别验证码获取课表、成绩与考试，支持单双周、调课与本地提醒"),
        ("bolt.fill", "宿舍照明 + 空调双电费", "30 天消耗趋势曲线、预计可用天数与快捷充值入口"),
        ("graduationcap.fill", "学习通作业、通知与座位预约", "原生作答与上传图片、图书馆座位预约和扫码签到"),
        ("washer.fill", "U净校园生活全套集成", "洗衣房、饮水机、洗浴预约与蓝牙直连吹风机")
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 28)
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 56))
                    .foregroundStyle(CDSColors.brandForeground(scheme))
                    .padding(20)
                    .background(CDSColors.brandSoft(scheme), in: RoundedRectangle(cornerRadius: 24, style: .continuous))

                VStack(spacing: 8) {
                    Text("SchedR")
                        .font(.largeTitle.bold())
                    Text("天津工业大学校园助手 · iOS 原生版")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("无广告 · 无开屏 · 账号加密仅存本机 Keychain")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 12) {
                    ForEach(features, id: \.1) { icon, title, desc in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: icon)
                                .font(.title3)
                                .foregroundStyle(CDSColors.brandForeground(scheme))
                                .frame(width: 36, height: 36)
                                .background(CDSColors.brandSoft(scheme), in: RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title).font(.subheadline.weight(.semibold))
                                Text(desc).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .cdsCard(padding: 12)
                    }
                }

                VStack(spacing: 12) {
                    Button {
                        Task {
                            _ = await LocalNotifier.requestAuthorization()
                            app.settings.welcomeCompleted = true
                            app.saveSettings()
                        }
                    } label: {
                        Text("开始使用（登录天工大教务）")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CDSColors.brand)

                    Button("先以访客模式体验（不登录教务）") {
                        app.settings.welcomeCompleted = true
                        app.settings.guestMode = true
                        app.saveSettings()
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .padding(.top, 8)
            }
            .padding(20)
        }
        .background(CDSColors.canvas(scheme).ignoresSafeArea())
    }
}

struct LoginView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var account: String = ""
    @State private var password: String = ""
    @State private var captchaCode: String = ""
    @State private var challenge: URPCaptchaChallenge? = nil
    @State private var manualMode: Bool = false
    @State private var isLoading: Bool = false
    @State private var statusText: String = ""
    @State private var errorText: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 6) {
                        Text("天津工业大学 URP 登录")
                            .font(.title2.bold())
                        Text("仅在本机直连 jwxs.tiangong.edu.cn，不经过第三方中转保存密码")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 12)

                    VStack(spacing: 12) {
                        TextField("学号", text: $account)
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(12)
                            .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 10))

                        SecureField("教务系统密码", text: $password)
                            .padding(12)
                            .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 10))

                        Toggle("自动识别验证码（远程 OCR）", isOn: Binding(
                            get: { !manualMode },
                            set: { manualMode = !$0; if manualMode { Task { await refreshCaptcha() } } }
                        ))
                        .font(.subheadline)

                        if manualMode {
                            HStack(spacing: 12) {
                                TextField("输入图中验证码", text: $captchaCode)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(12)
                                    .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 10))

                                Button {
                                    Task { await refreshCaptcha() }
                                } label: {
                                    if let data = challenge?.imageData, let uiImg = UIImage(data: data) {
                                        Image(uiImage: uiImg)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 112, height: 42)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    } else {
                                        Text("点击刷新")
                                            .font(.caption)
                                            .frame(width: 112, height: 42)
                                            .background(CDSColors.brandSoft(scheme), in: RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .cdsCard()

                    if !statusText.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(statusText).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if !errorText.isEmpty {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(CDSColors.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(CDSColors.danger.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                    }

                    Button {
                        Task { await performLogin() }
                    } label: {
                        Text(isLoading ? "登录并同步课表中..." : "登录并同步课表")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CDSColors.brand)
                    .disabled(isLoading || account.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)

                    Button("跳过，进入访客模式") {
                        app.settings.guestMode = true
                        app.saveSettings()
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .onAppear {
                if account.isEmpty { account = app.settings.account }
            }
        }
    }

    private func refreshCaptcha() async {
        do {
            challenge = try await app.urpClient.fetchCaptcha()
            errorText = ""
        } catch {
            errorText = "拉取验证码失败：\(error.localizedDescription)"
        }
    }

    private func performLogin() async {
        isLoading = true
        errorText = ""
        let acc = account.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { isLoading = false; statusText = "" }

        do {
            if manualMode {
                if challenge == nil { await refreshCaptcha() }
                guard let ch = challenge else { throw URPError.network("请先刷新验证码") }
                statusText = "正在提交验证码登录..."
                try await app.urpClient.login(account: acc, password: password, captcha: captchaCode, tokenValue: ch.tokenValue)
            } else {
                statusText = "正在自动识别验证码登录..."
                do {
                    try await app.urpClient.loginAuto(
                        account: acc,
                        password: password,
                        ocrBase: app.settings.ocrBaseUrl,
                        ocrToken: app.settings.ocrToken
                    )
                } catch URPError.badCredentials {
                    throw URPError.badCredentials
                } catch {
                    // Automatically fallback to manual captcha mode
                    manualMode = true
                    await refreshCaptcha()
                    throw URPError.network("自动识别未通过，已切换为手动验证码，请输入后重试")
                }
            }

            app.settings.account = acc
            app.settings.guestMode = false
            if app.settings.rememberPassword {
                KeychainStore.save(password, forKey: "urp_password")
            }

            statusText = "登录成功，正在拉取本学期课表..."
            let sched = try await app.urpClient.fetchSchedule(account: acc)
            app.saveSchedule(sched)

            // Best-effort initial fetch of scores & exams
            statusText = "正在拉取成绩与考试..."
            if let scores = try? await app.urpClient.fetchScores() {
                app.scoresSnapshot = ScoresSnapshot(items: scores, fetchedAt: Int64(Date().timeIntervalSince1970 * 1000))
                JSONFileStore.save(app.scoresSnapshot, fileName: "scores_cache.json")
            }
            if let exams = try? await app.urpClient.fetchExams() {
                app.examsSnapshot = ExamsSnapshot(items: exams, fetchedAt: Int64(Date().timeIntervalSince1970 * 1000))
                JSONFileStore.save(app.examsSnapshot, fileName: "exams_cache.json")
            }
            app.showToast("欢迎回来！已同步 \(sched.courses.count) 条课程")
        } catch {
            errorText = error.localizedDescription
            if manualMode { await refreshCaptcha() }
        }
    }
}
