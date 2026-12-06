import SwiftUI

// MARK: - Water Tab (CA H5 Channel)

struct UJingWaterTabView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var showScanner = false
    @State private var namingDevice: WaterBinding?
    @State private var nameDraft = ""
    @State private var isStarting = false
    @State private var activeOrder: WaterOrderDetail? = nil
    @State private var pollTask: Task<Void, Never>? = nil

    private var trimmedName: String {
        nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("已绑定饮水机").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button { showScanner = true } label: {
                            Label("扫码绑定", systemImage: "qrcode.viewfinder").font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CDSColors.brand)
                    }

                    if app.ujingData.waterBindings.isEmpty {
                        Text("扫描饮水机二维码保存设备，下次选中它即可开启出水。")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(app.ujingData.waterBindings) { b in
                            let sel = app.ujingData.selectedWaterCd == b.cd
                            HStack {
                                Button {
                                    app.ujingData.selectedWaterCd = b.cd
                                    app.saveUJing()
                                } label: {
                                    HStack {
                                        Image(systemName: sel ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(sel ? CDSColors.brand : .secondary)
                                        VStack(alignment: .leading) {
                                            Text(b.label).font(.subheadline.weight(.medium))
                                            Text(b.cd).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button { beginRenaming(b) } label: {
                                        Label("重命名", systemImage: "pencil")
                                    }
                                }
                                .accessibilityAction(named: Text("重命名")) { beginRenaming(b) }
                                Button(role: .destructive) {
                                    app.ujingData.waterBindings.removeAll { $0.cd == b.cd }
                                    if app.ujingData.selectedWaterCd == b.cd {
                                        app.ujingData.selectedWaterCd = app.ujingData.waterBindings.first?.cd ?? ""
                                    }
                                    app.saveUJing()
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .frame(minWidth: 44, minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("删除\(b.label)")
                            }
                            .padding(8)
                            .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                        }

                        Button {
                            let cd = app.ujingData.selectedWaterCd.isEmpty ? (app.ujingData.waterBindings.first?.cd ?? "") : app.ujingData.selectedWaterCd
                            if !cd.isEmpty { Task { await startDispensing(cd: cd) } }
                        } label: {
                            Label(isStarting ? "正在开启饮水..." : "立即开启出水（小票余额按量结算）", systemImage: "drop.fill")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CDSColors.brandAccent)
                        .disabled(isStarting)
                    }
                }
                .cdsCard(style: app.settings.styleMode)

                if let order = activeOrder {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            PillBadge(text: order.orderStatusName, color: order.isTerminal ? CDSColors.success : CDSColors.brandAccent)
                            Spacer()
                            Text(String(format: "¥%.2f", order.payPriceYuan))
                                .font(.title3.bold().monospacedDigit())
                        }
                        HStack(spacing: 16) {
                            Text("温水：\(order.warmWaterML) ml")
                            Text("热水：\(order.hotWaterML) ml")
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        Text("停止接水后设备会自动结算并扣款。")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                    .cdsCard(style: app.settings.styleMode)
                }
            }
            .padding(16)
        }
        .sheet(isPresented: $showScanner) {
            QRScannerSheet(title: "扫描饮水机二维码") { code in
                guard let cd = UJingClient.parseWaterQR(code) else {
                    app.showToast("未识别到有效的 U净 饮水机二维码（不支持水卡码）")
                    return
                }
                if !app.ujingData.waterBindings.contains(where: { $0.cd == cd }) {
                    let label = "饮水机 #\(app.ujingData.waterBindings.count + 1)"
                    app.ujingData.waterBindings.append(WaterBinding(cd: cd, label: label))
                }
                app.ujingData.selectedWaterCd = cd
                app.saveUJing()
                app.showToast("已绑定饮水机，长按可重命名")
            }
        }
        .alert("重命名饮水机", isPresented: Binding(
            get: { namingDevice != nil },
            set: { if !$0 { namingDevice = nil } }
        ), presenting: namingDevice) { device in
            TextField("例如：宿舍二楼", text: $nameDraft)
            Button("保存名称") {
                guard !trimmedName.isEmpty,
                      let index = app.ujingData.waterBindings.firstIndex(where: { $0.cd == device.cd }) else { return }
                app.ujingData.waterBindings[index].label = trimmedName
                app.saveUJing()
            }
            .disabled(trimmedName.isEmpty)
            Button("取消", role: .cancel) {}
        } message: { device in
            Text("当前名称：\(device.label)")
        }
        .onDisappear { pollTask?.cancel() }
    }

    private func beginRenaming(_ binding: WaterBinding) {
        nameDraft = binding.label
        namingDevice = binding
    }

    private func startDispensing(cd: String) async {
        isStarting = true
        defer { isStarting = false }
        let tok = app.ujingData.account.token
        do {
            let res = try await UJingClient.shared.startWater(token: tok, cd: cd)
            if let bal = res.balanceFen {
                app.ujingData.account.balanceFen = bal
                app.saveUJing()
            }
            app.showToast("饮水机已开启，请接水")
            pollTask?.cancel()
            pollTask = Task {
                try? await Task.sleep(nanoseconds: 700_000_000)
                for _ in 0..<45 {
                    if Task.isCancelled { break }
                    if let d = try? await UJingClient.shared.fetchWaterOrderDetail(token: tok, orderId: res.orderId) {
                        await MainActor.run { activeOrder = d }
                        if d.isTerminal {
                            if let b = try? await UJingClient.shared.fetchBalance(token: tok, subjectId: app.ujingData.account.serviceSubjectId) {
                                await MainActor.run {
                                    app.ujingData.account.balanceFen = b.totalFen
                                    app.saveUJing()
                                }
                            }
                            break
                        }
                    }
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }
        } catch {
            app.showToast(error.localizedDescription)
        }
    }
}

// MARK: - Shower Tab (DA Channel)

struct UJingShowerTabView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var stores: [ShowerStore] = []
    @State private var status: ShowerUserStatus? = nil
    @State private var selectedStoreId = ""
    @State private var hours = 2
    @State private var isLoading = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("洗浴用水码").font(.subheadline.weight(.semibold))
                        Spacer()
                        Button { Task { await loadShower() } } label: {
                            if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                        }
                    }

                    HStack {
                        Text(app.ujingData.showerCode.isEmpty ? "--------" : app.ujingData.showerCode)
                            .font(.system(size: 30, weight: .bold, design: .monospaced))
                            .foregroundStyle(CDSColors.brandForeground(scheme))
                        Spacer()
                        if let st = status {
                            PillBadge(
                                text: st.isActive ? "已激活 · 剩 \(max(1, st.ttlSec / 60)) 分钟" : "未激活",
                                color: st.isActive ? CDSColors.success : .secondary
                            )
                        }
                    }

                    if !stores.isEmpty {
                        Picker("选择浴室门店", selection: $selectedStoreId) {
                            ForEach(stores) { s in
                                Text("\(s.name)（空闲 \(s.free)/\(s.total)）").tag(s.id)
                            }
                        }
                        .onChange(of: selectedStoreId) { id in
                            app.ujingData.showerStoreId = id
                            app.saveUJing()
                        }
                    }

                    Stepper("预约有效时长：\(hours) 小时", value: $hours, in: (status?.minHours ?? 1)...(status?.maxHours ?? 6))
                        .font(.subheadline)

                    HStack(spacing: 10) {
                        Button {
                            Task { await activate() }
                        } label: {
                            Text("激活洗浴预约").frame(maxWidth: .infinity).padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CDSColors.brand)
                        .disabled(selectedStoreId.isEmpty || app.ujingData.showerCode.isEmpty || isLoading)

                        if status?.isActive == true {
                            Button("取消激活", role: .destructive) {
                                Task { await cancelActivation() }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .cdsCard(style: app.settings.styleMode)

                ForEach(stores) { s in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).font(.subheadline.weight(.semibold))
                            Text("空闲 \(s.free) · 使用中 \(s.busy) · 故障 \(s.fault)")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        PillBadge(text: s.free > 0 ? "有空位" : "已满", color: s.free > 0 ? CDSColors.success : CDSColors.danger)
                    }
                    .cdsCard(style: app.settings.styleMode, padding: 12)
                }
            }
            .padding(16)
        }
        .task { await loadShower() }
    }

    private func loadShower() async {
        isLoading = true
        defer { isLoading = false }
        let tok = app.ujingData.account.token
        let candidates = [app.ujingData.showerSubjectId, app.ujingData.account.serviceSubjectId, 38057]
        if let res = try? await UJingClient.shared.fetchShowerStores(token: tok, candidateSubjects: candidates) {
            app.ujingData.showerSubjectId = res.subjectId
            stores = res.stores
            if selectedStoreId.isEmpty {
                selectedStoreId = app.ujingData.showerStoreId.isEmpty ? (res.stores.first?.id ?? "") : app.ujingData.showerStoreId
            }
            let code = await UJingClient.shared.fetchShowerCode(token: tok, subjectId: res.subjectId)
            if !code.isEmpty { app.ujingData.showerCode = code }
            status = try? await UJingClient.shared.fetchShowerStatus(token: tok, subjectId: res.subjectId)
            if let defH = status?.defaultHours, defH > 0 { hours = defH }
            app.saveUJing()
        }
    }

    private func activate() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await UJingClient.shared.activateShower(
                token: app.ujingData.account.token,
                subjectId: app.ujingData.showerSubjectId,
                storeId: selectedStoreId,
                code8: app.ujingData.showerCode,
                hours: hours
            )
            app.showToast("洗浴预约已激活，去浴室输码即可出水")
            await loadShower()
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func cancelActivation() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await UJingClient.shared.cancelShower(
                token: app.ujingData.account.token,
                subjectId: app.ujingData.showerSubjectId,
                storeId: selectedStoreId,
                code8: app.ujingData.showerCode
            )
            app.showToast("已取消洗浴激活")
            await loadShower()
        } catch {
            app.showToast(error.localizedDescription)
        }
    }
}

// MARK: - Dryer Tab (FA + CoreBluetooth Cypress 20736)

struct UJingDryerTabView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @StateObject private var ble = UJingBLEManager()
    @State private var showScanner = false
    @State private var hubInfo: DryerHubInfo? = nil
    @State private var selectedSub: DryerSubDevice? = nil
    @State private var models: [DryerModelOption] = []
    @State private var selectedModel: DryerModelOption? = nil
    @State private var pendingOrderId: String = ""
    @State private var isLoading = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("蓝牙吹风机（Cypress 20736 协议）").font(.subheadline.weight(.semibold))
                            Text(hubInfo != nil ? "MAC: \(hubInfo!.macAddress)" : "扫码识别吹风柜后即可选档并蓝牙直连启动")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { showScanner = true } label: {
                            Label("扫码选机", systemImage: "qrcode.viewfinder").font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CDSColors.brand)
                    }

                    if !app.ujingData.dryerHubId.isEmpty && hubInfo == nil {
                        Button("加载上次绑定的吹风机") {
                            Task { await loadHub(app.ujingData.dryerHubId) }
                        }
                        .font(.caption)
                    }
                }
                .cdsCard(style: app.settings.styleMode)

                if let hub = hubInfo {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("选择吹风机柜位").font(.subheadline.weight(.semibold))
                        HStack(spacing: 10) {
                            ForEach(hub.subDevices) { sub in
                                let sel = selectedSub?.subDeviceId == sub.subDeviceId
                                Button {
                                    selectedSub = sub
                                    Task { await loadModels(sub) }
                                } label: {
                                    VStack(spacing: 4) {
                                        Text(sub.label).font(.subheadline.weight(.semibold))
                                        PillBadge(text: sub.status == 1 ? "空闲" : "使用中", color: sub.status == 1 ? CDSColors.success : CDSColors.warning)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(10)
                                    .background(sel ? CDSColors.brandSoft(scheme) : CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(sel ? CDSColors.brand : Color.clear, lineWidth: 1.5))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if !models.isEmpty {
                            Text("选择档位与时长").font(.subheadline.weight(.semibold)).padding(.top, 4)
                            ForEach(models) { m in
                                let sel = selectedModel?.id == m.id
                                Button {
                                    selectedModel = m
                                } label: {
                                    HStack {
                                        Text("\(m.name)（\(m.timeMinutes) 分钟）").font(.subheadline)
                                        Spacer()
                                        Text(String(format: "¥%.2f", m.priceYuan)).font(.subheadline.bold().monospacedDigit())
                                        if sel { Image(systemName: "checkmark.circle.fill").foregroundStyle(CDSColors.brand) }
                                    }
                                    .padding(10)
                                    .background(sel ? CDSColors.brandSoft(scheme) : CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if let sub = selectedSub, let mod = selectedModel {
                            HStack(spacing: 10) {
                                Button {
                                    Task { await orderAndPay(hub: hub, sub: sub, model: mod, useTicket: true) }
                                } label: {
                                    Text("小票余额下单并蓝牙启动")
                                        .font(.caption.weight(.semibold))
                                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(CDSColors.brand)
                                .disabled(isLoading || ble.isRunning)

                                Button {
                                    Task { await orderAndPay(hub: hub, sub: sub, model: mod, useTicket: false) }
                                } label: {
                                    Text("支付宝下单")
                                        .font(.caption.weight(.semibold))
                                        .padding(.vertical, 10)
                                }
                                .buttonStyle(.bordered)
                                .disabled(isLoading || ble.isRunning)
                            }

                            if !pendingOrderId.isEmpty {
                                Button {
                                    Task { await runBLELaunch(hub: hub, sub: sub, orderId: pendingOrderId) }
                                } label: {
                                    Label(ble.isRunning ? "蓝牙直连启动中..." : "已支付？立即蓝牙直连启动", systemImage: "dot.radiowaves.left.and.right")
                                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(CDSColors.success)
                                .disabled(ble.isRunning)
                            }
                        }
                    }
                    .cdsCard(style: app.settings.styleMode)
                }

                if !ble.logs.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("蓝牙连接日志").font(.subheadline.weight(.semibold))
                            if ble.isRunning { ProgressView().scaleEffect(0.8) }
                        }
                        ForEach(Array(ble.logs.enumerated()), id: \.offset) { _, line in
                            Text("• \(line)").font(.caption2.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cdsCard(style: app.settings.styleMode)
                }
            }
            .padding(16)
        }
        .sheet(isPresented: $showScanner) {
            QRScannerSheet(title: "扫描 U净 吹风机二维码") { code in
                Task { await handleDryerQR(code) }
            }
        }
    }

    private func handleDryerQR(_ fullQR: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let hubId = try await UJingClient.shared.scanDryerQR(token: app.ujingData.account.token, fullQR: fullQR)
            app.ujingData.dryerHubId = hubId
            app.saveUJing()
            await loadHub(hubId)
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func loadHub(_ hubId: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let info = try await UJingClient.shared.fetchDryerHubInfo(token: app.ujingData.account.token, hubId: hubId)
            hubInfo = info
            app.ujingData.dryerMac = info.macAddress
            app.saveUJing()
            if let first = info.subDevices.first {
                selectedSub = first
                await loadModels(first)
            }
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func loadModels(_ sub: DryerSubDevice) async {
        models = (try? await UJingClient.shared.fetchDryerModels(token: app.ujingData.account.token, subDeviceId: sub.subDeviceId)) ?? []
        selectedModel = models.first
    }

    private func orderAndPay(hub: DryerHubInfo, sub: DryerSubDevice, model: DryerModelOption, useTicket: Bool) async {
        isLoading = true
        defer { isLoading = false }
        let tok = app.ujingData.account.token
        do {
            let oid = try await UJingClient.shared.createDryerOrder(token: tok, hubId: hub.hubId, subId: sub.subDeviceId, priceTagId: model.id)
            pendingOrderId = oid
            let payRes = await UJingClient.shared.payOrder(token: tok, orderId: oid, useTicketBalance: useTicket, channelCode: "FA")
            switch payRes {
            case .paidImmediately, .needsPoll:
                await runBLELaunch(hub: hub, sub: sub, orderId: oid)
            case .openAlipayURL(let urlStr):
                UJingAlipayBridge.openAlipayURL(urlStr) { _ in }
                app.showToast("请完成支付宝支付后点击「立即蓝牙直连启动」")
            case .alipayOrderInfo(let info):
                UJingAlipayBridge.openAlipayOrderInfo(info) { _ in }
                app.showToast("请完成支付宝支付后点击「立即蓝牙直连启动」")
            case .insufficientBalance(let m):
                app.showToast("余额不足：\(m)")
            case .failed(let m):
                app.showToast(m)
            }
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func runBLELaunch(hub: DryerHubInfo, sub: DryerSubDevice, orderId: String) async {
        do {
            try await ble.launchDryer(token: app.ujingData.account.token, macAddress: hub.macAddress, deviceIndex: sub.index, orderId: orderId)
            app.showToast("吹风机蓝牙启动成功！")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }
}
