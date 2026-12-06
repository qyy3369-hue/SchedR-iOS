import SwiftUI
import UIKit

private enum LiveMiniBarState {
    case inProgress(slot: ScheduleSlot, remainMin: Int, progress: Double, timeRange: String)
    case upcoming(slot: ScheduleSlot, waitMin: Int, timeRange: String)

    var slot: ScheduleSlot {
        switch self {
        case .inProgress(let s, _, _, _): return s
        case .upcoming(let s, _, _): return s
        }
    }

    var isLive: Bool {
        if case .inProgress = self { return true }
        return false
    }
}

struct MainTabView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme
    @Namespace private var tabNamespace

    @State private var now: Date = Date()
    @State private var miniBarSelectedCourse: CourseBlock? = nil
    @State private var dismissedSlotId: String? = nil
    @State private var isKeyboardVisible: Bool = false

    private let timer = Timer.publish(every: 30, on: .main, in: .common).autoconnect()
    private let keyboardWillShow = NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)
    private let keyboardWillHide = NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)

    private var visibleTabs: [TabItemID] {
        let v = app.settings.bottomBar.visible
        return v.count >= 2 ? v : TabItemID.allCases
    }

    private var todayWeek: Int {
        let t = app.currentTerm
        let start = app.settings.effectiveTermStart(xnm: t.xnm, term: t.term)
        return max(1, TermCalculator.weekOf(termStart: start, date: now))
    }

    private var liveMiniBarState: LiveMiniBarState? {
        let wd = TermCalculator.isoWeekday(now)
        let activeSlots = EffectiveCourses.forWeek(
            schedule: app.schedule,
            settings: app.settings,
            adjustments: app.adjustments,
            week: todayWeek
        )
        .filter { $0.course.dayOfWeek == wd && !$0.movedAway && !$0.suspended }
        .sorted { $0.course.startPeriod < $1.course.startPeriod }

        guard !activeSlots.isEmpty else { return nil }

        let periodMap = Dictionary(uniqueKeysWithValues: app.settings.resolvedPeriodTimes().map { ($0.period, $0) })
        let comps = Calendar.current.dateComponents([.hour, .minute], from: now)
        let nowMin = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)

        for slot in activeSlots {
            guard let sp = periodMap[slot.course.startPeriod],
                  let ep = periodMap[slot.course.endPeriod] else { continue }
            if nowMin >= sp.startMinutes && nowMin < ep.endMinutes {
                let remain = max(1, ep.endMinutes - nowMin)
                let progress = Double(nowMin - sp.startMinutes) / Double(max(1, ep.endMinutes - sp.startMinutes))
                return .inProgress(
                    slot: slot,
                    remainMin: remain,
                    progress: min(1.0, max(0.0, progress)),
                    timeRange: "\(sp.startText)-\(ep.endText)"
                )
            }
        }

        for slot in activeSlots {
            guard let sp = periodMap[slot.course.startPeriod],
                  let ep = periodMap[slot.course.endPeriod] else { continue }
            if sp.startMinutes > nowMin {
                let wait = max(1, sp.startMinutes - nowMin)
                return .upcoming(
                    slot: slot,
                    waitMin: wait,
                    timeRange: "\(sp.startText)-\(ep.endText)"
                )
            }
        }

        return nil
    }

    private var shouldShowMiniBar: Bool {
        guard let state = liveMiniBarState else { return false }
        return dismissedSlotId != state.slot.id
    }

    var body: some View {
        ZStack {
            CDSColors.canvas(scheme).ignoresSafeArea()

            // Active Tab Content with dynamic SwiftUI safeAreaInset floating chrome
            Group {
                switch app.selectedTab {
                case .schedule:
                    AgendaView()
                case .course:
                    ScheduleView()
                case .ujing:
                    UJingView()
                case .study:
                    StudyView()
                case .profile:
                    ProfileView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isKeyboardVisible {
                    VStack(spacing: 8) {
                        if let state = liveMiniBarState, dismissedSlotId != state.slot.id {
                            nowPlayingMiniBar(state: state)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        } else {
                            quickToolsGrabber
                        }

                        floatingLiquidGlassTabBar
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 6)
                    .animation(
                        app.settings.reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84),
                        value: shouldShowMiniBar
                    )
                }
            }
        }
        .tint(CDSColors.brandForeground(scheme))
        .onReceive(timer) { now = $0 }
        .onReceive(keyboardWillShow) { _ in
            isKeyboardVisible = true
        }
        .onReceive(keyboardWillHide) { _ in
            isKeyboardVisible = false
        }
        .sheet(item: $miniBarSelectedCourse) { course in
            CourseDetailSheet(course: course, week: todayWeek)
        }
        .sheet(isPresented: $app.showToolsSheet) {
            QuickToolsDrawerSheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $app.activeOverlay) { overlay in
            switch overlay {
            case .power:
                PowerView()
            case .seat:
                SeatView()
            case .friends(let fid):
                FriendsView(initialFriendId: fid)
            case .chaoxing:
                ChaoxingHubView()
            case .homework:
                HomeworkListScreen()
            }
        }
        .alert("发现新版本 \(app.pendingUpdate?.version ?? "")", isPresented: Binding(
            get: { app.pendingUpdate != nil },
            set: { if !$0 { app.pendingUpdate = nil } }
        )) {
            Button("前往下载 IPA") {
                if let urlStr = app.pendingUpdate?.downloadUrl, let url = URL(string: urlStr) {
                    UIApplication.shared.open(url)
                }
                app.pendingUpdate = nil
            }
            Button("跳过此版本", role: .cancel) {
                if let v = app.pendingUpdate?.version {
                    app.settings.skippedUpdateVersion = v
                    app.saveSettings()
                }
                app.pendingUpdate = nil
            }
        } message: {
            Text(app.pendingUpdate?.notes.isEmpty == false ? app.pendingUpdate!.notes : "有新的 SchedR iOS 构建可供 SideStore 更新安装。")
        }
    }

    // MARK: - Quick Tools Subtle Grabber (when Mini-Bar is hidden)

    private var quickToolsGrabber: some View {
        Button {
            HapticFeedback.light()
            app.showToolsSheet = true
        } label: {
            Capsule()
                .fill(CDSColors.inkSecondary(scheme).opacity(0.38))
                .frame(width: 42, height: 4.5)
                .frame(minWidth: 96, minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开快捷工具抽屉")
        .gesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    if value.translation.height < -16 {
                        HapticFeedback.light()
                        app.showToolsSheet = true
                    }
                }
        )
    }

    // MARK: - Apple Music "Now Playing" Live Class Mini-Bar

    private func nowPlayingMiniBar(state: LiveMiniBarState) -> some View {
        let course = state.slot.course
        let subtitle: String = {
            switch state {
            case .inProgress(_, let remain, _, _):
                let placeText = course.place.isEmpty ? "正在上课" : course.place
                return "\(placeText) · 还剩 \(remain) 分钟"
            case .upcoming(_, let wait, let timeRange):
                let waitStr = wait >= 60 ? "\(wait / 60)小时\(wait % 60)分后" : "\(wait) 分钟后"
                let placeText = course.place.isEmpty ? timeRange : course.place
                return "\(waitStr) · \(placeText)"
            }
        }()

        let progressValue: Double? = {
            if case .inProgress(_, _, let p, _) = state { return p }
            return nil
        }()

        return HStack(spacing: 11) {
            Button {
                HapticFeedback.light()
                miniBarSelectedCourse = course
            } label: {
                HStack(spacing: 11) {
                    ZStack(alignment: .bottomTrailing) {
                        CourseArtworkTile(
                            name: course.name,
                            size: 38,
                            cornerRadius: 10,
                            icon: state.isLive ? "waveform" : "clock.fill"
                        )
                        if state.isLive {
                            Circle()
                                .fill(CDSColors.brand)
                                .frame(width: 9, height: 9)
                                .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                                .offset(x: 2, y: 2)
                        }
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(course.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(CDSColors.inkPrimary(scheme))
                                .lineLimit(1)
                            if state.isLive {
                                Text("LIVE")
                                    .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(CDSColors.brandGradient, in: Capsule())
                            }
                        }
                        Text(subtitle)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(CDSColors.inkSecondary(scheme))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 0) {
                Button {
                    HapticFeedback.light()
                    app.showToolsSheet = true
                } label: {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CDSColors.brandForeground(scheme))
                        .frame(width: 30, height: 30)
                        .background(CDSColors.brandSoft(scheme), in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ScalePressButtonStyle(scale: 0.92))
                .accessibilityLabel("快捷工具")

                Button {
                    HapticFeedback.light()
                    dismissedSlotId = state.slot.id
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(CDSColors.inkSecondary(scheme))
                        .frame(width: 24, height: 24)
                        .background(CDSColors.elevatedSurface(scheme).opacity(0.85), in: Circle())
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ScalePressButtonStyle(scale: 0.9))
                .accessibilityLabel("关闭迷你栏")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .bottom) {
            if let p = progressValue {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(CDSColors.hairline(scheme))
                        Capsule()
                            .fill(CDSColors.brandGradient)
                            .frame(width: max(8, geo.size.width * CGFloat(p)))
                    }
                }
                .frame(height: 2.5)
                .padding(.horizontal, 16)
                .padding(.bottom, 1.5)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(CDSColors.specularStroke(scheme), lineWidth: 0.65)
        )
        .shadow(
            color: Color.black.opacity(scheme == .dark ? 0.50 : 0.12),
            radius: 14,
            y: 6
        )
        .gesture(
            DragGesture(minimumDistance: 14)
                .onEnded { value in
                    if value.translation.height < -20 {
                        HapticFeedback.light()
                        app.showToolsSheet = true
                    }
                }
        )
    }

    // MARK: - Apple Music Floating Liquid Glass Tab Bar

    private var floatingLiquidGlassTabBar: some View {
        HStack(spacing: 4) {
            ForEach(visibleTabs) { tab in
                let active = (app.selectedTab == tab)
                Button {
                    if app.selectedTab != tab {
                        HapticFeedback.selection()
                    } else {
                        HapticFeedback.light()
                    }
                    if app.settings.reduceMotion {
                        app.selectedTab = tab
                    } else {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.80)) {
                            app.selectedTab = tab
                        }
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 18, weight: active ? .semibold : .medium))
                            .scaleEffect(active ? 1.07 : 1.0)
                        Text(tab.label)
                            .font(.system(size: 10, weight: active ? .bold : .medium))
                    }
                    .foregroundStyle(active ? CDSColors.brandForeground(scheme) : CDSColors.inkSecondary(scheme))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if active {
                            Capsule()
                                .fill(CDSColors.brandSoft(scheme))
                                .matchedGeometryEffect(id: "am_active_tab", in: tabNamespace)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule().stroke(CDSColors.specularStroke(scheme), lineWidth: 0.7)
        )
        .shadow(
            color: Color.black.opacity(scheme == .dark ? 0.55 : 0.13),
            radius: 18,
            y: 8
        )
        .gesture(
            DragGesture(minimumDistance: 16)
                .onEnded { value in
                    if value.translation.height < -24 {
                        HapticFeedback.light()
                        app.showToolsSheet = true
                    }
                }
        )
    }
}

// MARK: - Quick Tools Drawer Sheet

private struct QuickToolsDrawerSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme

    private let cols = [GridItem(.adaptive(minimum: 78), spacing: 14)]

    private func toolTint(for item: QuickAppID) -> [Color] {
        switch item {
        case .timetable: return [Color(red: 0.98, green: 0.14, blue: 0.24), Color(red: 1.0, green: 0.34, blue: 0.45)]
        case .grades, .exams: return [Color(red: 0.25, green: 0.45, blue: 0.98), Color(red: 0.44, green: 0.35, blue: 0.94)]
        case .cet, .kaoyan: return [Color(red: 0.58, green: 0.25, blue: 0.92), Color(red: 0.85, green: 0.24, blue: 0.62)]
        case .ujing: return [Color(red: 0.06, green: 0.62, blue: 0.92), Color(red: 0.14, green: 0.76, blue: 0.78)]
        case .power: return [Color(red: 1.0, green: 0.58, blue: 0.0), Color(red: 0.96, green: 0.36, blue: 0.12)]
        case .seat: return [Color(red: 0.15, green: 0.72, blue: 0.42), Color(red: 0.08, green: 0.60, blue: 0.56)]
        case .friends: return [Color(red: 0.95, green: 0.22, blue: 0.48), Color(red: 1.0, green: 0.44, blue: 0.28)]
        case .notices, .homework: return [Color(red: 0.92, green: 0.18, blue: 0.30), Color(red: 0.72, green: 0.16, blue: 0.58)]
        default: return [CDSColors.brand, CDSColors.brandAccent]
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("常用工具")
                        .font(.title3.bold())
                        .foregroundStyle(CDSColors.inkPrimary(scheme))

                    LazyVGrid(columns: cols, spacing: 16) {
                        ForEach(app.settings.sheetTools, id: \.self) { rawId in
                            if let item = QuickAppID(rawValue: rawId) {
                                Button {
                                    HapticFeedback.light()
                                    app.triggerQuickApp(rawId)
                                } label: {
                                    VStack(spacing: 8) {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                                .fill(
                                                    LinearGradient(
                                                        colors: toolTint(for: item),
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                )
                                            Image(systemName: item.systemImage)
                                                .font(.system(size: 20, weight: .semibold))
                                                .foregroundStyle(.white)
                                        }
                                        .frame(width: 52, height: 52)
                                        .shadow(color: (toolTint(for: item).first ?? CDSColors.brand).opacity(0.28), radius: 8, y: 4)

                                        Text(item.label)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(CDSColors.inkPrimary(scheme))
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(ScalePressButtonStyle())
                            }
                        }
                    }

                    Divider()

                    Text("快递取件快捷入口")
                        .font(.title3.bold())
                        .foregroundStyle(CDSColors.inkPrimary(scheme))

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(PickupLauncher.all) { target in
                            Button {
                                HapticFeedback.light()
                                app.showToolsSheet = false
                                PickupLauncher.open(id: target.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Text(target.badge)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 30, height: 30)
                                        .background(CDSColors.brandGradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    Text(target.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(CDSColors.inkPrimary(scheme))
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(CDSColors.inkSecondary(scheme))
                                }
                                .padding(12)
                                .background(CDSColors.card(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(CDSColors.hairline(scheme), lineWidth: 0.5)
                                )
                            }
                            .buttonStyle(ScalePressButtonStyle())
                        }
                    }
                }
                .padding(20)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("快捷工具抽屉")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { app.showToolsSheet = false }
                }
            }
        }
    }
}
