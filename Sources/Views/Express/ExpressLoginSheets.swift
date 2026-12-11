import SwiftUI
import WebKit

// MARK: - JD Jcap Slider Captcha Sheet

struct JdCaptchaSheet: View {
    let captchaUrl: String
    let onToken: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            JdCaptchaWebView(urlStr: captchaUrl) { vt in
                onToken(vt)
                dismiss()
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("京东安全滑块验证")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

private struct JdCaptchaWebView: UIViewRepresentable {
    let urlStr: String
    let onToken: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onToken: onToken) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let ucc = WKUserContentController()
        ucc.add(context.coordinator, name: "jdCaptcha")

        let hookJS = """
        window.__CAP_VT = null;
        window.wx = {
          miniProgram: {
            postMessage: function(m) {
              try {
                if (m && m.data && m.data.data && m.data.data.vt) window.__CAP_VT = m.data.data.vt;
                window.webkit.messageHandlers.jdCaptcha.postMessage(JSON.stringify(m && m.data ? m.data : m));
              } catch (e) {}
            },
            navigateBack: function() {}
          }
        };
        """
        ucc.addUserScript(WKUserScript(source: hookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        ucc.addUserScript(WKUserScript(source: hookJS, injectionTime: .atDocumentEnd, forMainFrameOnly: false))
        cfg.userContentController = ucc

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        if let url = URL(string: urlStr) {
            wv.load(URLRequest(url: url))
        }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let onToken: (String) -> Void
        private var emitted = false

        init(onToken: @escaping (String) -> Void) { self.onToken = onToken }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !emitted, let body = message.body as? String,
                  let data = body.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            let vt = (obj["vt"] as? String)
                ?? ((obj["data"] as? [String: Any])?["vt"] as? String)
                ?? (((obj["data"] as? [String: Any])?["data"] as? [String: Any])?["vt"] as? String)
            if let vt, !vt.isEmpty {
                emitted = true
                DispatchQueue.main.async { self.onToken(vt) }
            }
        }
    }
}

// MARK: - SF Geetest v4 Slider Sheet

struct SfGeetestSheet: View {
    let onValidate: (SfGeetestValidate) -> Void
    let onError: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SfGeetestWebView(
                onValidate: { val in
                    onValidate(val)
                    dismiss()
                },
                onError: { err in
                    onError(err)
                    dismiss()
                }
            )
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("顺丰极验安全验证")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

private struct SfGeetestWebView: UIViewRepresentable {
    let onValidate: (SfGeetestValidate) -> Void
    let onError: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onValidate: onValidate, onError: onError) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let ucc = WKUserContentController()
        ucc.add(context.coordinator, name: "sfGeetest")
        let bridge = """
        window.AndroidCaptcha = {
          onCaptcha: function(jsonStr) {
            window.webkit.messageHandlers.sfGeetest.postMessage(String(jsonStr));
          }
        };
        """
        ucc.addUserScript(WKUserScript(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController = ucc

        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        if let url = Bundle.main.url(forResource: "sf_geetest", withExtension: "html", subdirectory: "express")
            ?? Bundle.main.url(forResource: "sf_geetest", withExtension: "html"),
           let html = try? String(contentsOf: url, encoding: .utf8) {
            wv.loadHTMLString(html, baseURL: URL(string: "https://mcs-mimp-web.sf-express.com/"))
        }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKScriptMessageHandler {
        let onValidate: (SfGeetestValidate) -> Void
        let onError: (String) -> Void
        private var emitted = false

        init(onValidate: @escaping (SfGeetestValidate) -> Void, onError: @escaping (String) -> Void) {
            self.onValidate = onValidate
            self.onError = onError
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !emitted, let raw = message.body as? String,
                  let data = raw.data(using: .utf8) else { return }
            if let val = try? JSONDecoder().decode(SfGeetestValidate.self, from: data), !val.pass_token.isEmpty {
                emitted = true
                DispatchQueue.main.async { self.onValidate(val) }
            } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let err = obj["error"] as? String {
                emitted = true
                DispatchQueue.main.async { self.onError(err) }
            }
        }
    }
}

// MARK: - Generic WebView Login / Risk-Check Sheet (Taobao & PDD)

struct ExpressWebLoginConfig: Identifiable {
    let id = UUID()
    let platform: ExpressPlatform
    let title: String
    let url: String
    let initialCookies: [String: String]
    let cookieDomain: String
    let desktopUA: Bool
    let requiredCookieKeys: [String]
}

struct ExpressWebLoginSheet: View {
    let config: ExpressWebLoginConfig
    let onCookiesCaptured: ([String: String]) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ExpressWebLoginRepresentable(config: config) { cookies in
                onCookiesCaptured(cookies)
                dismiss()
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(config.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

private struct ExpressWebLoginRepresentable: UIViewRepresentable {
    let config: ExpressWebLoginConfig
    let onCaptured: ([String: String]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(config: config, onCaptured: onCaptured) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.navigationDelegate = context.coordinator
        if config.desktopUA {
            wv.customUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36"
        } else {
            wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
        }

        let cookieStore = cfg.websiteDataStore.httpCookieStore
        let group = DispatchGroup()
        for (k, v) in config.initialCookies where !v.isEmpty {
            if let c = HTTPCookie(properties: [
                .name: k,
                .value: v,
                .domain: config.cookieDomain,
                .path: "/"
            ]) {
                group.enter()
                cookieStore.setCookie(c) { group.leave() }
            }
        }
        group.notify(queue: .main) {
            if let url = URL(string: config.url) {
                wv.load(URLRequest(url: url))
            }
            context.coordinator.startPolling(webView: wv)
        }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.stopPolling()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        let config: ExpressWebLoginConfig
        let onCaptured: ([String: String]) -> Void
        private var timer: Timer?
        private var emitted = false
        private let baselineUnb: String?

        init(config: ExpressWebLoginConfig, onCaptured: @escaping ([String: String]) -> Void) {
            self.config = config
            self.onCaptured = onCaptured
            self.baselineUnb = config.initialCookies["unb"]
        }

        func startPolling(webView: WKWebView) {
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self, weak webView] _ in
                guard let self, let webView else { return }
                self.checkCookies(webView: webView)
            }
        }

        func stopPolling() {
            timer?.invalidate()
            timer = nil
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let scheme = navigationAction.request.url?.scheme?.lowercased(),
               scheme != "http" && scheme != "https" && scheme != "about" {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            checkCookies(webView: webView)
        }

        private func checkCookies(webView: WKWebView) {
            guard !emitted else { return }
            let currentURL = webView.url?.absoluteString ?? ""
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.emitted else { return }
                var map: [String: String] = [:]
                for c in cookies {
                    if !c.value.isEmpty && c.value.lowercased() != "deleted" {
                        map[c.name] = c.value
                    }
                }
                let hasAll = self.config.requiredCookieKeys.allSatisfy { !(map[$0] ?? "").isEmpty }
                if hasAll {
                    if self.config.platform == .taobao && !self.config.initialCookies.isEmpty {
                        // Risk check: wait until we leave login/iv or unb changed
                        let leftIV = !currentURL.contains("login.m.taobao.com") && !currentURL.contains("/iv/")
                        let unbChanged = (self.baselineUnb != nil && map["unb"] != self.baselineUnb)
                        if !leftIV && !unbChanged { return }
                    }
                    self.emitted = true
                    self.stopPolling()
                    DispatchQueue.main.async { self.onCaptured(map) }
                }
            }
        }
    }
}

// MARK: - PDD QR Login + 54002 2FA Sheet

struct PddQRLoginSheet: View {
    let onSuccess: (ExpressCredential) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var session: PddQRSession?
    @State private var statusText = "正在生成拼多多登录二维码..."
    @State private var errorText = ""
    @State private var isLoading = true
    @State private var pollTask: Task<Void, Never>?

    // 54002 2FA state
    @State private var pendingTicket = ""
    @State private var pendingSecretKey = ""
    @State private var pendingVAT = ""
    @State private var twoFAMode: Pdd2FAMode?
    @State private var smsCode = ""
    @State private var selectedQuizKeys: Set<String> = []
    @State private var quizOrderNumber = 1
    @State private var web2FAConfig: ExpressWebLoginConfig?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let mode = twoFAMode {
                        twoFAView(mode)
                    } else {
                        qrView
                    }

                    if !errorText.isEmpty {
                        Text(errorText)
                            .font(.caption)
                            .foregroundStyle(CDSColors.danger)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(20)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("拼多多扫码登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") {
                        pollTask?.cancel()
                        dismiss()
                    }
                }
            }
            .task { await startQRFlow() }
            .onDisappear { pollTask?.cancel() }
            .sheet(item: $web2FAConfig) { cfg in
                ExpressWebLoginSheet(config: cfg) { cookies in
                    if let token = cookies["PDDAccessToken"], !token.isEmpty {
                        var extra: [String: String] = [:]
                        if let uid = cookies["pdd_user_id"] { extra["pdd_user_id"] = uid }
                        if let uin = cookies["pdd_user_uin"] { extra["pdd_uin"] = uin }
                        onSuccess(ExpressCredential(platform: .pdd, token: token, extra: extra))
                        dismiss()
                    }
                }
            }
        }
    }

    private var qrView: some View {
        VStack(spacing: 14) {
            Text("扫码登录不会挤掉手机拼多多 App")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)

            if isLoading {
                ProgressView("正在生成二维码...")
                    .frame(height: 220)
            } else if let s = session {
                ExpressCodeGraphicView(content: s.qrContent, type: .qr, maxHeight: 220)
                    .frame(width: 240, height: 240)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text("可截图保存到相册，再打开拼多多 App 扫一扫相册中的二维码")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }

            Button {
                Task { await startQRFlow() }
            } label: {
                Label("刷新二维码", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
        .cdsCard()
    }

    @ViewBuilder
    private func twoFAView(_ mode: Pdd2FAMode) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("拼多多安全二次验证")
                .font(.headline)

            switch mode {
            case .sms(let salt):
                Text("已发送短信验证码到你绑定的手机号，请输入后完成登录：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("短信验证码", text: $smsCode)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                Button("提交验证") {
                    Task { await submit2FASMS(salt: salt) }
                }
                .buttonStyle(.borderedProminent)
                .tint(CDSColors.brand)
                .disabled(smsCode.trimmingCharacters(in: .whitespaces).isEmpty)

            case .quiz(let salt, let challenge):
                Text(challenge.desc)
                    .font(.subheadline.weight(.medium))
                ForEach(challenge.options, id: \.key) { opt in
                    let isSel = selectedQuizKeys.contains(opt.key)
                    Button {
                        if challenge.correctCount <= 1 {
                            selectedQuizKeys = [opt.key]
                        } else if isSel {
                            selectedQuizKeys.remove(opt.key)
                        } else {
                            selectedQuizKeys.insert(opt.key)
                        }
                    } label: {
                        HStack {
                            Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isSel ? CDSColors.brand : .secondary)
                            Text(opt.value)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                        .padding(10)
                        .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
                Button("提交答案") {
                    Task { await submitQuiz(salt: salt, challenge: challenge) }
                }
                .buttonStyle(.borderedProminent)
                .tint(CDSColors.brand)
                .disabled(selectedQuizKeys.isEmpty)

            case .webView(let url):
                Text("请在验证页面完成安全校验，通过后将自动登录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("打开安全验证页") {
                    web2FAConfig = ExpressWebLoginConfig(
                        platform: .pdd,
                        title: "拼多多安全验证",
                        url: url,
                        initialCookies: [:],
                        cookieDomain: ".yangkeduo.com",
                        desktopUA: true,
                        requiredCookieKeys: ["PDDAccessToken"]
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(CDSColors.brand)
                Button("已完成验证，立即换取登录态") {
                    Task { await finalizeTicketAfter2FA() }
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cdsCard()
    }

    private func startQRFlow() async {
        pollTask?.cancel()
        isLoading = true
        errorText = ""
        twoFAMode = nil
        statusText = "正在生成拼多多登录二维码..."

        do {
            let s = try await PddExpressClient.shared.queryQRCode()
            session = s
            isLoading = false
            statusText = "等待使用拼多多 App 扫码确认..."
            startPolling(secretKey: s.secretKey)
        } catch {
            isLoading = false
            errorText = error.localizedDescription
        }
    }

    private func startPolling(secretKey: String) {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { return }
                do {
                    let (ticket, expired) = try await PddExpressClient.shared.checkQRCode(secretKey: secretKey)
                    if expired {
                        await startQRFlow()
                        return
                    }
                    if let ticket {
                        statusText = "已扫码确认，正在换取登录凭证..."
                        let outcome = try await PddExpressClient.shared.authTicket(ticket: ticket, secretKey: secretKey)
                        switch outcome {
                        case .success(let cred):
                            onSuccess(cred)
                            dismiss()
                            return
                        case .need2FA(let vat, let t, let sk):
                            pendingVAT = vat
                            pendingTicket = t
                            pendingSecretKey = sk
                            statusText = "需要安全二次验证..."
                            let mode = try await PddExpressClient.shared.start2FA(verifyAuthToken: vat, ticket: t, secretKey: sk)
                            twoFAMode = mode
                            return
                        case .failed(let msg):
                            errorText = msg
                            return
                        }
                    }
                } catch {
                    // transient poll error, continue
                }
            }
        }
    }

    private func submit2FASMS(salt: String) async {
        errorText = ""
        do {
            let ok = try await PddExpressClient.shared.verify2FASMS(verifyAuthToken: pendingVAT, salt: salt, code: smsCode)
            if ok {
                await finalizeTicketAfter2FA()
            } else {
                errorText = "验证码校验未通过，请重试"
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func submitQuiz(salt: String, challenge: PddQuizChallenge) async {
        errorText = ""
        do {
            let res = try await PddExpressClient.shared.submitQuizAnswer(
                verifyAuthToken: pendingVAT,
                salt: salt,
                questionId: challenge.questionId,
                selectedKeys: Array(selectedQuizKeys),
                orderNumber: quizOrderNumber
            )
            if res.passed {
                await finalizeTicketAfter2FA()
            } else if res.retryNext {
                quizOrderNumber += 1
                selectedQuizKeys = []
                let next = try await PddExpressClient.shared.fetchQuizChallenge(verifyAuthToken: pendingVAT, salt: salt)
                twoFAMode = .quiz(salt: salt, challenge: next)
                errorText = "回答有误，请完成下一题"
            } else {
                let url = await PddExpressClient.shared.build2FAWebViewURL(vat: pendingVAT, ticket: pendingTicket, secretKey: pendingSecretKey)
                twoFAMode = .webView(url: url)
            }
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func finalizeTicketAfter2FA() async {
        do {
            let outcome = try await PddExpressClient.shared.authTicket(
                ticket: pendingTicket,
                secretKey: pendingSecretKey,
                verifyAuthToken: pendingVAT,
                status: 1
            )
            switch outcome {
            case .success(let cred):
                onSuccess(cred)
                dismiss()
            case .need2FA(let vat, let t, let sk):
                pendingVAT = vat
                let url = await PddExpressClient.shared.build2FAWebViewURL(vat: vat, ticket: t, secretKey: sk)
                twoFAMode = .webView(url: url)
            case .failed(let msg):
                errorText = msg
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}
