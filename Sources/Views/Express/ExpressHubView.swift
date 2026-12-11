import SwiftUI
import UIKit

struct ExpressHubView: View {
    @EnvironmentObject private var app: AppState
    @StateObject private var manager = ExpressManager.shared
    @Environment(\.colorScheme) private var scheme

    let initialTab: Int

    @State private var mainTab: Int
    @State private var selectedPlatform: ExpressPlatform = .taobao
    @State private var parcelTab: ExpressParcelTab = .wait
    @State private var parcelSearch: String = ""
    @State private var nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)

    // Fullscreen / Detail sheets
    @State private var fullscreenCode: ExpressIdentityCode?
    @State private var showAllCodes = false
    @State private var detailParcel: ExpressParcel?

    // Account login form states
    @State private var accountPlatform: ExpressPlatform = .taobao
    @State private var tbPhone = ""
    @State private var tbSms = ""
    @State private var tbBusy = false
    @State private var tbMultiAccounts: [TaobaoAccountOption] = []
    @State private var showTbMultiSheet = false

    @State private var showPddQRSheet = false

    @State private var jdPhone = ""
    @State private var jdSms = ""
    @State private var jdSession: JdSmsSession?
    @State private var showJdCaptcha = false
    @State private var jdBusy = false
    @State private var jdManualKey = ""
    @State private var jdManualPin = ""

    @State private var sfPhone = ""
    @State private var sfSms = ""
    @State private var showSfGeetest = false
    @State private var sfBusy = false
    @State private var sfManualYjy = ""

    @State private var webLoginConfig: ExpressWebLoginConfig?

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(initialTab: Int = 0) {
        self.initialTab = initialTab
        _mainTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            AppleMusicSegmentBar(
                titles: ["身份码", "包裹(\(manager.count(for: .wait)))", "账号"],
                selection: $mainTab,
                reduceMotion: app.settings.reduceMotion
            )
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            Group {
                switch mainTab {
                case 0: identityCodeTab
                case 1: parcelsTab
                default: accountsTab
                }
            }
        }
        .background(CDSColors.canvas(scheme).ignoresSafeArea())
        .navigationTitle("快递聚合")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    HapticFeedback.light()
                    Task {
                        if mainTab == 0 {
                            await manager.refreshAllIdentityCodes(force: true)
                        } else if mainTab == 1 {
                            await manager.refreshAllParcels(force: true)
                        } else {
                            await manager.verifyAllLogins(force: true)
                        }
                    }
                } label: {
                    if manager.refreshingCodes || manager.refreshingParcels || manager.checkingAllLogins {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
        .task {
            // Auto-select first logged-in platform if default isn't logged in
            if manager.credentials[selectedPlatform] == nil,
               let firstLogged = ExpressPlatform.displayOrder.first(where: { manager.credentials[$0] != nil }) {
                selectedPlatform = firstLogged
            }
            if mainTab == 0 {
                await manager.refreshAllIdentityCodes(force: false)
            } else if mainTab == 1 {
                await manager.refreshAllParcels(force: false)
            }
        }
        .onChange(of: mainTab) { next in
            Task {
                if next == 0 {
                    await manager.refreshAllIdentityCodes(force: false)
                } else if next == 1 {
                    await manager.refreshAllParcels(force: false)
                } else {
                    await manager.verifyAllLogins(force: false)
                }
            }
        }
        .onReceive(ticker) { _ in
            nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            if mainTab == 0,
               let code = manager.identityCodes[selectedPlatform],
               let exp = code.expireAt,
               exp <= nowMs,
               !manager.refreshingCodes {
                Task { await manager.refreshIdentityCode(for: selectedPlatform) }
            }
        }
        .fullScreenCover(item: $fullscreenCode) { code in
            ExpressFullscreenCodeView(code: code)
        }
        .fullScreenCover(isPresented: $showAllCodes) {
            let list = ExpressPlatform.displayOrder.compactMap { manager.identityCodes[$0] }
            ExpressAllCodesSheet(codes: list)
        }
        .sheet(item: $detailParcel) { parcel in
            ExpressDetailSheet(parcel: parcel, manager: manager)
        }
        .sheet(isPresented: $showPddQRSheet) {
            PddQRLoginSheet { cred in
                manager.saveCredential(cred)
                app.showToast("拼多多登录成功！")
                Task {
                    await manager.refreshIdentityCode(for: .pdd)
                    await manager.refreshAllParcels(force: true)
                }
            }
        }
        .sheet(isPresented: $showJdCaptcha) {
            if let s = jdSession {
                JdCaptchaSheet(captchaUrl: s.captchaUrl) { vt in
                    Task { await sendJdSms(session: s, vt: vt) }
                }
            }
        }
        .sheet(isPresented: $showSfGeetest) {
            SfGeetestSheet(
                onValidate: { val in
                    Task { await sendSfSms(geetest: val) }
                },
                onError: { err in
                    app.showToast("顺丰极验加载失败：\(err)")
                }
            )
        }
        .sheet(item: $webLoginConfig) { cfg in
            ExpressWebLoginSheet(config: cfg) { cookies in
                Task { await handleWebLoginCookies(platform: cfg.platform, cookies: cookies, isRiskCheck: !cfg.initialCookies.isEmpty) }
            }
        }
        .sheet(isPresented: $showTbMultiSheet) {
            NavigationStack {
                List(tbMultiAccounts) { opt in
                    Button {
                        showTbMultiSheet = false
                        Task { await selectTaobaoAccount(opt) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(opt.nick).font(.headline).foregroundStyle(.primary)
                                if !opt.lastActiveTime.isEmpty {
                                    Text("最近活跃：\(opt.lastActiveTime)").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if opt.isMostFrequently {
                                PillBadge(text: "常用", color: ExpressPlatform.taobao.brandColor)
                            }
                        }
                    }
                }
                .navigationTitle("选择淘宝账号")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showTbMultiSheet = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .alert("需先在淘宝激活菜鸟驿站", isPresented: $manager.showCainiaoActivateAlert) {
            Button("不再提示", role: .destructive) { manager.suppressCainiaoActivateTip() }
            Button("知道了", role: .cancel) {}
        } message: {
            Text("当前淘宝账号在菜鸟驿站尚未建档（waybill-5026）。请先打开手机淘宝 → 搜索「菜鸟」并展示一次身份码，之后返回刷新即可正常取码。")
        }
    }

    // MARK: - Tab 0: Identity Code

    private var identityCodeTab: some View {
        ScrollView {
            VStack(spacing: 14) {
                // Platform selector pills
                HStack(spacing: 8) {
                    ForEach(ExpressPlatform.displayOrder) { p in
                        let sel = (selectedPlatform == p)
                        let logged = manager.credentials[p] != nil
                        Button {
                            HapticFeedback.selection()
                            selectedPlatform = p
                            if logged && manager.identityCodes[p] == nil {
                                Task { await manager.refreshIdentityCode(for: p) }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(logged ? p.brandColor : Color.secondary.opacity(0.35))
                                    .frame(width: 7, height: 7)
                                Text(p.label)
                                    .font(.subheadline.weight(sel ? .bold : .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .foregroundStyle(sel ? .white : CDSColors.inkPrimary(scheme))
                            .background(sel ? p.brandColor : CDSColors.card(scheme), in: Capsule())
                            .overlay(Capsule().stroke(sel ? Color.clear : CDSColors.hairline(scheme), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }

                if manager.credentials[selectedPlatform] == nil {
                    EmptyStateCard(
                        icon: selectedPlatform.systemImage,
                        title: "尚未登录\(selectedPlatform.label)",
                        subtitle: "登录\(selectedPlatform.fullLabel)后即可一键出示身份码与查件",
                        actionTitle: "去登录\(selectedPlatform.label)"
                    ) {
                        accountPlatform = selectedPlatform
                        mainTab = 2
                    }
                } else if let code = manager.identityCodes[selectedPlatform] {
                    VStack(spacing: 14) {
                        HStack {
                            HStack(spacing: 6) {
                                Circle().fill(selectedPlatform.brandColor).frame(width: 9, height: 9)
                                Text(selectedPlatform.fullLabel)
                                    .font(.headline)
                            }
                            Spacer()
                            if let exp = code.expireAt {
                                let rem = max(0, Int((exp - nowMs) / 1000))
                                PillBadge(
                                    text: String(format: "刷新 %d:%02d", rem / 60, rem % 60),
                                    color: rem <= 20 ? CDSColors.warning : CDSColors.success
                                )
                            }
                        }

                        ExpressCodeGraphicView(
                            content: code.content,
                            type: code.type,
                            maxHeight: code.type == .qr ? 220 : 120
                        )
                        .onTapGesture(count: 2) {
                            HapticFeedback.medium()
                            fullscreenCode = code
                        }

                        Text(code.content)
                            .font(.system(size: 19, weight: .bold, design: .monospaced))
                            .tracking(2.5)
                            .foregroundStyle(CDSColors.inkPrimary(scheme))
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)

                        HStack(spacing: 10) {
                            Button {
                                HapticFeedback.light()
                                fullscreenCode = code
                            } label: {
                                Label("全屏亮码", systemImage: "sun.max.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(selectedPlatform.brandColor)

                            Button {
                                HapticFeedback.light()
                                UIPasteboard.general.string = code.content
                                app.showToast("已复制\(selectedPlatform.label)身份码")
                            } label: {
                                Label("复制", systemImage: "doc.on.doc")
                                    .font(.subheadline.weight(.medium))
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.bordered)
                        }

                        Text("双击码图或点击「全屏亮码」自动调至最高亮度，扫码枪秒扫")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .cdsCard(style: app.settings.styleMode, padding: 16)
                } else if let err = manager.identityErrors[selectedPlatform] {
                    EmptyStateCard(
                        icon: "exclamationmark.triangle.fill",
                        title: "\(selectedPlatform.label)身份码获取失败",
                        subtitle: err,
                        actionTitle: "重试刷新"
                    ) {
                        Task { await manager.refreshIdentityCode(for: selectedPlatform) }
                    }
                } else {
                    VStack(spacing: 12) {
                        ProgressView("正在拉取\(selectedPlatform.label)身份码...")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                    .cdsCard(style: app.settings.styleMode)
                }

                let readyCodes = ExpressPlatform.displayOrder.compactMap { manager.identityCodes[$0] }
                if readyCodes.count >= 2 {
                    Button {
                        HapticFeedback.light()
                        showAllCodes = true
                    } label: {
                        HStack {
                            Image(systemName: "rectangle.grid.1x2.fill")
                                .foregroundStyle(CDSColors.brand)
                            Text("一屏出示全部已登录平台码（\(readyCodes.count) 个）")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        .cdsCard(style: app.settings.styleMode)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .refreshable {
            await manager.refreshAllIdentityCodes(force: true)
        }
    }

    // MARK: - Tab 1: Parcels

    private var parcelsTab: some View {
        ScrollView {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    ForEach(ExpressParcelTab.allCases) { t in
                        let sel = (parcelTab == t)
                        Button {
                            HapticFeedback.selection()
                            parcelTab = t
                        } label: {
                            Text("\(t.title) \(manager.count(for: t))")
                                .font(.caption.weight(sel ? .bold : .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .foregroundStyle(sel ? .white : CDSColors.inkPrimary(scheme))
                                .background(sel ? CDSColors.brand : CDSColors.card(scheme), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                TextField("搜索驿站、取件码、运单号或商品...", text: $parcelSearch)
                    .padding(10)
                    .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                if !manager.parcelError.isEmpty {
                    Text(manager.parcelError)
                        .font(.caption)
                        .foregroundStyle(CDSColors.warning)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cdsCard(style: app.settings.styleMode)
                }

                let groups = manager.stationGroups(for: parcelTab, query: parcelSearch)
                if manager.credentials.filter({ $0.key.supportsParcelList }).isEmpty {
                    EmptyStateCard(
                        icon: "shippingbox",
                        title: "尚未登录支持查件的平台",
                        subtitle: "登录淘宝、拼多多或顺丰后即可自动聚合包裹与取件码（京东仅提供身份码）",
                        actionTitle: "去登录账号"
                    ) {
                        mainTab = 2
                    }
                } else if groups.isEmpty {
                    EmptyStateCard(
                        icon: "tray",
                        title: parcelSearch.isEmpty ? "暂无\(parcelTab.title)包裹" : "未找到匹配的包裹",
                        subtitle: "下拉即可刷新最新包裹状态与取件码",
                        actionTitle: "立即刷新"
                    ) {
                        Task { await manager.refreshAllParcels(force: true) }
                    }
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(groups) { g in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Image(systemName: "building.2.fill")
                                        .font(.caption)
                                        .foregroundStyle(IconAccent.amber.ink(scheme))
                                    Text(g.stationName)
                                        .font(.subheadline.weight(.bold))
                                    Spacer()
                                    Text("\(g.items.count) 件")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }

                                ForEach(g.items) { item in
                                    parcelCard(item)
                                }
                            }
                            .cdsCard(style: app.settings.styleMode)
                        }
                    }
                }
            }
            .padding(16)
        }
        .refreshable {
            await manager.refreshAllParcels(force: true)
        }
    }

    private func parcelCard(_ item: ExpressParcel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Button {
                    HapticFeedback.light()
                    selectedPlatform = item.platform
                    mainTab = 0
                } label: {
                    PillBadge(text: item.platform.label, color: item.platform.brandColor)
                }
                .buttonStyle(.plain)

                if let code = item.pickupCode, !code.isEmpty {
                    Text(code)
                        .font(.title3.bold().monospacedDigit())
                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                    if let src = item.pickupCodeSource {
                        PillBadge(text: "来自\(src.label)", color: IconAccent.teal.ink(scheme))
                    }
                } else {
                    Text(item.status.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()

                if let code = item.pickupCode, !code.isEmpty {
                    Button {
                        HapticFeedback.light()
                        UIPasteboard.general.string = code
                        app.showToast("已复制取件码 \(code)")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let summary = item.summary, !summary.isEmpty {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(CDSColors.inkPrimary(scheme))
                    .lineLimit(2)
            }

            HStack {
                if let no = item.trackingNo, !no.isEmpty {
                    Text(no)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(manager.isManuallyPicked(item) ? "恢复待取" : "标记已取") {
                    HapticFeedback.light()
                    manager.toggleManualPicked(item)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(CDSColors.brand)
                .buttonStyle(.plain)

                Button("物流详情") {
                    HapticFeedback.light()
                    detailParcel = item
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Tab 2: Accounts & Platform Login

    private var accountsTab: some View {
        ScrollView {
            VStack(spacing: 14) {
                // 4 platform status cards
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(ExpressPlatform.displayOrder) { p in
                        let st = manager.loginStates[p] ?? ExpressPlatformState(platform: p)
                        let sel = (accountPlatform == p)
                        Button {
                            HapticFeedback.selection()
                            accountPlatform = p
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(p.brandColor).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.label).font(.subheadline.weight(.bold)).foregroundStyle(.primary)
                                    Text(st.statusText)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(st.loggedIn ? CDSColors.success : (st.needRelogin ? CDSColors.danger : .secondary))
                                }
                                Spacer()
                            }
                            .padding(12)
                            .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(sel ? p.brandColor : CDSColors.hairline(scheme), lineWidth: sel ? 1.5 : 0.6)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                Button {
                    Task { await manager.verifyAllLogins(force: true) }
                } label: {
                    Label(manager.checkingAllLogins ? "正在巡检登录态..." : "重新检查所有平台登录态", systemImage: "checkmark.shield")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .disabled(manager.checkingAllLogins)

                // Selected platform login form
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Circle().fill(accountPlatform.brandColor).frame(width: 10, height: 10)
                        Text("\(accountPlatform.fullLabel)账号登录")
                            .font(.headline)
                        Spacer()
                        if manager.credentials[accountPlatform] != nil {
                            Button("退出登录", role: .destructive) {
                                manager.logout(accountPlatform)
                                app.showToast("已退出\(accountPlatform.label)")
                            }
                            .font(.caption.weight(.semibold))
                        }
                    }

                    switch accountPlatform {
                    case .taobao: taobaoLoginForm
                    case .pdd: pddLoginForm
                    case .jd: jdLoginForm
                    case .sf: sfLoginForm
                    }
                }
                .cdsCard(style: app.settings.styleMode, padding: 16)
            }
            .padding(16)
        }
    }

    // MARK: - Per-Platform Login Forms

    private var taobaoLoginForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("支持短信协议直连登录（推荐）或网页登录，登录态仅保存在本机 Keychain。")
                .font(.caption).foregroundStyle(.secondary)
            TextField("淘宝绑定手机号", text: $tbPhone)
                .keyboardType(.phonePad)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                TextField("4位短信验证码", text: $tbSms)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                Button("获取验证码") {
                    Task { await sendTaobaoSms() }
                }
                .buttonStyle(.bordered)
                .disabled(tbBusy || tbPhone.count < 11)
            }
            HStack(spacing: 10) {
                Button {
                    Task { await loginTaobaoSms() }
                } label: {
                    Text(tbBusy ? "登录中..." : "短信登录淘宝")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(ExpressPlatform.taobao.brandColor)
                .disabled(tbBusy || tbSms.count < 4)

                Button("网页登录") {
                    webLoginConfig = ExpressWebLoginConfig(
                        platform: .taobao,
                        title: "淘宝网页登录",
                        url: "https://login.m.taobao.com/login.htm",
                        initialCookies: [:],
                        cookieDomain: ".taobao.com",
                        desktopUA: false,
                        requiredCookieKeys: ["cookie2", "unb"]
                    )
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var pddLoginForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("推荐使用「扫码登录」（不会挤掉手机拼多多 App），若触发 54002 二次验证会自动引导短信/问答/网页校验。")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    showPddQRSheet = true
                } label: {
                    Label("扫码登录拼多多", systemImage: "qrcode")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(ExpressPlatform.pdd.brandColor)

                Button("网页登录") {
                    webLoginConfig = ExpressWebLoginConfig(
                        platform: .pdd,
                        title: "拼多多网页登录",
                        url: "https://mobile.yangkeduo.com/login.html",
                        initialCookies: [:],
                        cookieDomain: ".yangkeduo.com",
                        desktopUA: false,
                        requiredCookieKeys: ["PDDAccessToken"]
                    )
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var jdLoginForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("京东当前提供身份码出示。点「获取验证码」后完成安全滑块，再输入短信验证码登录。")
                .font(.caption).foregroundStyle(.secondary)
            TextField("京东绑定手机号", text: $jdPhone)
                .keyboardType(.phonePad)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                TextField("短信验证码", text: $jdSms)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                Button("获取验证码") {
                    Task { await prepareJdSms() }
                }
                .buttonStyle(.bordered)
                .disabled(jdBusy || jdPhone.count < 11)
            }
            Button {
                Task { await verifyJdSms() }
            } label: {
                Text(jdBusy ? "登录中..." : "短信登录京东")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(ExpressPlatform.jd.brandColor)
            .disabled(jdBusy || jdSession == nil || jdSms.isEmpty)

            DisclosureGroup("手动粘贴 pt_key / pin（兜底）") {
                VStack(spacing: 8) {
                    TextField("pt_key", text: $jdManualKey).textFieldStyle(.roundedBorder)
                    TextField("pin / pt_pin", text: $jdManualPin).textFieldStyle(.roundedBorder)
                    Button("保存京东凭据") {
                        let k = jdManualKey.trimmingCharacters(in: .whitespacesAndNewlines)
                        let p = jdManualPin.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !k.isEmpty, !p.isEmpty else { return }
                        manager.saveCredential(ExpressCredential(platform: .jd, token: "pt_key=\(k); pin=\(p)", extra: ["pin": p]))
                        app.showToast("已保存京东登录态")
                        Task { await manager.refreshIdentityCode(for: .jd) }
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 6)
            }
            .font(.caption)
        }
    }

    private var sfLoginForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("使用顺丰校园 MIMP 短信登录：登录成功后自动缓存永久后缀，支持离线本地生成顺丰身份码与查询校园待取件。")
                .font(.caption).foregroundStyle(.secondary)
            TextField("顺丰绑定手机号", text: $sfPhone)
                .keyboardType(.phonePad)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 8) {
                TextField("短信验证码", text: $sfSms)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                Button("获取验证码") {
                    guard sfPhone.trimmingCharacters(in: .whitespaces).count >= 11 else {
                        app.showToast("请先输入 11 位手机号")
                        return
                    }
                    showSfGeetest = true
                }
                .buttonStyle(.bordered)
                .disabled(sfBusy || sfPhone.count < 11)
            }
            Button {
                Task { await loginSfSms() }
            } label: {
                Text(sfBusy ? "登录中..." : "短信登录顺丰")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(ExpressPlatform.sf.brandColor)
            .disabled(sfBusy || sfSms.isEmpty)

            DisclosureGroup("手动粘贴驿收发 YJY-Auth（兜底）") {
                VStack(spacing: 8) {
                    TextField("YJY-Auth JWT", text: $sfManualYjy).textFieldStyle(.roundedBorder)
                    Button("保存 YJY-Auth") {
                        let tok = sfManualYjy.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !tok.isEmpty else { return }
                        manager.saveCredential(ExpressCredential(platform: .sf, token: tok))
                        app.showToast("已保存顺丰 YJY-Auth")
                        Task {
                            await manager.refreshIdentityCode(for: .sf)
                            await manager.refreshAllParcels(force: true)
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.top, 6)
            }
            .font(.caption)
        }
    }

    // MARK: - Login Action Handlers

    private func sendTaobaoSms() async {
        tbBusy = true
        defer { tbBusy = false }
        do {
            try await TaobaoExpressClient.shared.sendSmsCode(phone: tbPhone)
            app.showToast("淘宝验证码已发送")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func loginTaobaoSms() async {
        tbBusy = true
        defer { tbBusy = false }
        do {
            let outcome = try await TaobaoExpressClient.shared.loginWithSmsCode(smsCode: tbSms)
            handleTaobaoOutcome(outcome)
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func selectTaobaoAccount(_ opt: TaobaoAccountOption) async {
        tbBusy = true
        defer { tbBusy = false }
        do {
            let outcome = try await TaobaoExpressClient.shared.selectMultiAccount(uniqId: opt.uniqId)
            handleTaobaoOutcome(outcome)
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func handleTaobaoOutcome(_ outcome: TaobaoLoginOutcome) {
        switch outcome {
        case .success(let cred):
            manager.saveCredential(cred)
            app.showToast("淘宝登录成功！")
            Task {
                await manager.refreshIdentityCode(for: .taobao)
                await manager.refreshAllParcels(force: true)
            }
        case .multiAccount(let accounts, _):
            tbMultiAccounts = accounts
            showTbMultiSheet = true
        case .riskCheck(let url, let cookies):
            webLoginConfig = ExpressWebLoginConfig(
                platform: .taobao,
                title: "淘宝安全验证",
                url: url,
                initialCookies: cookies,
                cookieDomain: ".taobao.com",
                desktopUA: false,
                requiredCookieKeys: ["cookie2", "unb"]
            )
        }
    }

    private func handleWebLoginCookies(platform: ExpressPlatform, cookies: [String: String], isRiskCheck: Bool) async {
        do {
            switch platform {
            case .taobao:
                let cred = isRiskCheck
                    ? try await TaobaoExpressClient.shared.completeRiskCheck(webViewCookies: cookies)
                    : try await TaobaoExpressClient.shared.buildCredentialFromCookies(cookies, mobile: tbPhone)
                manager.saveCredential(cred)
                app.showToast("淘宝登录成功！")
                await manager.refreshIdentityCode(for: .taobao)
                await manager.refreshAllParcels(force: true)
            case .pdd:
                guard let token = cookies["PDDAccessToken"], !token.isEmpty else { return }
                var extra: [String: String] = [:]
                if let uid = cookies["pdd_user_id"] { extra["pdd_user_id"] = uid }
                if let uin = cookies["pdd_user_uin"] { extra["pdd_uin"] = uin }
                manager.saveCredential(ExpressCredential(platform: .pdd, token: token, extra: extra))
                app.showToast("拼多多登录成功！")
                await manager.refreshIdentityCode(for: .pdd)
                await manager.refreshAllParcels(force: true)
            default: break
            }
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func prepareJdSms() async {
        jdBusy = true
        defer { jdBusy = false }
        do {
            let s = try await JdExpressClient.shared.prepareSmsLogin(phone: jdPhone)
            jdSession = s
            showJdCaptcha = true
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func sendJdSms(session: JdSmsSession, vt: String) async {
        jdBusy = true
        defer { jdBusy = false }
        do {
            try await JdExpressClient.shared.sendSmsWithVT(session: session, vt: vt)
            app.showToast("京东验证码已发送")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func verifyJdSms() async {
        guard let s = jdSession else { return }
        jdBusy = true
        defer { jdBusy = false }
        do {
            let cred = try await JdExpressClient.shared.verifySmsCode(session: s, smsCode: jdSms)
            manager.saveCredential(cred)
            app.showToast("京东登录成功！")
            await manager.refreshIdentityCode(for: .jd)
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func sendSfSms(geetest: SfGeetestValidate) async {
        sfBusy = true
        defer { sfBusy = false }
        do {
            try await SfExpressClient.shared.sendSmsCode(phone: sfPhone, geetest: geetest)
            app.showToast("顺丰验证码已发送")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func loginSfSms() async {
        sfBusy = true
        defer { sfBusy = false }
        do {
            let cred = try await SfExpressClient.shared.loginByMobile(phone: sfPhone, smsCode: sfSms)
            manager.saveCredential(cred)
            app.showToast("顺丰登录成功！")
            await manager.refreshIdentityCode(for: .sf)
            await manager.refreshAllParcels(force: true)
        } catch {
            app.showToast(error.localizedDescription)
        }
    }
}

// MARK: - Parcel Detail Sheet

private struct ExpressDetailSheet: View {
    let parcel: ExpressParcel
    let manager: ExpressManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var detail: ExpressDetail?
    @State private var isLoading = true
    @State private var errorText = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            PillBadge(text: parcel.platform.label, color: parcel.platform.brandColor)
                            Text(parcel.station).font(.headline)
                        }
                        if let code = parcel.pickupCode, !code.isEmpty {
                            Text("取件码：\(code)").font(.title3.bold().monospacedDigit())
                        }
                        if let no = parcel.trackingNo, !no.isEmpty {
                            Text("运单号：\(no)").font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        if let summary = parcel.summary, !summary.isEmpty {
                            Text(summary).font(.subheadline)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cdsCard()

                    if isLoading {
                        ProgressView("正在拉取物流轨迹...")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    } else if !errorText.isEmpty {
                        Text(errorText).font(.caption).foregroundStyle(CDSColors.warning)
                    } else if let d = detail, !d.tracks.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("物流轨迹").font(.headline)
                            ForEach(d.tracks) { pt in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        if let op = pt.opName, !op.isEmpty {
                                            Text(op).font(.caption.weight(.bold))
                                        }
                                        Spacer()
                                        if let t = pt.opTime, !t.isEmpty {
                                            Text(t).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                        }
                                    }
                                    if let desc = pt.description, !desc.isEmpty {
                                        Text(desc).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Divider()
                            }
                        }
                        .cdsCard()
                    } else {
                        Text("暂无详细物流轨迹")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    }
                }
                .padding(16)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("包裹详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                do {
                    detail = try await manager.fetchDetail(for: parcel)
                } catch {
                    errorText = error.localizedDescription
                }
                isLoading = false
            }
        }
    }
}
