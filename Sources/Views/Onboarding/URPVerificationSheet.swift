import SwiftUI
import UIKit

struct URPVerificationSheet: View {
    @EnvironmentObject private var app: AppState
    let request: URPVerificationRequest

    @State private var challenge: URPCaptchaChallenge?
    @State private var image: UIImage?
    @State private var code = ""
    @State private var password = ""
    @State private var useSavedPassword = true
    @State private var message: String?
    @State private var operation: Task<Void, Never>?
    @FocusState private var focus: Field?

    private enum Field { case password, code }

    private var canSubmit: Bool {
        challenge != nil && operation == nil && !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (useSavedPassword || !password.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if !useSavedPassword {
                        SecureField("教务密码", text: $password)
                            .textContentType(.password)
                            .focused($focus, equals: .password)
                    }
                    HStack {
                        TextField("输入图中验证码", text: $code)
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .code)
                            .submitLabel(.go)
                            .onSubmit { submit() }
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .interpolation(.none)
                                .scaledToFit()
                                .frame(width: 112, height: 42)
                                .accessibilityLabel("教务验证码图片")
                        } else if operation != nil {
                            ProgressView()
                                .accessibilityLabel("正在连接教务系统")
                        }
                        Button { reload() } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("换一张验证码")
                            .disabled(operation != nil)
                    }
                } header: {
                    Text("教务登录已过期")
                } footer: {
                    Text(message ?? "输入教务系统发来的验证码，验证通过后继续刷新。")
                        .foregroundStyle(message == nil ? Color.secondary : CDSColors.danger)
                }

                Section {
                    Button("验证并继续") { submit() }
                        .disabled(!canSubmit)
                }
            }
            .navigationTitle("教务验证码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        operation?.cancel()
                        app.cancelURPVerification()
                    }
                }
            }
        }
        .task {
            useSavedPassword = !KeychainStore.load(forKey: "urp_password").isEmpty
            reload()
        }
        .onDisappear { operation?.cancel() }
    }

    private func reload() {
        guard operation == nil else { return }
        message = nil
        operation = Task {
            defer { operation = nil }
            await loadImage()
        }
    }

    private func loadImage() async {
        challenge = nil
        image = nil
        code = ""
        do {
            let fetched = try await request.client.fetchCaptcha()
            try Task.checkCancellation()
            app.syncURPBaseURLIfNeeded(from: request.client)
            guard let decoded = UIImage(data: fetched.imageData) else {
                throw URPError.network("教务系统没有返回有效的验证码图片")
            }
            challenge = fetched
            image = decoded
            focus = useSavedPassword || !password.isEmpty ? .code : .password
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    private func submit() {
        guard canSubmit, let challenge else { return }
        let enteredPassword = useSavedPassword ? nil : password
        let credential = enteredPassword ?? KeychainStore.load(forKey: "urp_password")
        guard !credential.isEmpty else {
            useSavedPassword = false
            focus = .password
            return
        }

        let answer = code
        message = nil
        operation = Task {
            defer { operation = nil }
            do {
                try await request.client.login(account: request.account, password: credential, captcha: answer, tokenValue: challenge.tokenValue)
                guard try await request.client.isSessionAlive() else { throw URPError.needLogin }
                try app.finishURPVerification(request, enteredPassword: enteredPassword)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if case URPError.badCredentials = error {
                    useSavedPassword = false
                    password = ""
                }
                message = error.localizedDescription
                await loadImage()
            }
        }
    }
}
