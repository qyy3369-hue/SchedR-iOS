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

    private let subTabTitles = ["洗衣", "饮水", "洗浴", "吹风", "账单"]
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack(path: $app.ujingPath) {
            VStack(spacing: 0) {
                if !app.ujingData.account.isLoggedIn {
                    ScrollView(showsIndicators: false) {
                        loginCard
                            .padding(.horizontal, 16)
                            .padding(.top, 10)
                            .padding(.bottom, 24)
                    }
                    .scrollDismissesKeyboard(.interactively)
                } else {
                    walletHeroBanner
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 8)

                    Picker("U净服务", selection: $subTab) {
                        ForEach(Array(subTabTitles.enumerated()), id: \.offset) { idx, title in
                            Text(title).tag(idx)
                        }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)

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
            .navigationBarTitleDisplayMode(.large)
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
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(CDSColors.brandForeground(scheme))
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
            .withAppRouteDestinations()
        }
    }

    // MARK: - Login Card

    private var loginCard: some View {
        VStack(spacing: 18) {
            AppleMusicHeroCard(
                colors: [Color(red: 0.06, green: 0.58, blue: 0.94), Color(red: 0.16, green: 0.74, blue: 0.72)],
                cornerRadius: 20,
                padding: 18
            ) {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("CAMPUS LIFE")
                            .tracking(0.6)
                            .font(.system(size: 10, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color.white.opacity(0.84))
                        Text("U净校园生活")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text("支持洗衣房、饮水机、浴室与蓝牙直连吹风机")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.white.opacity(0.88))
                    }
                    Spacer()
                    Image(systemName: "washer.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.92))
                }
            }

            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Image(systemName: "iphone")
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                            .frame(width: 22)
                        TextField("11 位手机号", text: $mobile)
                            .keyboardType(.phonePad)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)

                    Divider().padding(.leading, 46)

                    HStack(spacing: 10) {
                        Image(systemName: "number")
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                            .frame(width: 22)
                        TextField("短信/语音验证码", text: $captcha)
                            .keyboardType(.numberPad)

                        Button {
                            HapticFeedback.light()
                            Task { await requestCaptcha(voice: false) }
                        } label: {
                            Text(countdown > 0 ? "\(countdown)s" : "获取短信")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(countdown > 0 || mobile.count < 11 ? CDSColors.inkSecondary(scheme) : CDSColors.brandForeground(scheme))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(CDSColors.brandSoft(scheme), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(countdown > 0 || mobile.count < 11 || isLoading)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .background(CDSColors.elevatedSurface(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                HStack {
                    Button("收不到短信？获取语音验证码") {
                        HapticFeedback.light()
                        Task { await requestCaptcha(voice: true) }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CDSColors.brandForeground(scheme))
                    .disabled(countdown > 0 || mobile.count < 11 || isLoading)
                    Spacer()
                }

                let canLogin = !isLoading && mobile.count >= 11 && !captcha.isEmpty
                Button {
                    HapticFeedback.medium()
                    Task { await performLogin() }
                } label: {
                    Text(isLoading ? "登录中..." : "登录 U净")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(
                            Capsule().fill(
                                canLogin
                                    ? AnyShapeStyle(CDSColors.brandGradient)
                                    : AnyShapeStyle(CDSColors.brand.opacity(0.38))
                            )
                        )
                }
                .buttonStyle(ScalePressButtonStyle())
                .disabled(!canLogin)
            }
            .cdsCard(style: app.settings.styleMode, padding: 16)
        }
    }

    // MARK: - Apple Music Wallet Hero Banner

    private var walletHeroBanner: some View {
        AppleMusicHeroCard(
            colors: [Color(red: 0.08, green: 0.56, blue: 0.94), Color(red: 0.24, green: 0.36, blue: 0.90)],
            cornerRadius: 18,
            padding: 14
        ) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("店铺小票余额")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.84))
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("¥\(app.ujingData.account.balanceYuanText)")
                            .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                        if !app.ujingData.account.college.isEmpty {
                            Text(app.ujingData.account.college)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(Color.white.opacity(0.84))
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    Button {
                        HapticFeedback.light()
                        Task { await refreshBalance() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.white.opacity(0.22), in: Circle())
                    }
                    .buttonStyle(ScalePressButtonStyle(scale: 0.92))

                    Button {
                        HapticFeedback.light()
                        showRecharge = true
                        Task { await loadRechargeTiers() }
                    } label: {
                        Text("充值")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color(red: 0.12, green: 0.44, blue: 0.92))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(ScalePressButtonStyle())
                }
            }
        }
    }

    // MARK: - Unified Orders & Bills Tab

    private var ordersTabView: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                HStack {
                    Text("全部消费与充值账单")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                    Spacer()
                    Button {
                        HapticFeedback.light()
                        Task { await loadAllOrders() }
                    } label: {
                        Text(loadingOrders ? "加载中..." : "刷新账单")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                    }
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
                    LazyVStack(spacing: 10) {
                        ForEach(orders) { o in
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        PillBadge(text: o.category, color: o.category == "充值" ? CDSColors.success : CDSColors.brandForeground(scheme))
                                        Text(o.storeName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(CDSColors.inkPrimary(scheme))
                                            .lineLimit(1)
                                    }
                                    Text("\(o.createdAt) \(o.detailNote.isEmpty ? "" : "· \(o.detailNote)")")
                                        .font(.caption2)
                                        .foregroundStyle(CDSColors.inkSecondary(scheme))
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(o.amountText)
                                        .font(.subheadline.bold().monospacedDigit())
                                        .foregroundStyle(o.category == "充值" ? CDSColors.success : CDSColors.inkPrimary(scheme))
                                    Text(o.statusText)
                                        .font(.caption2)
                                        .foregroundStyle(CDSColors.inkSecondary(scheme))
                                }
                            }
                            .cdsCard(style: app.settings.styleMode, padding: 12)
                        }
                    }
                }
            }
            .padding(16)
        }
        .refreshable {
            await refreshBalance()
            await loadAllOrders()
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
                                HapticFeedback.light()
                                Task { await startRecharge(tier: tier) }
                            } label: {
                                HStack {
                                    Text(String(format: "¥%.2f", Double(tier.priceFen) / 100.0))
                                        .font(.headline.monospacedDigit())
                                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                                    if tier.giftFen > 0 {
                                        PillBadge(text: String(format: "送 ¥%.2f", Double(tier.giftFen) / 100.0), color: CDSColors.success)
                                    }
                                    Spacer()
                                    Text("去支付")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(CDSColors.brandForeground(scheme))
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
            HapticFeedback.success()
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
