import SwiftUI

struct SeatView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    @State private var tab = 0 // 0=选座预约, 1=我的预约
    @State private var dayOffset = 0 // 0=今天, 1=明天
    @State private var rooms: [SeatRoom] = []
    @State private var selectedRoom: SeatRoom? = nil
    @State private var slots: [SeatSlot] = []
    @State private var seatNums: [String] = []
    @State private var usedSeats: Set<String>?
    @State private var availability: SeatDayAvailability?
    @State private var detailRequest = UUID()
    @State private var seatDetails: SeatDetails?
    @State private var startSlotIdx: Int = 0
    @State private var endSlotIdx: Int = 1
    @State private var selectedSeat: String = ""
    @State private var myReserves: [SeatReserveRecord] = []
    @State private var isLoading = false
    @State private var showConfigSheet = false

    // QR Sign-in
    @State private var scanTargetReserve: SeatReserveRecord? = nil
    @State private var scanSignType: Int = 1
    @State private var signInWebItem: WebURLItem? = nil

    private struct SeatDetails: Identifiable {
        let id: String
        let room: String
        let day: String
        let windows: [SeatSlot]?
    }

    private var targetDayISO: String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = DateFormatters.isoDay.timeZone
        let dt = calendar.date(byAdding: .day, value: dayOffset, to: Date()) ?? Date()
        return DateFormatters.isoDay.string(from: dt)
    }

    private var sortedRooms: [SeatRoom] {
        let favs = Set(app.chaoxingData.favoriteRoomIds)
        return rooms.sorted { a, b in
            let fa = favs.contains(a.id), fb = favs.contains(b.id)
            if fa != fb { return fa }
            return a.name < b.name
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("模式", selection: $tab) {
                Text("选座预约").tag(0)
                Text("我的预约 (\(myReserves.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if !app.chaoxingData.loggedIn {
                EmptyStateCard(
                    icon: "person.badge.key",
                    title: "请先登录学习通",
                    subtitle: "座位预约复用学习通登录会话，请先登录学习通账号",
                    actionTitle: "去登录学习通"
                ) {
                    app.pushRoute(.chaoxing)
                }
                .padding()
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 12) {
                        if tab == 0 {
                            bookingSection
                        } else {
                            myReservesSection
                        }
                    }
                    .padding(16)
                }
                .refreshable {
                    if tab == 0 { await loadRooms() } else { await loadMyReserves() }
                }
            }
        }
        .background(CDSColors.canvas(scheme).ignoresSafeArea())
        .navigationTitle("座位预约")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showConfigSheet = true } label: { Image(systemName: "gearshape") }
                Button {
                    Task {
                        if tab == 0 { await loadRooms() } else { await loadMyReserves() }
                    }
                } label: {
                    if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                }
            }
        }
        .task {
            if app.chaoxingData.loggedIn {
                await loadRooms()
                await loadMyReserves()
            }
        }
        .sheet(item: $scanTargetReserve) { rec in
            QRScannerSheet(title: scanSignType == 1 ? "扫描桌上座位码签到" : "扫描桌上座位码回座") { code in
                if let url = SeatClient.buildSignInURL(scannedRaw: code, reserve: rec, signType: scanSignType) {
                    signInWebItem = WebURLItem(
                        title: scanSignType == 1 ? "座位签到" : "扫回座位",
                        url: url,
                        cookies: ChaoxingClient.shared.jar.allHTTPCookies()
                    )
                } else {
                    app.showToast("未识别到有效的学习通座位签到码")
                }
            }
        }
        .sheet(item: $signInWebItem) { item in
            CookieWebViewSheet(title: item.title, url: item.url, cookies: item.cookies)
        }
        .sheet(item: $seatDetails) { details in
            NavigationStack {
                List {
                    Section {
                        if let windows = details.windows {
                            if windows.isEmpty {
                                Text("当天暂无可用时段").foregroundStyle(.secondary)
                            }
                            ForEach(windows) { window in
                                Label("\(window.startTime) – \(window.endTime)", systemImage: "clock")
                                    .monospacedDigit()
                            }
                        } else {
                            Text("暂时无法确认可用时间，请刷新场馆后重试。")
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("\(details.day) · 可用时间")
                    } footer: {
                        Text(details.room)
                    }
                }
                .navigationTitle("\(details.id) 号座")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { seatDetails = nil }
                    }
                }
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showConfigSheet) {
            NavigationStack {
                Form {
                    Section("学校图书馆座位引擎参数（超星学习通）") {
                        TextField("deptIdEnc / fidEnc", text: $app.chaoxingData.seatConfig.deptIdEnc)
                        TextField("seatId", text: $app.chaoxingData.seatConfig.seatId)
                        TextField("seatIdEnc", text: $app.chaoxingData.seatConfig.seatIdEnc)
                    }
                    Section {
                        Text("提示：如果本校图书馆使用不同的超星座位应用 ID，可在此修改并保存。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .navigationTitle("场馆参数配置")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { showConfigSheet = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            app.saveChaoxing()
                            showConfigSheet = false
                            Task { await loadRooms() }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Booking Section

    private var bookingSection: some View {
        VStack(spacing: 12) {
            HStack {
                Picker("日期", selection: $dayOffset) {
                    Text("今天").tag(0)
                    Text("明天").tag(1)
                }
                .pickerStyle(.segmented)
                .onChange(of: dayOffset) { _ in
                    clearRoomDetail()
                    Task { await loadRooms() }
                }
                Text(targetDayISO).font(.caption).foregroundStyle(.secondary)
            }

            if rooms.isEmpty {
                EmptyStateCard(icon: "building.2", title: "未加载到场馆", subtitle: "点击右上角刷新或检查场馆参数")
            } else {
                // Rooms horizontal selector
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sortedRooms) { r in
                            let sel = selectedRoom?.id == r.id
                            let fav = app.chaoxingData.favoriteRoomIds.contains(r.id)
                            HStack(spacing: 4) {
                                Button {
                                    selectedRoom = r
                                    clearRoomDetail()
                                    Task { await loadRoomDetail(r) }
                                } label: {
                                    Text(r.name).font(.caption.weight(sel ? .bold : .medium))
                                }
                                .buttonStyle(.plain)
                                Button {
                                    if fav { app.chaoxingData.favoriteRoomIds.removeAll { $0 == r.id } }
                                    else { app.chaoxingData.favoriteRoomIds.append(r.id) }
                                    app.saveChaoxing()
                                } label: {
                                    Image(systemName: fav ? "star.fill" : "star")
                                        .font(.caption2)
                                        .foregroundStyle(fav ? CDSColors.warning : (sel ? .white.opacity(0.8) : .secondary))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .foregroundStyle(sel ? .white : CDSColors.inkPrimary(scheme))
                            .background(sel ? CDSColors.brand : CDSColors.card(scheme), in: Capsule())
                        }
                    }
                }

                if let room = selectedRoom {
                    // Time slot range selector
                    if !slots.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("选择预约时段（\(room.startTime)-\(room.endTime)）").font(.subheadline.weight(.semibold))
                            HStack {
                                Picker("开始", selection: $startSlotIdx) {
                                    ForEach(0..<slots.count, id: \.self) { i in Text(slots[i].startTime).tag(i) }
                                }
                                .onChange(of: startSlotIdx) { s in
                                    if endSlotIdx < s { endSlotIdx = s }
                                    Task { await refreshUsedSeats(room) }
                                }
                                Text("至")
                                Picker("结束", selection: $endSlotIdx) {
                                    ForEach(startSlotIdx..<slots.count, id: \.self) { i in Text(slots[i].endTime).tag(i) }
                                }
                                .onChange(of: endSlotIdx) { _ in Task { await refreshUsedSeats(room) } }
                            }
                        }
                        .cdsCard(style: app.settings.styleMode)
                    }

                    // Seat Grid
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("座位图 · \(seatNums.count) 座")
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            if !selectedSeat.isEmpty {
                                PillBadge(text: "已选 \(selectedSeat)", color: CDSColors.brand)
                            }
                        }
                        if let usedSeats {
                            Text("所选时段已占用 \(usedSeats.count) 座 · 点座位查看全天时段")
                                .font(.caption).foregroundStyle(.secondary)
                        } else if !seatNums.isEmpty {
                            Text("点座位查看全天时段")
                                .font(.caption).foregroundStyle(.secondary)
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6)], spacing: 6) {
                            ForEach(seatNums, id: \.self) { num in
                                let occupied = usedSeats?.contains(num) == true
                                let sel = selectedSeat == num
                                Button {
                                    selectedSeat = num
                                    seatDetails = SeatDetails(
                                        id: num, room: room.name, day: targetDayISO,
                                        windows: availability?.availableWindows(
                                            seatNum: num, nowMs: Int64(Date().timeIntervalSince1970 * 1000)
                                        )
                                    )
                                } label: {
                                    Text(num)
                                        .font(.caption2.monospacedDigit().weight(sel ? .bold : .medium))
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .foregroundStyle(occupied ? .secondary : (sel ? .white : CDSColors.inkPrimary(scheme)))
                                        .background(
                                            occupied ? Color.secondary.opacity(0.18) : (sel ? CDSColors.brand : CDSColors.canvas(scheme)),
                                            in: RoundedRectangle(cornerRadius: 7)
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(num) 号座")
                                .accessibilityHint("查看当天可用时间")
                            }
                        }
                    }
                    .cdsCard(style: app.settings.styleMode)

                    if !selectedSeat.isEmpty, usedSeats?.contains(selectedSeat) == false,
                       startSlotIdx < slots.count, endSlotIdx < slots.count {
                        let st = slots[startSlotIdx].startTime
                        let et = slots[endSlotIdx].endTime
                        Button {
                            Task { await submitReserve(room: room, start: st, end: et) }
                        } label: {
                            Text(isLoading ? "提交预约中..." : "立即预约 \(selectedSeat) 号座（\(st)-\(et)）")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(CDSColors.brand)
                        .disabled(isLoading)
                    }
                }
            }
        }
    }

    // MARK: - My Reservations

    private var myReservesSection: some View {
        LazyVStack(spacing: 10) {
            if myReserves.isEmpty {
                EmptyStateCard(icon: "calendar.badge.exclamationmark", title: "暂无座位预约记录", subtitle: "在「选座预约」页预约成功后将在此管理签到、暂离与退座")
            } else {
                ForEach(myReserves) { rec in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            PillBadge(
                                text: rec.statusLabel,
                                color: rec.isViolation ? CDSColors.danger : (rec.isActive ? CDSColors.success : CDSColors.brand)
                            )
                            Text("\(rec.roomName) · \(rec.seatNum) 号座").font(.subheadline.weight(.semibold))
                            Spacer()
                        }
                        let st = DateFormatters.cnDateTime.string(from: Date(timeIntervalSince1970: Double(rec.startTimeMs) / 1000))
                        let et = DateFormatters.cnDateTime.string(from: Date(timeIntervalSince1970: Double(rec.endTimeMs) / 1000))
                        Text("\(st) ~ \(et)").font(.caption).foregroundStyle(.secondary)

                        HStack(spacing: 8) {
                            if rec.canSignIn {
                                Button("扫码签到") {
                                    scanSignType = 1
                                    scanTargetReserve = rec
                                }
                                .buttonStyle(.borderedProminent).tint(CDSColors.brand).font(.caption)

                                Button("取消预约", role: .destructive) {
                                    Task { await runReserveAction("cancel", id: rec.id) }
                                }
                                .buttonStyle(.bordered).font(.caption)
                            }
                            if rec.isActive {
                                Button("暂离") {
                                    Task { await runReserveAction("signlongback", id: rec.id) }
                                }
                                .buttonStyle(.bordered).font(.caption)

                                Button("退座", role: .destructive) {
                                    Task { await runReserveAction("signlongout", id: rec.id) }
                                }
                                .buttonStyle(.bordered).font(.caption)
                            }
                            if rec.canReturn {
                                Button("扫回座位") {
                                    scanSignType = 2
                                    scanTargetReserve = rec
                                }
                                .buttonStyle(.borderedProminent).tint(CDSColors.success).font(.caption)

                                Button("退座", role: .destructive) {
                                    Task { await runReserveAction("signlongout", id: rec.id) }
                                }
                                .buttonStyle(.bordered).font(.caption)
                            }
                        }
                    }
                    .cdsCard(style: app.settings.styleMode, padding: 12)
                }
            }
        }
    }

    // MARK: - Actions

    private func loadRooms() async {
        let day = targetDayISO
        isLoading = true
        defer { isLoading = false }
        do {
            let fetched = try await SeatClient.shared.fetchRooms(day: day, config: app.chaoxingData.seatConfig)
            guard day == targetDayISO else { return }
            rooms = fetched
            selectedRoom = fetched.first { $0.id == selectedRoom?.id } ?? sortedRooms.first
            clearRoomDetail()
            if let selectedRoom {
                await loadRoomDetail(selectedRoom)
            }
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func loadRoomDetail(_ room: SeatRoom) async {
        let day = targetDayISO
        let request = UUID()
        detailRequest = request
        isLoading = true
        defer { if detailRequest == request { isLoading = false } }
        do {
            let res = try await SeatClient.shared.fetchRoomSlotsAndSeats(roomId: room.id, day: day, config: app.chaoxingData.seatConfig)
            guard detailRequest == request, day == targetDayISO, selectedRoom?.id == room.id else { return }
            availability = res.availability
            slots = res.availability.slots
            seatNums = res.seatNums
            startSlotIdx = 0
            endSlotIdx = min(max(0, slots.count - 1), 3)
            await refreshUsedSeats(room)
        } catch {
            if detailRequest == request, !Task.isCancelled { app.showToast(error.localizedDescription) }
        }
    }

    private func clearRoomDetail() {
        detailRequest = UUID()
        slots = []
        seatNums = []
        usedSeats = nil
        availability = nil
        selectedSeat = ""
    }

    private func refreshUsedSeats(_ room: SeatRoom) async {
        guard startSlotIdx < slots.count, endSlotIdx < slots.count else { return }
        let day = targetDayISO
        let request = detailRequest
        let start = startSlotIdx
        let end = endSlotIdx
        let startTime = slots[start].startTime
        let endTime = slots[end].endTime
        usedSeats = availability?.occupiedSeats(start: startTime, end: endTime)
        let occupied = await SeatClient.shared.fetchUsedSeats(
            roomId: room.id,
            day: day,
            startTime: startTime,
            endTime: endTime,
            config: app.chaoxingData.seatConfig
        )
        guard detailRequest == request, day == targetDayISO, selectedRoom?.id == room.id,
              start == startSlotIdx, end == endSlotIdx else { return }
        if let occupied { usedSeats = occupied }
    }

    private func submitReserve(room: SeatRoom, start: String, end: String) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let msg = try await SeatClient.shared.submitReservation(
                roomId: room.id, day: targetDayISO, startTime: start, endTime: end, seatNum: selectedSeat, config: app.chaoxingData.seatConfig
            )
            app.showToast(msg)
            await loadMyReserves()
            tab = 1
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func loadMyReserves() async {
        myReserves = (try? await SeatClient.shared.fetchMyReservations(config: app.chaoxingData.seatConfig)) ?? []
    }

    private func runReserveAction(_ action: String, id: String) async {
        do {
            let msg = try await SeatClient.shared.performAction(action, reserveId: id)
            app.showToast(msg)
            await loadMyReserves()
        } catch {
            app.showToast(error.localizedDescription)
        }
    }
}
