import SwiftUI
import UIKit

struct UJingView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var subTab = 0 // 0=洗衣, 1=饮水, 2=洗浴, 3=吹风, 4=账单
    @State private var mobile = ""
    @State private var captcha = ""
    @State private var countdown = 0
    @State private var isLoading = false
    @State private var showRecharge = false
    @State private var rechargeTiers: [RechargeTier] = []
    @State private var orders: [UJingUnifiedOrder] = []
    @State private var loadingOrders = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !app.ujingData.account.isLoggedIn {
                    ScrollView {
                        loginCard.padding(16)
                    }
                } else {
                    walletTopBar
                    Picker("U净服务", selection: $subTab) {
                        Text("洗衣").tag(0)
                        Text("饮水").tag(1)
                        Text("洗浴").tag(2)
                        Text("吹风").tag(3)
                        Text("账单").tag(4)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)

                    Group {
                        switch subTab {
                        case 0: UJingWasherTabView()
                        case 1: UJingWaterTabView()
                        case 2: UJingShowerTabView()
                        case 3: UJingDryerTabView()
                        default: ordersTabView
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("U净")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if app.ujingData.account.isLoggedIn {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button { Task { await refreshBalance() } } label: { Label("刷新小票余额", systemImage: "yensign.circle") }
                            Button {
                                showRecharge = true
                                Task { await loadRechargeTiers() }
                            } label: { Label("充值店铺小票", systemImage: "plus.circle") }
                            Button("退出 U净 账号", role: .destructive) {
                                app.ujingData.account.token = ""
                                app.ujingData.account.balanceFen = -1
                                app.ujingData.account.loginAt = 0
                                app.saveUJing()
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .onAppear {
                if mobile.isEmpty { mobile = app.ujingData.account.mobile }
                if app.ujingData.account.isLoggedIn {
                    Task { await refreshBalance() }
                }
            }
            .onReceive(timer) { _ in
                if countdown > 0 { countdown -= 1 }
            }
            .sheet(isPresented: $showRecharge) { rechargeSheet }
        }
    }

    // MARK: - Login Card

    private var loginCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("登录 U净 校园生活").font(.headline)
            Text("使用 U净 手机号验证码登录，支持洗衣房、饮水机、浴室与吹风机。")
                .font(.caption).foregroundStyle(.secondary)

            TextField("11 位手机号", text: $mobile)
                .keyboardType(.phonePad)
                .padding(12)
                .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 10) {
                TextField("短信/语音验证码", text: $captcha)
                    .keyboardType(.numberPad)
                    .padding(12)
                    .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 10))

                Button(countdown > 0 ? "\(countdown)s" : "获取短信") {
                    Task { await requestCaptcha(voice: false) }
                }
                .buttonStyle(.bordered)
                .disabled(countdown > 0 || mobile.count < 11 || isLoading)
            }

            HStack {
                Button("收不到短信？获取语音验证码") {
                    Task { await requestCaptcha(voice: true) }
                }
                .font(.caption)
                .disabled(countdown > 0 || mobile.count < 11 || isLoading)
                Spacer()
            }

            Button {
                Task { await performLogin() }
            } label: {
                Text(isLoading ? "登录中..." : "登录 U净")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(CDSColors.brand)
            .disabled(isLoading || mobile.count < 11 || captcha.isEmpty)
        }
        .cdsCard(style: app.settings.styleMode)
    }

    // MARK: - Wallet Bar

    private var walletTopBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("店铺小票余额")
                    .font(.caption2).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("¥\(app.ujingData.account.balanceYuanText)")
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(CDSColors.brandForeground(scheme))
                    if !app.ujingData.account.college.isEmpty {
                        Text(app.ujingData.account.college).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Button("刷新") { Task { await refreshBalance() } }
                .font(.caption).buttonStyle(.bordered)
            Button("充值") {
                showRecharge = true
                Task { await loadRechargeTiers() }
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .tint(CDSColors.brand)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(CDSColors.card(scheme))
    }

    // MARK: - Unified Orders & Bills Tab

    private var ordersTabView: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack {
                    Text("全部消费与充值账单").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button(loadingOrders ? "加载中..." : "刷新账单") {
                        Task { await loadAllOrders() }
                    }
                    .font(.caption.weight(.semibold))
                    .disabled(loadingOrders)
                }

                if orders.isEmpty {
                    EmptyStateCard(
                        icon: "list.bullet.rectangle.portrait",
                        title: "暂无账单记录",
                        subtitle: "点击「刷新账单」汇总洗衣、饮水、洗浴、吹风与充值记录",
                        actionTitle: "加载账单"
                    ) { Task { await loadAllOrders() } }
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(orders) { o in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        PillBadge(text: o.category, color: o.category == "充值" ? CDSColors.success : CDSColors.brand)
                                        Text(o.storeName).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    }
                                    Text("\(o.createdAt) \(o.detailNote.isEmpty ? "" : "· \(o.detailNote)")")
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(o.amountText).font(.subheadline.bold().monospacedDigit())
                                    Text(o.statusText).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .cdsCard(style: app.settings.styleMode, padding: 12)
                        }
                    }
                }
            }
            .padding(16)
        }
        .task {
            if orders.isEmpty { await loadAllOrders() }
        }
    }

    // MARK: - Recharge Sheet

    private var rechargeSheet: some View {
        NavigationStack {
            List {
                Section("选择充值档位（支付宝）") {
                    if rechargeTiers.isEmpty {
                        ProgressView("加载充值档位...")
                    } else {
                        ForEach(rechargeTiers) { tier in
                            Button {
                                Task { await startRecharge(tier: tier) }
                            } label: {
                                HStack {
                                    Text(String(format: "¥%.2f", Double(tier.priceFen) / 100.0))
                                        .font(.headline.monospacedDigit())
                                    if tier.giftFen > 0 {
                                        PillBadge(text: String(format: "送 ¥%.2f", Double(tier.giftFen) / 100.0), color: CDSColors.success)
                                    }
                                    Spacer()
                                    Text("去支付").font(.caption).foregroundStyle(CDSColors.brand)
                                }
                            }
                        }
                    }
                }
                Section {
                    Text("提示：iOS 侧载版会尝试通过支付宝客户端拉起收银台；若未自动跳转，请在官方 U净 小程序完成充值后回本 App 点击刷新余额。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("店铺小票充值")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { showRecharge = false } }
            }
        }
    }

    // MARK: - Actions

    private func requestCaptcha(voice: Bool) async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await UJingClient.shared.sendCaptcha(mobile: mobile, voice: voice)
            countdown = 60
            app.showToast(voice ? "语音验证码已拨出" : "短信验证码已发送")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func performLogin() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let acc = try await UJingClient.shared.login(mobile: mobile, captcha: captcha)
            app.ujingData.account = acc
            app.saveUJing()
            await refreshBalance()
            app.showToast("U净 登录成功")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func refreshBalance() async {
        guard app.ujingData.account.isLoggedIn else { return }
        if let res = try? await UJingClient.shared.fetchBalance(token: app.ujingData.account.token, subjectId: app.ujingData.account.serviceSubjectId) {
            app.ujingData.account.balanceFen = res.totalFen
            app.ujingData.account.giftBalanceFen = res.giftFen
            app.ujingData.account.balanceAt = Int64(Date().timeIntervalSince1970 * 1000)
            app.saveUJing()
        }
    }

    private func loadRechargeTiers() async {
        rechargeTiers = (try? await UJingClient.shared.fetchRechargeTiers(token: app.ujingData.account.token)) ?? []
    }

    private func startRecharge(tier: RechargeTier) async {
        do {
            let orderInfo = try await UJingClient.shared.createRechargeOrder(
                token: app.ujingData.account.token,
                subjectId: app.ujingData.account.serviceSubjectId,
                priceFen: tier.priceFen
            )
            UJingAlipayBridge.openAlipayOrderInfo(orderInfo) { opened in
                app.showToast(opened ? "已尝试拉起支付宝，支付完成后请刷新余额" : "未检测到支付宝客户端或无法直接拉起")
            }
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func loadAllOrders() async {
        loadingOrders = true
        defer { loadingOrders = false }
        let tok = app.ujingData.account.token
        let sid = app.ujingData.account.serviceSubjectId
        async let w = UJingClient.shared.fetchWasherHistory(token: tok)
        async let wt = UJingClient.shared.fetchWaterHistory(token: tok)
        async let sh = UJingClient.shared.fetchShowerHistory(token: tok)
        async let dr = UJingClient.shared.fetchDryerHistory(token: tok)
        async let rc = (try? UJingClient.shared.fetchRechargeBills(token: tok, subjectId: sid)) ?? []
        let merged = await (w + wt + sh + dr + rc).sorted { $0.createdAt > $1.createdAt }
        orders = merged
    }
}

/// Bridges UJing Alipay payment payloads on iOS via system URL Schemes.
enum UJingAlipayBridge {
    @MainActor
    static func openAlipayURL(_ raw: String, completion: @escaping (Bool) -> Void) {
        guard let url = URL(string: raw) else { completion(false); return }
        UIApplication.shared.open(url, options: [:]) { ok in
            completion(ok)
        }
    }

    @MainActor
    static func openAlipayOrderInfo(_ orderInfo: String, completion: @escaping (Bool) -> Void) {
        let payload: [String: Any] = [
            "fromAppUrlScheme": "schedrios",
            "requestType": "SafePay",
            "dataString": orderInfo
        ]
        if let jsonData = try? JSONSerialization.data(withJSONObject: payload),
           let jsonStr = String(data: jsonData, encoding: .utf8),
           let enc = jsonStr.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "alipay://alipayclient/?\(enc)") {
            UIApplication.shared.open(url, options: [:]) { ok in
                completion(ok)
            }
            return
        }
        completion(false)
    }
}
