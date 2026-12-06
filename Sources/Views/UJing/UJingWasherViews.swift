import SwiftUI

struct UJingWasherTabView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var stores: [WasherStore] = []
    @State private var runningOrder: WasherRunningOrder? = nil
    @State private var searchText = ""
    @State private var isLoading = false
    @State private var selectedStore: WasherStore? = nil
    @State private var showScanner = false
    @State private var scannedDeviceTarget: ScannedWasherTarget? = nil

    struct ScannedWasherTarget: Identifiable {
        let id = UUID()
        let deviceId: String
        let deviceTypeId: String
    }

    private var filteredStores: [WasherStore] {
        let favs = Set(app.ujingData.favoriteStoreIds)
        let q = searchText.trimmingCharacters(in: .whitespaces)
        return stores.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
            .sorted { a, b in
                let fa = favs.contains(a.id), fb = favs.contains(b.id)
                if fa != fb { return fa }
                return a.distanceKm < b.distanceKm
            }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let running = runningOrder {
                    runningOrderCard(running)
                }

                HStack(spacing: 8) {
                    TextField("搜索东苑 / 西苑 / 北苑 / 南苑洗衣房...", text: $searchText)
                        .padding(10)
                        .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 10))
                    Button { showScanner = true } label: {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.title3)
                            .padding(10)
                            .background(CDSColors.brandSoft(scheme), in: RoundedRectangle(cornerRadius: 10))
                    }
                    Button { Task { await refreshAll() } } label: {
                        if isLoading { ProgressView().padding(10) }
                        else {
                            Image(systemName: "arrow.clockwise")
                                .padding(10)
                                .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }

                if filteredStores.isEmpty {
                    EmptyStateCard(
                        icon: "washer",
                        title: isLoading ? "正在枚举全校洗衣房..." : "暂无洗衣房列表",
                        subtitle: "点击刷新拉取全校洗衣房空闲设备与状态",
                        actionTitle: "立即刷新"
                    ) { Task { await refreshAll() } }
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredStores) { store in
                            let isFav = app.ujingData.favoriteStoreIds.contains(store.id)
                            Button {
                                selectedStore = store
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(store.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(CDSColors.inkPrimary(scheme))
                                        Spacer()
                                        Text(String(format: "%.2f km", store.distanceKm))
                                            .font(.caption2).foregroundStyle(.secondary)
                                        Button {
                                            if isFav { app.ujingData.favoriteStoreIds.removeAll { $0 == store.id } }
                                            else { app.ujingData.favoriteStoreIds.append(store.id) }
                                            app.saveUJing()
                                        } label: {
                                            Image(systemName: isFav ? "star.fill" : "star")
                                                .foregroundStyle(isFav ? CDSColors.warning : .secondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    HStack(spacing: 8) {
                                        ForEach(store.summaries) { s in
                                            PillBadge(
                                                text: "\(s.name) \(s.access)/\(s.num)空闲",
                                                color: s.access > 0 ? CDSColors.success : .secondary
                                            )
                                        }
                                    }
                                }
                                .cdsCard(style: app.settings.styleMode, padding: 12)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
        .task {
            if stores.isEmpty { await refreshAll() }
        }
        .sheet(item: $selectedStore) { store in
            WasherStoreOrderSheet(store: store, directDeviceId: "", directDeviceTypeId: "") {
                Task { await refreshAll() }
            }
        }
        .sheet(item: $scannedDeviceTarget) { target in
            WasherStoreOrderSheet(
                store: WasherStore(id: "", name: "扫码洗衣设备", distanceKm: 0, subjectName: "", summaries: []),
                directDeviceId: target.deviceId,
                directDeviceTypeId: target.deviceTypeId
            ) {
                Task { await refreshAll() }
            }
        }
        .sheet(isPresented: $showScanner) {
            QRScannerSheet(title: "扫描洗衣机/烘干机二维码") { code in
                Task { await handleScanQR(code) }
            }
        }
    }

    private func runningOrderCard(_ o: WasherRunningOrder) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                PillBadge(text: o.statusRemark.isEmpty ? "进行中订单" : o.statusRemark, color: CDSColors.brand)
                Text("\(o.storeName) \(o.deviceNo)").font(.subheadline.weight(.semibold))
                Spacer()
                if o.remainTimeSec > 0 {
                    Text("剩 \(max(1, o.remainTimeSec / 60)) 分钟")
                        .font(.caption.bold()).foregroundStyle(CDSColors.brandForeground(scheme))
                }
            }
            Text("\(o.workModel) · \(o.deviceTypeName) · ¥\(String(format: "%.2f", o.priceYuan))")
                .font(.caption).foregroundStyle(.secondary)

            HStack(spacing: 8) {
                if !o.isPaid {
                    Button("小票余额支付") {
                        Task { await payRunningOrder(o.orderId, useTicket: true) }
                    }
                    .buttonStyle(.borderedProminent).tint(CDSColors.brand).font(.caption)

                    Button("支付宝支付") {
                        Task { await payRunningOrder(o.orderId, useTicket: false) }
                    }
                    .buttonStyle(.bordered).font(.caption)
                } else {
                    Button("启动") { Task { await control(o.orderId, action: "start") } }.buttonStyle(.borderedProminent).tint(CDSColors.success).font(.caption)
                    Button("暂停") { Task { await control(o.orderId, action: "stop") } }.buttonStyle(.bordered).font(.caption)
                    Button("继续") { Task { await control(o.orderId, action: "continue") } }.buttonStyle(.bordered).font(.caption)
                }
                Spacer()
                Button("取消订单", role: .destructive) {
                    Task {
                        do {
                            try await UJingClient.shared.cancelWasher(token: app.ujingData.account.token, orderId: o.orderId)
                            app.showToast("已取消订单")
                            await refreshAll()
                        } catch { app.showToast(error.localizedDescription) }
                    }
                }
                .font(.caption)
            }
        }
        .cdsCard(style: app.settings.styleMode)
    }

    private func refreshAll() async {
        isLoading = true
        defer { isLoading = false }
        let tok = app.ujingData.account.token
        async let r = UJingClient.shared.fetchLastRunningWasher(token: tok)
        let loc = await LocationHelper.shared.fetchOneShotLocation()
        let lat = loc?.coordinate.latitude ?? 39.060886
        let lon = loc?.coordinate.longitude ?? 117.107388
        async let s = (try? UJingClient.shared.fetchCampusWasherStores(token: tok, lat: lat, lon: lon)) ?? []
        runningOrder = await r
        stores = await s
    }

    private func handleScanQR(_ code: String) async {
        do {
            let res = try await UJingClient.shared.scanWasherQR(token: app.ujingData.account.token, qrCode: code)
            if !res.enabled {
                app.showToast(res.reason.isEmpty ? "该设备当前不可下单" : res.reason)
                return
            }
            scannedDeviceTarget = ScannedWasherTarget(deviceId: res.deviceId, deviceTypeId: res.deviceTypeId)
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func control(_ orderId: Int64, action: String) async {
        do {
            try await UJingClient.shared.controlWasher(token: app.ujingData.account.token, orderId: orderId, action: action)
            app.showToast("已发送指令")
            await refreshAll()
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func payRunningOrder(_ orderId: Int64, useTicket: Bool) async {
        let res = await UJingClient.shared.payOrder(token: app.ujingData.account.token, orderId: String(orderId), useTicketBalance: useTicket, channelCode: "BA")
        switch res {
        case .paidImmediately, .needsPoll:
            app.showToast("支付完成")
            await refreshAll()
        case .openAlipayURL(let urlStr):
            UJingAlipayBridge.openAlipayURL(urlStr) { ok in
                app.showToast(ok ? "已跳转支付宝支付" : "无法打开支付宝")
            }
        case .alipayOrderInfo(let info):
            UJingAlipayBridge.openAlipayOrderInfo(info) { ok in
                app.showToast(ok ? "已尝试拉起支付宝" : "无法打开支付宝")
            }
        case .insufficientBalance(let m):
            app.showToast("小票余额不足：\(m)")
        case .failed(let m):
            app.showToast(m)
        }
    }
}

// MARK: - Washer Store & Order Placement Sheet

struct WasherStoreOrderSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.dismiss) private var dismiss

    let store: WasherStore
    let directDeviceId: String
    let directDeviceTypeId: String
    let onOrderComplete: () -> Void

    @State private var tags: [WasherDeviceTag] = []
    @State private var notice = ""
    @State private var selectedTagId = ""
    @State private var programs: [WasherProgram] = []
    @State private var selectedProgramId: Int64? = nil
    @State private var selectedAddons: [String: String] = [:]
    @State private var enableSelfClean = false
    @State private var selfCleanId: String? = nil
    @State private var selectedDryMinutes: Int = 0
    @State private var isLoading = false

    private var activeProgram: WasherProgram? {
        programs.first(where: { $0.workModelId == selectedProgramId })
    }

    var body: some View {
        NavigationStack {
            Form {
                if !notice.isEmpty {
                    Section("门店公告") {
                        Text(notice).font(.caption).foregroundStyle(.secondary)
                    }
                }

                if !tags.isEmpty {
                    Section("设备类型") {
                        Picker("选择机型", selection: $selectedTagId) {
                            ForEach(tags) { t in
                                Text("\(t.deviceTypeName)（\(t.idleNum)/\(t.totalNum) 空闲）").tag(t.deviceTypeId)
                            }
                        }
                        .onChange(of: selectedTagId) { newId in
                            Task { await loadPrograms(deviceTypeId: newId) }
                        }
                    }
                }

                Section("洗涤 / 烘干套餐") {
                    if isLoading && programs.isEmpty {
                        ProgressView("加载套餐...")
                    } else {
                        ForEach(programs) { p in
                            Button {
                                selectedProgramId = p.workModelId
                                selectedAddons = [:]
                                selectedDryMinutes = p.dryTimeOptions.first ?? 0
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.workModelName).font(.subheadline.weight(.semibold))
                                        Text("\(p.timeMinutes) 分钟 \(p.description.isEmpty ? "" : "· \(p.description)")")
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(String(format: "¥%.2f", Double(p.basePriceFen) / 100.0))
                                        .font(.subheadline.bold().monospacedDigit())
                                    if selectedProgramId == p.workModelId {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(CDSColors.brand)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let prog = activeProgram {
                    if !prog.addons.isEmpty {
                        Section("加购选项（洗衣液 / 除菌等）") {
                            ForEach(prog.addons) { feat in
                                Picker(feat.name, selection: Binding(
                                    get: { selectedAddons[feat.key] ?? "" },
                                    set: { selectedAddons[feat.key] = $0 }
                                )) {
                                    Text("不加购").tag("")
                                    ForEach(feat.options) { opt in
                                        Text("\(opt.name) (+¥\(String(format: "%.2f", Double(opt.priceFen) / 100.0)))").tag(opt.id)
                                    }
                                }
                            }
                        }
                    }

                    if !prog.dryTimeOptions.isEmpty {
                        Section("烘干时长（按 10 分钟计费）") {
                            Picker("时长", selection: $selectedDryMinutes) {
                                ForEach(prog.dryTimeOptions, id: \.self) { m in Text("\(m) 分钟").tag(m) }
                            }
                            .pickerStyle(.segmented)
                        }
                    }

                    if selfCleanId != nil {
                        Section("附加清洁") {
                            Toggle("开启筒自洁", isOn: $enableSelfClean)
                        }
                    }

                    Section {
                        Button {
                            Task { await createAndPay(prog: prog, useTicket: true) }
                        } label: {
                            Text("下单并用小票余额支付").frame(maxWidth: .infinity)
                        }
                        .disabled(isLoading)

                        Button {
                            Task { await createAndPay(prog: prog, useTicket: false) }
                        } label: {
                            Text("下单并用支付宝支付").frame(maxWidth: .infinity)
                        }
                        .disabled(isLoading)
                    }
                }
            }
            .navigationTitle(store.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
            }
            .task { await bootstrap() }
        }
    }

    private func bootstrap() async {
        isLoading = true
        defer { isLoading = false }
        let tok = app.ujingData.account.token
        if !directDeviceId.isEmpty {
            selectedTagId = directDeviceTypeId
            await loadPrograms(deviceTypeId: directDeviceTypeId)
        } else if let res = try? await UJingClient.shared.fetchWasherStoreDetail(token: tok, storeId: store.id) {
            tags = res.tags
            notice = res.notice
            if let first = tags.first {
                selectedTagId = first.deviceTypeId
                await loadPrograms(deviceTypeId: first.deviceTypeId)
            }
        }
    }

    private func loadPrograms(deviceTypeId: String) async {
        let tok = app.ujingData.account.token
        if let list = try? await UJingClient.shared.fetchWasherPrograms(token: tok, storeId: store.id, deviceTypeId: deviceTypeId, deviceId: directDeviceId) {
            programs = list
            selectedProgramId = list.first?.workModelId
            selectedDryMinutes = list.first?.dryTimeOptions.first ?? 0
        }
        if !store.id.isEmpty {
            selfCleanId = await UJingClient.shared.fetchWasherSelfCleanId(token: tok, storeId: store.id, deviceTypeId: deviceTypeId)
        }
    }

    private func createAndPay(prog: WasherProgram, useTicket: Bool) async {
        isLoading = true
        defer { isLoading = false }
        let tok = app.ujingData.account.token
        do {
            let orderId = try await UJingClient.shared.createWasherOrder(
                token: tok,
                storeId: store.id,
                deviceTypeId: selectedTagId,
                deviceId: directDeviceId,
                program: prog,
                selectedAddons: selectedAddons,
                selfCleanId: enableSelfClean ? selfCleanId : nil,
                dryMinutes: prog.dryTimeOptions.isEmpty ? nil : selectedDryMinutes
            )
            let res = await UJingClient.shared.payOrder(token: tok, orderId: String(orderId), useTicketBalance: useTicket, channelCode: "BA")
            switch res {
            case .paidImmediately, .needsPoll:
                app.showToast("下单并支付成功！")
                onOrderComplete()
                dismiss()
            case .openAlipayURL(let urlStr):
                UJingAlipayBridge.openAlipayURL(urlStr) { _ in }
                onOrderComplete()
                dismiss()
            case .alipayOrderInfo(let info):
                UJingAlipayBridge.openAlipayOrderInfo(info) { _ in }
                onOrderComplete()
                dismiss()
            case .insufficientBalance(let m):
                app.showToast("小票余额不足：\(m)")
            case .failed(let m):
                app.showToast(m)
            }
        } catch {
            app.showToast(error.localizedDescription)
        }
    }
}
