import SwiftUI

struct FreeClassroomView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    private static let dayOptions: [(Int, String)] = [(0, "今天"), (1, "明天"), (2, "后天")]
    private static let sectionGroups: [ClosedRange<Int>] = [1...2, 3...4, 5...6, 7...8, 9...10]
    private static let diskCacheTTLMs: Int64 = 6 * 3600 * 1000
    private static let lazyExpandLimit = 4

    @State private var campus: FreeCampus = FreeCampus.tguAll[0]
    @State private var dayplus: Int = 0
    @State private var gStart: Int = 0
    @State private var gEnd: Int = -1

    @State private var buildings: [FreeBuilding] = []
    @State private var buildingPlaceholdersCache: [String: [FreeBuilding]] = [:]
    @State private var roomCache: [String: [FreeRoom]] = [:]
    @State private var loadedBuildingKeys: Set<String> = []
    @State private var loadingBuildingKeys: Set<String> = []
    @State private var expandedKeys: Set<String> = []
    @State private var lazyExpandedCount: Int = 0
    @State private var lazyMode: Bool = true

    @State private var isLoading = false
    @State private var isRefreshing = false
    @State private var errorText = ""
    @State private var searchText = ""
    @State private var actualCampusName = ""
    @State private var showSectionSheet = false
    @State private var isReordering = false
    @State private var fetchSeq: Int = 0

    private var selectedGroupRange: ClosedRange<Int> {
        let e = gEnd < gStart ? gStart : gEnd
        return gStart...e
    }

    private var sectionsParam: String {
        selectedGroupRange.flatMap { Array(Self.sectionGroups[$0]) }.map(String.init).joined(separator: ",")
    }

    private var sectionsLabel: String {
        let r = selectedGroupRange
        let a = Self.sectionGroups[r.lowerBound].lowerBound
        let b = Self.sectionGroups[r.upperBound].upperBound
        return "\(a)-\(b)节"
    }

    private var dayLabel: String {
        Self.dayOptions.first(where: { $0.0 == dayplus })?.1 ?? "今天"
    }

    private var totalLoadedRooms: Int {
        buildings.reduce(0) { $0 + $1.rooms.count }
    }

    private var filteredBuildings: [FreeBuilding] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return buildings }
        return buildings.compactMap { b in
            if b.name.localizedCaseInsensitiveContains(q) { return b }
            let matched = b.rooms.filter { $0.classroom.localizedCaseInsensitiveContains(q) }
            if matched.isEmpty { return nil }
            var copy = b
            copy.rooms = matched
            return copy
        }
    }

    var body: some View {
        Group {
            if isReordering {
                reorderListView
            } else {
                mainScrollView
            }
        }
        .background(CDSColors.canvas(scheme).ignoresSafeArea())
        .navigationTitle("空闲教室")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !buildings.isEmpty {
                    Button(isReordering ? "完成" : "排序") {
                        HapticFeedback.light()
                        isReordering.toggle()
                    }
                }
                if !isReordering {
                    Button {
                        Task { await loadFull(force: true) }
                    } label: {
                        if isLoading || isRefreshing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(isLoading || isRefreshing)
                }
            }
        }
        .task {
            if buildings.isEmpty {
                await initialLoad()
            }
        }
        .onChange(of: app.urpVerificationVersion) { _ in
            Task { await initialLoad() }
        }
        .sheet(isPresented: $showSectionSheet) { sectionPickerSheet }
    }

    // MARK: - Main Content

    private var mainScrollView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("教务公共教学楼 · 实时空位")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                filterBar

                statusSummaryRow

                if !errorText.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(CDSColors.warning)
                        HStack(spacing: 10) {
                            Button("重试") { Task { await loadFull(force: true) } }
                                .buttonStyle(.borderedProminent)
                                .tint(CDSColors.brand)
                            if errorText.contains("失效") || errorText.contains("登录") {
                                Button("重新验证教务") {
                                    app.promptURPVerification()
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cdsCard(style: app.settings.styleMode)
                }

                if isLoading && buildings.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView("正在查询空闲教室...")
                        Text("按楼栋懒加载，点击任意教学楼即可秒开该楼空教室")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 44)
                    .cdsCard(style: app.settings.styleMode)
                } else if filteredBuildings.isEmpty && errorText.isEmpty {
                    EmptyStateCard(
                        icon: "building.2",
                        title: searchText.isEmpty ? "当前时段暂无空闲教室" : "未找到匹配的教室",
                        subtitle: searchText.isEmpty ? "可以切换其他校区、日期或节次后重试" : "清空搜索词或点击「加载全部楼栋」后再试",
                        actionTitle: "加载全校区空教室"
                    ) {
                        Task { await loadFull(force: true) }
                    }
                } else {
                    if !lazyMode {
                        TextField("搜索教学楼或教室号（如 A201）...", text: $searchText)
                            .padding(10)
                            .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    LazyVStack(spacing: 10) {
                        ForEach(filteredBuildings) { b in
                            buildingCard(b)
                        }
                    }
                }
            }
            .padding(16)
        }
        .refreshable {
            await loadFull(force: true)
        }
    }

    // MARK: - Filter Pills (Campus / Day / Section Range)

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(FreeCampus.tguAll) { c in
                        Button {
                            guard c.no != campus.no else { return }
                            HapticFeedback.light()
                            campus = c
                            Task { await onCampusChanged() }
                        } label: {
                            if c.no == campus.no {
                                Label(c.name, systemImage: "checkmark")
                            } else {
                                Text(c.name)
                            }
                        }
                    }
                } label: {
                    filterPillLabel("校区 · \(campus.name)")
                }

                Menu {
                    ForEach(Self.dayOptions, id: \.0) { opt in
                        Button {
                            guard opt.0 != dayplus else { return }
                            HapticFeedback.light()
                            dayplus = opt.0
                            Task { await onFilterChanged() }
                        } label: {
                            if opt.0 == dayplus {
                                Label(opt.1, systemImage: "checkmark")
                            } else {
                                Text(opt.1)
                            }
                        }
                    }
                } label: {
                    filterPillLabel("日期 · \(dayLabel)")
                }

                Button {
                    HapticFeedback.light()
                    showSectionSheet = true
                } label: {
                    filterPillLabel("节次 · \(sectionsLabel)")
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func filterPillLabel(_ text: String) -> some View {
        HStack(spacing: 5) {
            Text(text)
                .font(.subheadline.weight(.medium))
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(CDSColors.inkPrimary(scheme))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(CDSColors.card(scheme), in: Capsule())
        .overlay(Capsule().stroke(CDSColors.hairline(scheme), lineWidth: 0.7))
    }

    private var statusSummaryRow: some View {
        HStack(spacing: 8) {
            let cLabel = actualCampusName.isEmpty ? campus.name : actualCampusName
            if lazyMode {
                Text("\(cLabel) · \(sectionsLabel) · 点击楼栋查看空教室")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("\(cLabel) · \(sectionsLabel) · 共 \(totalLoadedRooms) 间")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if lazyMode && !buildings.isEmpty {
                Button("拉取全校区") {
                    Task { await loadFull(force: true) }
                }
                .font(.caption.weight(.semibold))
                .disabled(isLoading || isRefreshing)
            } else if isRefreshing {
                ProgressView().scaleEffect(0.75)
            }
        }
    }

    // MARK: - Building Accordion Card

    private func buildingCard(_ b: FreeBuilding) -> some View {
        let isExpanded = expandedKeys.contains(b.id)
        let isLoadingThis = loadingBuildingKeys.contains(b.id)
        let isLoadedThis = !lazyMode || loadedBuildingKeys.contains(b.id)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                HapticFeedback.light()
                Task { await toggleBuilding(b) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "building.2.fill")
                        .font(.body)
                        .foregroundStyle(IconAccent.teal.ink(scheme))
                        .frame(width: 34, height: 34)
                        .background(IconAccent.teal.wash(scheme), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                    Text(b.name)
                        .font(.headline)
                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                        .lineLimit(1)

                    Spacer()

                    if isLoadingThis {
                        ProgressView().scaleEffect(0.8)
                    } else if isLoadedThis {
                        Text("\(b.rooms.count) 间")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("点击查看")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider().padding(.vertical, 10)
                if isLoadingThis && b.rooms.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.8)
                        Text("正在读取 \(b.name) 空教室...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                } else if b.rooms.isEmpty {
                    Text("该教学楼在 \(dayLabel) \(sectionsLabel) 暂无空闲教室")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    roomsGrid(b.rooms)
                }
            }
        }
        .cdsCard(style: app.settings.styleMode)
    }

    private func roomsGrid(_ rooms: [FreeRoom]) -> some View {
        let grouped = Dictionary(grouping: rooms) { r -> String in
            let zone = r.zonePrefix == "~" ? "" : "\(r.zonePrefix)区 "
            return r.floorNumber > 0 ? "\(zone)\(r.floorNumber)层" : (zone.isEmpty ? "教室" : "\(r.zonePrefix)区")
        }
        let orderedKeys = grouped.keys.sorted { a, b in
            let fa = grouped[a]?.first
            let fb = grouped[b]?.first
            if (fa?.zonePrefix ?? "") != (fb?.zonePrefix ?? "") {
                return (fa?.zonePrefix ?? "") < (fb?.zonePrefix ?? "")
            }
            return (fa?.floorNumber ?? 0) < (fb?.floorNumber ?? 0)
        }

        return VStack(alignment: .leading, spacing: 10) {
            ForEach(orderedKeys, id: \.self) { groupTitle in
                VStack(alignment: .leading, spacing: 6) {
                    Text(groupTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                        ForEach(grouped[groupTitle] ?? []) { r in
                            VStack(spacing: 2) {
                                Text(r.classroom)
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(CDSColors.inkPrimary(scheme))
                                    .lineLimit(1)
                                if !r.seats.isEmpty {
                                    Text("\(r.seats) 座")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 4)
                            .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Reorder List View

    private var reorderListView: some View {
        List {
            Section("拖动右侧滑块调整「\(campus.name)」教学楼显示顺序") {
                ForEach(buildings) { b in
                    HStack {
                        Image(systemName: "building.2.fill")
                            .foregroundStyle(IconAccent.teal.ink(scheme))
                        Text(b.name).font(.headline)
                    }
                }
                .onMove { from, to in
                    buildings.move(fromOffsets: from, toOffset: to)
                    saveBuildingOrder()
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, .constant(.active))
    }

    // MARK: - Section Range Picker Sheet

    private var sectionPickerSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("选择连续节次（点开始组，再点结束组可多选）")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(0..<Self.sectionGroups.count, id: \.self) { idx in
                        let g = Self.sectionGroups[idx]
                        let isSel = selectedGroupRange.contains(idx)
                        Button {
                            HapticFeedback.light()
                            if gEnd >= gStart {
                                // Start fresh range
                                gStart = idx
                                gEnd = -1
                            } else if idx >= gStart {
                                gEnd = idx
                            } else {
                                gEnd = gStart
                                gStart = idx
                            }
                        } label: {
                            HStack {
                                Text("第 \(g.lowerBound)-\(g.upperBound) 节")
                                    .font(.headline)
                                Spacer()
                                if isSel {
                                    Image(systemName: "checkmark.circle.fill")
                                }
                            }
                            .padding(14)
                            .foregroundStyle(isSel ? .white : CDSColors.inkPrimary(scheme))
                            .background(isSel ? CDSColors.brand : CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()

                Button {
                    showSectionSheet = false
                    Task { await onFilterChanged() }
                } label: {
                    Text("确定查询（\(sectionsLabel)）")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(CDSColors.brand)
            }
            .padding(20)
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("选择查询节次")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showSectionSheet = false }
                }
            }
        }
        .presentationDetents([.medium])
    }

    // MARK: - Loading & Caching Logic

    private func diskCacheFileName(campusNo: String, sections: String, dayplus: Int) -> String {
        "free_classroom_\(campusNo)_\(sections.replacingOccurrences(of: ",", with: "-"))_\(dayplus).json"
    }

    private func orderFileName(campusNo: String) -> String {
        "free_classroom_order_\(campusNo).json"
    }

    private func saveBuildingOrder() {
        let keys = buildings.map(\.id)
        JSONFileStore.save(keys, fileName: orderFileName(campusNo: campus.no))
    }

    private func applySavedOrder(_ list: [FreeBuilding], campusNo: String) -> [FreeBuilding] {
        let saved = JSONFileStore.load([String].self, fileName: orderFileName(campusNo: campusNo), defaultValue: [])
        guard !saved.isEmpty else { return list }
        let idx = Dictionary(uniqueKeysWithValues: saved.enumerated().map { ($0.element, $0.offset) })
        return list.sorted { (idx[$0.id] ?? Int.max) < (idx[$1.id] ?? Int.max) }
    }

    private func initialLoad() async {
        // 1. Check 6-hour full disk cache first
        let file = diskCacheFileName(campusNo: campus.no, sections: sectionsParam, dayplus: dayplus)
        if let cached = JSONFileStore.loadOptional(FreeClassroomResult.self, fileName: file),
           (Int64(Date().timeIntervalSince1970 * 1000) - cached.fetchedAt) < Self.diskCacheTTLMs,
           !cached.buildings.isEmpty {
            buildings = applySavedOrder(cached.buildings, campusNo: campus.no)
            actualCampusName = cached.campusName
            lazyMode = false
            return
        }
        // 2. Fast lazy building list (~70ms)
        await loadBuildingPlaceholders()
    }

    private func onCampusChanged() async {
        expandedKeys = []
        loadedBuildingKeys = []
        loadingBuildingKeys = []
        lazyExpandedCount = 0
        errorText = ""
        searchText = ""
        buildings = []
        actualCampusName = ""
        await initialLoad()
    }

    private func onFilterChanged() async {
        expandedKeys = []
        loadedBuildingKeys = []
        loadingBuildingKeys = []
        lazyExpandedCount = 0
        errorText = ""
        if lazyMode {
            // Keep building placeholders, just clear rooms
            buildings = buildings.map { FreeBuilding(no: $0.no, name: $0.name, rooms: []) }
        } else {
            await loadFull(force: false)
        }
    }

    private func loadBuildingPlaceholders() async {
        guard !app.settings.account.isEmpty else {
            errorText = "请先登录天工大教务系统后再查询空闲教室"
            return
        }
        let seq = fetchSeq + 1
        fetchSeq = seq
        errorText = ""

        if let cachedList = buildingPlaceholdersCache[campus.no], !cachedList.isEmpty {
            buildings = applySavedOrder(cachedList, campusNo: campus.no)
            lazyMode = true
            actualCampusName = campus.name
            return
        }

        isLoading = true
        defer { if fetchSeq == seq { isLoading = false } }

        do {
            let list = try await app.urpClient.fetchFreeClassroomBuildings(campusNo: campus.no)
            guard fetchSeq == seq else { return }
            app.syncURPBaseURLIfNeeded(from: app.urpClient)
            if list.isEmpty {
                await loadFull(force: true)
            } else {
                buildingPlaceholdersCache[campus.no] = list
                buildings = applySavedOrder(list, campusNo: campus.no)
                lazyMode = true
                actualCampusName = campus.name
            }
        } catch URPError.needLogin {
            guard fetchSeq == seq else { return }
            errorText = "教务会话已失效，请重新验证登录"
            app.promptURPVerification()
        } catch {
            guard fetchSeq == seq else { return }
            // Fallback to full query
            await loadFull(force: true)
        }
    }

    private func toggleBuilding(_ b: FreeBuilding) async {
        if expandedKeys.contains(b.id) {
            expandedKeys.remove(b.id)
            return
        }
        expandedKeys.insert(b.id)
        guard lazyMode, !loadedBuildingKeys.contains(b.id), !loadingBuildingKeys.contains(b.id) else { return }

        let cacheKey = "\(campus.no)|\(b.no)|\(sectionsParam)|\(dayplus)"
        if let hit = roomCache[cacheKey] {
            if let i = buildings.firstIndex(where: { $0.id == b.id }) {
                buildings[i].rooms = hit
            }
            loadedBuildingKeys.insert(b.id)
            return
        }

        lazyExpandedCount += 1
        if lazyExpandedCount >= Self.lazyExpandLimit {
            await loadFull(force: true)
            return
        }

        loadingBuildingKeys.insert(b.id)
        defer { loadingBuildingKeys.remove(b.id) }

        do {
            let res = try await app.urpClient.fetchFreeClassrooms(
                campusNo: campus.no,
                campusName: campus.name,
                sections: sectionsParam,
                dayplus: dayplus,
                needSwitch: true,
                buildingNo: b.no
            )
            app.syncURPBaseURLIfNeeded(from: app.urpClient)
            let matchedRooms = res.buildings.first(where: { $0.no == b.no || $0.name == b.name })?.rooms
                ?? res.buildings.flatMap(\.rooms)
            roomCache[cacheKey] = matchedRooms
            if let i = buildings.firstIndex(where: { $0.id == b.id }) {
                buildings[i].rooms = matchedRooms
            }
            loadedBuildingKeys.insert(b.id)
            if !res.campusName.isEmpty { actualCampusName = res.campusName }
        } catch URPError.needLogin {
            expandedKeys.remove(b.id)
            errorText = "教务会话已失效，请重新验证登录"
            app.promptURPVerification()
        } catch {
            expandedKeys.remove(b.id)
            app.showToast(error.localizedDescription)
        }
    }

    private func loadFull(force: Bool) async {
        guard !app.settings.account.isEmpty else {
            errorText = "请先登录天工大教务系统后再查询空闲教室"
            return
        }
        let seq = fetchSeq + 1
        fetchSeq = seq
        errorText = ""

        let file = diskCacheFileName(campusNo: campus.no, sections: sectionsParam, dayplus: dayplus)
        if !force,
           let cached = JSONFileStore.loadOptional(FreeClassroomResult.self, fileName: file),
           (Int64(Date().timeIntervalSince1970 * 1000) - cached.fetchedAt) < Self.diskCacheTTLMs,
           !cached.buildings.isEmpty {
            buildings = applySavedOrder(cached.buildings, campusNo: campus.no)
            actualCampusName = cached.campusName
            lazyMode = false
            return
        }

        if buildings.isEmpty { isLoading = true } else { isRefreshing = true }
        defer {
            if fetchSeq == seq {
                isLoading = false
                isRefreshing = false
            }
        }

        do {
            let res = try await app.urpClient.fetchFreeClassrooms(
                campusNo: campus.no,
                campusName: campus.name,
                sections: sectionsParam,
                dayplus: dayplus,
                needSwitch: true,
                buildingNo: ""
            )
            guard fetchSeq == seq else { return }
            app.syncURPBaseURLIfNeeded(from: app.urpClient)
            let ordered = applySavedOrder(res.buildings, campusNo: campus.no)
            buildings = ordered
            actualCampusName = res.campusName
            lazyMode = false
            loadedBuildingKeys = Set(ordered.map(\.id))
            JSONFileStore.save(res, fileName: file)
        } catch URPError.needLogin {
            guard fetchSeq == seq else { return }
            errorText = "教务会话已失效，请重新验证登录"
            app.promptURPVerification()
        } catch {
            guard fetchSeq == seq else { return }
            errorText = error.localizedDescription
        }
    }
}
