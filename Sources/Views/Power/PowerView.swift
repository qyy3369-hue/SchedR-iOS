import SwiftUI
import Charts

struct PowerView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    @State private var activeTab = 0 // 0=照明电费, 1=空调电费
    @State private var isLoading = false
    @State private var showLightBind = false
    @State private var showAirBind = false
    @State private var webItem: WebURLItem? = nil

    // Light login & 4-level bind states
    @State private var lightAcc = ""
    @State private var lightPwd = ""
    @State private var campuses: [PowerNode] = []
    @State private var buildings: [PowerNode] = []
    @State private var floors: [PowerNode] = []
    @State private var rooms: [PowerNode] = []
    @State private var selCampus: PowerNode? = nil
    @State private var selBuilding: PowerNode? = nil
    @State private var selFloor: PowerNode? = nil
    @State private var selRoom: PowerNode? = nil

    // Air bind states
    @State private var airCampus = "东苑"
    @State private var airBuildings: [String] = []
    @State private var airRooms: [String] = []
    @State private var selAirBuilding = ""
    @State private var selAirRoom = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Picker("电费类型", selection: $activeTab) {
                        Text("照明电费（慧新E校）").tag(0)
                        Text("空调电费（智能用电）").tag(1)
                    }
                    .pickerStyle(.segmented)

                    if activeTab == 0 {
                        lightingSection
                    } else {
                        airSection
                    }
                }
                .padding(16)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("宿舍电费")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        Task {
                            if activeTab == 0 { await refreshLightMeter() }
                            else { await refreshAirBalance() }
                        }
                    } label: {
                        if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                }
            }
            .sheet(isPresented: $showLightBind) { lightBindSheet }
            .sheet(isPresented: $showAirBind) { airBindSheet }
            .sheet(item: $webItem) { item in
                CookieWebViewSheet(title: item.title, url: item.url, cookies: item.cookies)
            }
        }
    }

    // MARK: - Lighting Power

    private var lightingSection: some View {
        let daysLeft = PowerHistoryStore.estimatedDaysLeft(points: app.lightPowerHistory)
        let kwhVal = Double(app.powerState.battery) ?? -1
        let lowWarning = kwhVal >= 0 && kwhVal < 15

        return VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    PillBadge(text: lowWarning ? "电量偏低" : "照明电表", color: lowWarning ? CDSColors.danger : CDSColors.brand)
                    Spacer()
                    Button(app.powerState.lightBound ? "重新绑定" : "登录并绑定房间") {
                        lightAcc = app.powerState.account.isEmpty ? app.settings.account : app.powerState.account
                        lightPwd = KeychainStore.load(forKey: "power_password")
                        showLightBind = true
                    }
                    .font(.caption.weight(.semibold))
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(app.powerState.battery.isEmpty ? "--" : app.powerState.battery)
                        .font(.system(size: 52, weight: .bold).monospacedDigit())
                        .foregroundStyle(lowWarning ? CDSColors.danger : CDSColors.brandForeground(scheme))
                    Text("度 (kWh)").font(.subheadline).foregroundStyle(.secondary)
                    Spacer()
                    if let d = daysLeft {
                        VStack(alignment: .trailing) {
                            Text("预计可用").font(.caption2).foregroundStyle(.secondary)
                            Text(String(format: "%.1f 天", d)).font(.headline.monospacedDigit()).foregroundStyle(CDSColors.success)
                        }
                    }
                }

                if app.powerState.lightBound {
                    Text("\(app.powerState.campusName) · \(app.powerState.buildingName) · \(app.powerState.floorName) · \(app.powerState.roomName)")
                        .font(.caption).foregroundStyle(.secondary)
                    if !app.powerState.deviceCode.isEmpty {
                        Text("表号：\(app.powerState.deviceCode)")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        Task { await refreshLightMeter() }
                    } label: {
                        Label("刷新读数", systemImage: "bolt.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CDSColors.brand)
                    .disabled(!app.powerState.lightBound || isLoading)

                    Button {
                        if let u = URL(string: PowerClient.lightPayWebURL) {
                            webItem = WebURLItem(title: "照明电费充值", url: u, cookies: [])
                        }
                    } label: {
                        Label("去充值", systemImage: "creditcard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .cdsCard(style: app.settings.styleMode)

            powerChartCard(title: "近 30 天照明电量趋势（度）", points: app.lightPowerHistory, color: CDSColors.brand)
        }
    }

    // MARK: - Air Conditioning Power

    private var airSection: some View {
        let daysLeft = PowerHistoryStore.estimatedDaysLeft(points: app.airPowerHistory)
        return VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    PillBadge(text: "hfopte 空调电费", color: CDSColors.brandAccent)
                    Spacer()
                    Button(app.powerState.airBound ? "重新绑定" : "绑定空调宿舍") {
                        showAirBind = true
                        Task { await loadAirBuildings() }
                    }
                    .font(.caption.weight(.semibold))
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(app.powerState.airMoney.isEmpty ? "--" : "¥\(app.powerState.airMoney)")
                        .font(.system(size: 52, weight: .bold).monospacedDigit())
                        .foregroundStyle(CDSColors.brandAccent)
                    Spacer()
                    if let d = daysLeft {
                        VStack(alignment: .trailing) {
                            Text("预计可用").font(.caption2).foregroundStyle(.secondary)
                            Text(String(format: "%.1f 天", d)).font(.headline.monospacedDigit())
                        }
                    }
                }

                if app.powerState.airBound {
                    Text("\(app.powerState.airUser.replacingOccurrences(of: "_", with: " · "))  (\(app.powerState.airId))")
                        .font(.caption).foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Button {
                        Task { await refreshAirBalance() }
                    } label: {
                        Label("刷新余额", systemImage: "snowflake")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CDSColors.brandAccent)
                    .disabled(!app.powerState.airBound || isLoading)

                    if app.powerState.airBound {
                        Button {
                            if let u = PowerClient.airRechargeURL(userInfo: app.powerState.airUser, dormId: app.powerState.airId) {
                                webItem = WebURLItem(title: "空调电费充值", url: u, cookies: [])
                            }
                        } label: {
                            Label("充值", systemImage: "creditcard")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            if let u = PowerClient.airHistoryURL(userInfo: app.powerState.airUser, dormId: app.powerState.airId) {
                                webItem = WebURLItem(title: "空调充值记录", url: u, cookies: [])
                            }
                        } label: {
                            Image(systemName: "list.bullet.rectangle")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .cdsCard(style: app.settings.styleMode)

            powerChartCard(title: "近 30 天空调余额趋势（元）", points: app.airPowerHistory, color: CDSColors.brandAccent)
        }
    }

    private func powerChartCard(title: String, points: [PowerHistoryPoint], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            if points.count < 2 {
                Text("累计 2 天以上查询读数后将自动绘制消耗趋势曲线并估算剩余天数。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Chart(points) { pt in
                    let d = Date(timeIntervalSince1970: Double(pt.at) / 1000.0)
                    LineMark(x: .value("日期", d), y: .value("余量", pt.kwh))
                        .foregroundStyle(color)
                        .interpolationMethod(.catmullRom)
                    AreaMark(x: .value("日期", d), y: .value("余量", pt.kwh))
                        .foregroundStyle(color.opacity(0.15).gradient)
                        .interpolationMethod(.catmullRom)
                }
                .frame(height: 160)
            }
        }
        .cdsCard(style: app.settings.styleMode)
    }

    // MARK: - Bind Sheets

    private var lightBindSheet: some View {
        NavigationStack {
            Form {
                Section("第一步：登录慧新E校一卡通") {
                    TextField("学号", text: $lightAcc).textInputAutocapitalization(.never)
                    SecureField("一卡通密码（通常为身份证后6位或查询密码）", text: $lightPwd)
                    Button("登录并拉取校区列表") {
                        Task { await loginAndFetchCampuses() }
                    }
                    .disabled(lightAcc.isEmpty || lightPwd.isEmpty || isLoading)
                }

                if !campuses.isEmpty {
                    Section("第二步：四级联动选择房间") {
                        Picker("1. 校区", selection: $selCampus) {
                            Text("请选择").tag(PowerNode?.none)
                            ForEach(campuses) { n in Text(n.name).tag(PowerNode?.some(n)) }
                        }
                        .onChange(of: selCampus) { v in
                            selBuilding = nil; selFloor = nil; selRoom = nil; buildings = []; floors = []; rooms = []
                            if let c = v { Task { await loadLightLevel(1, campus: c.value) } }
                        }

                        if !buildings.isEmpty {
                            Picker("2. 楼栋", selection: $selBuilding) {
                                Text("请选择").tag(PowerNode?.none)
                                ForEach(buildings) { n in Text(n.name).tag(PowerNode?.some(n)) }
                            }
                            .onChange(of: selBuilding) { v in
                                selFloor = nil; selRoom = nil; floors = []; rooms = []
                                if let c = selCampus, let b = v { Task { await loadLightLevel(2, campus: c.value, building: b.value) } }
                            }
                        }

                        if !floors.isEmpty {
                            Picker("3. 楼层", selection: $selFloor) {
                                Text("请选择").tag(PowerNode?.none)
                                ForEach(floors) { n in Text(n.name).tag(PowerNode?.some(n)) }
                            }
                            .onChange(of: selFloor) { v in
                                selRoom = nil; rooms = []
                                if let c = selCampus, let b = selBuilding, let f = v {
                                    Task { await loadLightLevel(3, campus: c.value, building: b.value, floor: f.value) }
                                }
                            }
                        }

                        if !rooms.isEmpty {
                            Picker("4. 房间", selection: $selRoom) {
                                Text("请选择").tag(PowerNode?.none)
                                ForEach(rooms) { n in Text(n.name).tag(PowerNode?.some(n)) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("绑定照明电费")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showLightBind = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成绑定") {
                        guard let c = selCampus, let b = selBuilding, let f = selFloor, let r = selRoom else { return }
                        app.powerState.campusId = c.value; app.powerState.campusName = c.name
                        app.powerState.buildingId = b.value; app.powerState.buildingName = b.name
                        app.powerState.floorId = f.value; app.powerState.floorName = f.name
                        app.powerState.roomId = r.value; app.powerState.roomName = r.name
                        app.savePower()
                        showLightBind = false
                        Task { await refreshLightMeter() }
                    }
                    .disabled(selRoom == nil)
                }
            }
        }
    }

    private var airBindSheet: some View {
        NavigationStack {
            Form {
                Section("选择空调宿舍（天津工业大学）") {
                    Picker("苑区", selection: $airCampus) {
                        ForEach(PowerClient.airCampuses, id: \.self) { c in Text(c).tag(c) }
                    }
                    .onChange(of: airCampus) { _ in Task { await loadAirBuildings() } }

                    if !airBuildings.isEmpty {
                        Picker("楼栋", selection: $selAirBuilding) {
                            Text("请选择").tag("")
                            ForEach(airBuildings, id: \.self) { b in Text(b).tag(b) }
                        }
                        .onChange(of: selAirBuilding) { b in
                            if !b.isEmpty { Task { await loadAirRooms(building: b) } }
                        }
                    }

                    if !airRooms.isEmpty {
                        Picker("房间号", selection: $selAirRoom) {
                            Text("请选择").tag("")
                            ForEach(airRooms, id: \.self) { r in Text(r).tag(r) }
                        }
                    }
                }
            }
            .navigationTitle("绑定空调电费")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { showAirBind = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("绑定") {
                        Task { await completeAirBind() }
                    }
                    .disabled(selAirBuilding.isEmpty || selAirRoom.isEmpty || isLoading)
                }
            }
        }
    }

    // MARK: - Actions

    private func loginAndFetchCampuses() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let (tok, _) = try await PowerClient.loginLight(account: lightAcc, password: lightPwd)
            app.powerState.account = lightAcc
            app.powerState.token = tok
            app.powerState.tokenAt = Int64(Date().timeIntervalSince1970 * 1000)
            KeychainStore.save(lightPwd, forKey: "power_password")
            app.savePower()
            campuses = try await PowerClient.fetchLightNodes(token: tok, level: 0)
            app.showToast("登录成功，请选择宿舍楼")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func loadLightLevel(_ level: Int, campus: String, building: String = "", floor: String = "") async {
        do {
            let list = try await PowerClient.fetchLightNodes(token: app.powerState.token, level: level, campus: campus, building: building, floor: floor)
            switch level {
            case 1: buildings = list
            case 2: floors = list
            case 3: rooms = list
            default: break
            }
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func refreshLightMeter() async {
        guard app.powerState.lightBound else { return }
        isLoading = true
        defer { isLoading = false }

        func readOnce() async throws -> PowerMeter {
            try await PowerClient.readLightMeter(
                token: app.powerState.token,
                campus: app.powerState.campusId,
                building: app.powerState.buildingId,
                floor: app.powerState.floorId,
                room: app.powerState.roomId
            )
        }

        do {
            let meter: PowerMeter
            do {
                meter = try await readOnce()
            } catch PowerError.authExpired {
                let pwd = KeychainStore.load(forKey: "power_password")
                guard !app.powerState.account.isEmpty, !pwd.isEmpty else { throw PowerError.authExpired }
                let (newTok, _) = try await PowerClient.loginLight(account: app.powerState.account, password: pwd)
                app.powerState.token = newTok
                meter = try await readOnce()
            }
            app.powerState.battery = meter.battery
            app.powerState.deviceName = meter.deviceName
            app.powerState.deviceCode = meter.deviceCode
            app.powerState.meterAt = Int64(Date().timeIntervalSince1970 * 1000)
            if let kwh = Double(meter.battery) {
                PowerHistoryStore.record(series: "light", value: kwh)
            }
            app.savePower()
            app.showToast("当前剩余电量 \(meter.battery) 度")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func loadAirBuildings() async {
        isLoading = true
        defer { isLoading = false }
        airBuildings = (try? await PowerClient.fetchAirBuildings(campus: airCampus)) ?? []
        selAirBuilding = ""; airRooms = []; selAirRoom = ""
    }

    private func loadAirRooms(building: String) async {
        airRooms = (try? await PowerClient.fetchAirRooms(campus: airCampus, building: building)) ?? []
        selAirRoom = ""
    }

    private func completeAirBind() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let (uInfo, dormId) = try await PowerClient.bindAirRoom(campus: airCampus, building: selAirBuilding, room: selAirRoom)
            app.powerState.airUser = uInfo
            app.powerState.airId = dormId
            app.savePower()
            showAirBind = false
            await refreshAirBalance()
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func refreshAirBalance() async {
        guard app.powerState.airBound else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let money = try await PowerClient.queryAirMoney(userInfo: app.powerState.airUser, dormId: app.powerState.airId)
            app.powerState.airMoney = money
            app.powerState.airAt = Int64(Date().timeIntervalSince1970 * 1000)
            if let val = Double(money) {
                PowerHistoryStore.record(series: "air", value: val)
            }
            app.savePower()
            app.showToast("当前空调电费余额 ¥\(money)")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }
}
