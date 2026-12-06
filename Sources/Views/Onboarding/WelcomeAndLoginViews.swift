import SwiftUI
import UIKit

// MARK: - Apple Music Ambient Glow Background

private struct AppleMusicAmbientBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .top) {
            CDSColors.canvas(scheme)
                .ignoresSafeArea()

            // Soft full-bleed Apple Music radial artwork aura at top edge
            RadialGradient(
                colors: [
                    CDSColors.brand.opacity(scheme == .dark ? 0.42 : 0.22),
                    CDSColors.brandAccent.opacity(scheme == .dark ? 0.20 : 0.10),
                    Color(red: 0.45, green: 0.20, blue: 0.90).opacity(scheme == .dark ? 0.14 : 0.05),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: -0.05),
                startRadius: 16,
                endRadius: 360
            )
            .frame(height: 380)
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Welcome View

struct WelcomeView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    private let features: [(icon: String, colors: [Color], title: String, desc: String)] = [
        (
            "calendar",
            [Color(red: 0.98, green: 0.14, blue: 0.24), Color(red: 1.0, green: 0.34, blue: 0.45)],
            "天工大 URP 教务一键同步",
            "自动识别验证码获取课表、成绩与考试，支持单双周、调课与本地提醒"
        ),
        (
            "bolt.fill",
            [Color(red: 1.0, green: 0.58, blue: 0.0), Color(red: 0.96, green: 0.36, blue: 0.12)],
            "宿舍照明 + 空调双电费",
            "30 天消耗趋势曲线、预计可用天数与快捷充值入口"
        ),
        (
            "graduationcap.fill",
            [Color(red: 0.25, green: 0.45, blue: 0.98), Color(red: 0.48, green: 0.32, blue: 0.94)],
            "学习通作业、通知与座位预约",
            "原生作答与上传图片、图书馆座位预约和扫码签到"
        ),
        (
            "washer.fill",
            [Color(red: 0.06, green: 0.62, blue: 0.92), Color(red: 0.16, green: 0.78, blue: 0.68)],
            "U净校园生活全套集成",
            "洗衣房、饮水机、洗浴预约与蓝牙直连吹风机"
        )
    ]

    var body: some View {
        ZStack {
            AppleMusicAmbientBackdrop()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 26) {
                    // Hero App Artwork Emblem + Display Title
                    VStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: CDSColors.heroLiveGradient,
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 82, height: 82)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                                        .stroke(Color.white.opacity(0.32), lineWidth: 0.8)
                                )
                                .shadow(color: CDSColors.brand.opacity(0.40), radius: 18, y: 10)

                            Image(systemName: "calendar.badge.clock")
                                .font(.system(size: 38, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.top, 26)

                        VStack(spacing: 8) {
                            Text("SchedR")
                                .font(.system(size: 38, weight: .bold, design: .rounded))
                                .foregroundStyle(CDSColors.inkPrimary(scheme))

                            Text("天津工业大学校园助手 · iOS 原生版")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(CDSColors.inkSecondary(scheme))

                            PillBadge(text: "无广告 · 无开屏 · 账号仅存本机 Keychain", color: CDSColors.brandForeground(scheme))
                                .padding(.top, 2)
                        }
                    }

                    // Apple Music Style Feature List Container
                    VStack(spacing: 0) {
                        ForEach(Array(features.enumerated()), id: \.offset) { idx, item in
                            HStack(alignment: .center, spacing: 14) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: item.colors,
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                    Image(systemName: item.icon)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                .frame(width: 42, height: 42)
                                .shadow(color: (item.colors.first ?? CDSColors.brand).opacity(0.24), radius: 6, y: 3)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                                    Text(item.desc)
                                        .font(.caption)
                                        .foregroundStyle(CDSColors.inkSecondary(scheme))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 14)
                            .padding(.horizontal, 16)

                            if idx < features.count - 1 {
                                Divider()
                                    .padding(.leading, 72)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(CDSColors.card(scheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(CDSColors.hairline(scheme), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(scheme == .dark ? 0.30 : 0.05), radius: 14, y: 6)

                    // Primary & Secondary CTAs
                    VStack(spacing: 14) {
                        Button {
                            HapticFeedback.medium()
                            Task {
                                _ = await LocalNotifier.requestAuthorization()
                                app.settings.welcomeCompleted = true
                                app.saveSettings()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text("开始使用（登录天工大教务）")
                                    .font(.headline.weight(.bold))
                                Image(systemName: "arrow.right")
                                    .font(.subheadline.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(CDSColors.brandGradient, in: Capsule())
                            .shadow(color: CDSColors.brand.opacity(0.35), radius: 14, y: 6)
                        }
                        .buttonStyle(ScalePressButtonStyle())

                        Button {
                            HapticFeedback.light()
                            app.settings.welcomeCompleted = true
                            app.settings.guestMode = true
                            app.saveSettings()
                        } label: {
                            Text("先以访客模式体验（不登录教务）")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(CDSColors.inkSecondary(scheme))
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                }
                .padding(.horizontal, 20)
            }
        }
    }
}

// MARK: - Login View

struct LoginView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var account: String = ""
    @State private var password: String = ""
    @State private var captchaCode: String = ""
    @State private var challenge: URPCaptchaChallenge? = nil
    @State private var loginClient: URPClient? = nil
    @State private var loginTask: Task<Void, Never>? = nil
    @State private var manualMode: Bool = false
    @State private var isLoading: Bool = false
    @State private var statusText: String = ""
    @State private var errorText: String = ""

    private var canSubmit: Bool {
        !isLoading && !account.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppleMusicAmbientBackdrop()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 24) {
                        // Top Brand & Title Block
                        VStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .fill(CDSColors.brandGradient)
                                    .frame(width: 68, height: 68)
                                    .shadow(color: CDSColors.brand.opacity(0.35), radius: 14, y: 7)
                                Image(systemName: "person.badge.key.fill")
                                    .font(.system(size: 30, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .padding(.top, 16)

                            Text("天工大 URP 登录")
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .foregroundStyle(CDSColors.inkPrimary(scheme))

                            Text("仅在本机直连 jwxs.tiangong.edu.cn，不经过第三方中转保存密码")
                                .font(.footnote)
                                .foregroundStyle(CDSColors.inkSecondary(scheme))
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 12)
                        }

                        // Apple Grouped Form Card
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                Image(systemName: "person.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(CDSColors.brandForeground(scheme))
                                    .frame(width: 24)
                                TextField("学号", text: $account)
                                    .keyboardType(.asciiCapable)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .font(.body)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)

                            Divider().padding(.leading, 52)

                            HStack(spacing: 12) {
                                Image(systemName: "lock.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(CDSColors.brandForeground(scheme))
                                    .frame(width: 24)
                                SecureField("教务系统密码", text: $password)
                                    .font(.body)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)

                            Divider().padding(.leading, 16)

                            Toggle(isOn: Binding(
                                get: { !manualMode },
                                set: {
                                    HapticFeedback.selection()
                                    manualMode = !$0
                                    if manualMode { Task { await refreshCaptcha() } }
                                }
                            )) {
                                HStack(spacing: 10) {
                                    Image(systemName: "sparkles")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(CDSColors.brandForeground(scheme))
                                        .frame(width: 24)
                                    Text("自动识别验证码（远程 OCR）")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                                }
                            }
                            .tint(CDSColors.brand)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)

                            if manualMode {
                                Divider().padding(.leading, 16)

                                HStack(spacing: 12) {
                                    TextField("输入图中验证码", text: $captchaCode)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 11)
                                        .background(
                                            CDSColors.elevatedSurface(scheme),
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        )

                                    Button {
                                        HapticFeedback.light()
                                        Task { await refreshCaptcha() }
                                    } label: {
                                        if let data = challenge?.imageData, let uiImg = UIImage(data: data) {
                                            Image(uiImage: uiImg)
                                                .resizable()
                                                .scaledToFit()
                                                .frame(width: 112, height: 42)
                                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                        .stroke(CDSColors.hairline(scheme), lineWidth: 0.5)
                                                )
                                        } else {
                                            Text("点击刷新")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(CDSColors.brandForeground(scheme))
                                                .frame(width: 112, height: 42)
                                                .background(CDSColors.brandSoft(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(14)
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(CDSColors.card(scheme))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(CDSColors.hairline(scheme), lineWidth: 0.5)
                        )
                        .shadow(color: Color.black.opacity(scheme == .dark ? 0.30 : 0.05), radius: 14, y: 6)

                        if !statusText.isEmpty {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .tint(CDSColors.brand)
                                Text(statusText)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(CDSColors.inkSecondary(scheme))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                        }

                        if !errorText.isEmpty {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(CDSColors.danger)
                                Text(errorText)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(CDSColors.danger)
                                Spacer(minLength: 0)
                            }
                            .padding(14)
                            .background(CDSColors.danger.opacity(0.11), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        VStack(spacing: 14) {
                            Button {
                                HapticFeedback.medium()
                                loginTask?.cancel()
                                loginTask = Task {
                                    await performLogin()
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    if isLoading {
                                        ProgressView()
                                            .tint(.white)
                                    }
                                    Text(isLoading ? "登录并同步课表中..." : "登录并同步课表")
                                        .font(.headline.weight(.bold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 16)
                                .background(
                                    Capsule().fill(
                                        canSubmit
                                            ? AnyShapeStyle(CDSColors.brandGradient)
                                            : AnyShapeStyle(CDSColors.brand.opacity(0.38))
                                    )
                                )
                                .shadow(color: canSubmit ? CDSColors.brand.opacity(0.35) : .clear, radius: 14, y: 6)
                            }
                            .buttonStyle(ScalePressButtonStyle())
                            .disabled(!canSubmit)

                            if isLoading {
                                Button {
                                    HapticFeedback.light()
                                    cancelAndSwitchToManual()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.subheadline.weight(.semibold))
                                        Text("取消并改用手动验证码")
                                            .font(.subheadline.weight(.semibold))
                                    }
                                    .foregroundStyle(CDSColors.brandForeground(scheme))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(CDSColors.brandSoft(scheme), in: Capsule())
                                }
                                .buttonStyle(ScalePressButtonStyle())
                            }

                            Button {
                                HapticFeedback.light()
                                loginTask?.cancel()
                                loginTask = nil
                                isLoading = false
                                statusText = ""
                                app.settings.guestMode = true
                                app.saveSettings()
                            } label: {
                                Text("跳过，进入访客模式")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(CDSColors.inkSecondary(scheme))
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .onAppear {
                if account.isEmpty { account = app.settings.account }
            }
            .onDisappear {
                loginTask?.cancel()
                loginTask = nil
            }
        }
    }

    private func activeLoginClient() -> URPClient {
        if let existing = loginClient {
            return existing
        }
        let client = app.urpClient
        loginClient = client
        return client
    }

    private func cancelAndSwitchToManual() {
        loginTask?.cancel()
        loginTask = nil
        isLoading = false
        statusText = ""
        manualMode = true
        challenge = nil
        errorText = "已取消自动识别，请输入图中验证码"
        Task { await refreshCaptcha(clearError: false) }
    }

    private func refreshCaptcha(clearError: Bool = true) async {
        let client = activeLoginClient()
        do {
            let ch = try await client.fetchCaptcha()
            challenge = ch
            if client.baseURL != app.settings.baseUrl {
                app.syncURPBaseURLIfNeeded(from: client)
            }
            if clearError { errorText = "" }
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled {
                return
            }
            errorText = "拉取验证码失败：\(error.localizedDescription)"
        }
    }

    private func performLogin() async {
        isLoading = true
        errorText = ""
        let acc = account.trimmingCharacters(in: .whitespacesAndNewlines)
        let client = activeLoginClient()
        defer {
            if !Task.isCancelled {
                isLoading = false
                statusText = ""
                loginTask = nil
            }
        }

        do {
            if manualMode {
                if challenge == nil { await refreshCaptcha() }
                guard let ch = challenge else { throw URPError.network("请先刷新验证码") }
                try Task.checkCancellation()
                statusText = "正在提交验证码登录..."
                try await client.login(account: acc, password: password, captcha: captchaCode, tokenValue: ch.tokenValue)
            } else {
                statusText = "第 1/3 次：拉取验证码..."
                do {
                    try await client.loginAuto(
                        account: acc,
                        password: password,
                        ocrBase: app.settings.ocrBaseUrl,
                        ocrToken: app.settings.ocrToken,
                        onProgress: { msg in
                            Task { @MainActor in
                                if isLoading {
                                    statusText = msg
                                }
                            }
                        }
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch URPError.badCredentials {
                    throw URPError.badCredentials
                } catch {
                    if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled {
                        throw CancellationError()
                    }
                    // Automatically fallback to manual captcha mode
                    manualMode = true
                    let detail = error.localizedDescription
                    if detail.contains("手动") {
                        throw URPError.network(detail)
                    }
                    throw URPError.network("自动识别未通过（\(detail)），已切换为手动验证码，请输入后重试")
                }
            }

            try Task.checkCancellation()
            app.settings.account = acc
            app.settings.guestMode = false
            if client.baseURL != app.settings.baseUrl {
                app.settings.baseUrl = client.baseURL
            }
            app.syncURPBaseURLIfNeeded(from: client)
            if app.settings.rememberPassword {
                KeychainStore.save(password, forKey: "urp_password")
            }

            statusText = "登录成功，正在拉取本学期课表..."
            let sched = try await client.fetchSchedule(account: acc)
            app.syncURPBaseURLIfNeeded(from: client)
            app.saveSchedule(sched)

            // Best-effort initial fetch of scores & exams
            statusText = "正在拉取成绩与考试..."
            if let scores = try? await client.fetchScores() {
                app.scoresSnapshot = ScoresSnapshot(items: scores, fetchedAt: Int64(Date().timeIntervalSince1970 * 1000))
                JSONFileStore.save(app.scoresSnapshot, fileName: "scores_cache.json")
            }
            if let exams = try? await client.fetchExams() {
                app.examsSnapshot = ExamsSnapshot(items: exams, fetchedAt: Int64(Date().timeIntervalSince1970 * 1000))
                JSONFileStore.save(app.examsSnapshot, fileName: "exams_cache.json")
            }
            HapticFeedback.success()
            app.showToast("欢迎回来！已同步 \(sched.courses.count) 条课程")
        } catch is CancellationError {
            return
        } catch {
            if Task.isCancelled || (error as NSError).code == NSURLErrorCancelled {
                return
            }
            errorText = error.localizedDescription
            if manualMode {
                if let reused = client.lastCaptchaChallenge {
                    challenge = reused
                } else {
                    await refreshCaptcha(clearError: false)
                }
            }
        }
    }
}
