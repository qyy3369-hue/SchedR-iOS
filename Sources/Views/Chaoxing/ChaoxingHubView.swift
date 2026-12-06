import SwiftUI

struct ChaoxingHubView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    @State private var phone = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var filterCat: NoticeCategory? = nil
    @State private var showHomework = false
    @State private var showSeat = false
    @State private var webItem: WebURLItem? = nil

    private var filteredNotices: [ChaoxingNotice] {
        app.chaoxingData.notices.filter { n in
            filterCat == nil || n.category == filterCat
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if !app.chaoxingData.loggedIn {
                        loginCard
                    } else {
                        loggedInHeader
                        categoryFilterBar
                        noticesList
                    }
                }
                .padding(16)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("学习通")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if app.chaoxingData.loggedIn {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button { Task { await syncNoticesAndCourses() } } label: {
                            if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                        }
                        Menu {
                            Button("退出学习通账号", role: .destructive) {
                                ChaoxingClient.shared.jar.clear()
                                KeychainStore.delete(forKey: "chaoxing_password")
                                app.chaoxingData.loggedIn = false
                                app.saveChaoxing()
                            }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
            }
            .onAppear {
                if phone.isEmpty { phone = app.chaoxingData.phone }
                if password.isEmpty { password = KeychainStore.load(forKey: "chaoxing_password") }
            }
            .sheet(isPresented: $showHomework) { HomeworkListScreen() }
            .sheet(isPresented: $showSeat) { SeatView() }
            .sheet(item: $webItem) { item in
                CookieWebViewSheet(title: item.title, url: item.url, cookies: item.cookies)
            }
        }
    }

    private var loginCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("登录超星学习通").font(.headline)
            Text("采用官方 AES-128-CBC 加密登录，Cookie 与密码加密保存在本机 Keychain，用于同步通知、作业作答与图书馆座位预约。")
                .font(.caption).foregroundStyle(.secondary)
            TextField("学习通手机号", text: $phone)
                .keyboardType(.phonePad)
                .padding(12)
                .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 10))
            SecureField("学习通密码", text: $password)
                .padding(12)
                .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 10))
            Button {
                Task { await performLogin() }
            } label: {
                Text(isLoading ? "登录并同步中..." : "加密登录学习通")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(CDSColors.brand)
            .disabled(isLoading || phone.isEmpty || password.isEmpty)
        }
        .cdsCard(style: app.settings.styleMode)
    }

    private var loggedInHeader: some View {
        HStack(spacing: 10) {
            Button { showHomework = true } label: {
                VStack(spacing: 6) {
                    Image(systemName: "pencil.and.list.clipboard").font(.title3).foregroundStyle(CDSColors.brandForeground(scheme))
                    Text("原生作业作答").font(.caption.weight(.semibold))
                    Text("\(app.chaoxingData.homeworks.filter(\.isPending).count) 项待交").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .cdsCard(style: app.settings.styleMode, padding: 12)
            }
            .buttonStyle(.plain)

            Button { showSeat = true } label: {
                VStack(spacing: 6) {
                    Image(systemName: "chair.lounge.fill").font(.title3).foregroundStyle(CDSColors.success)
                    Text("图书馆座位预约").font(.caption.weight(.semibold))
                    Text("预约 / 扫码签到").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .cdsCard(style: app.settings.styleMode, padding: 12)
            }
            .buttonStyle(.plain)
        }
    }

    private var categoryFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "全部 (\(app.chaoxingData.notices.count))", cat: nil)
                ForEach(NoticeCategory.allCases, id: \.self) { cat in
                    let cnt = app.chaoxingData.notices.filter { $0.category == cat }.count
                    filterChip(title: "\(cat.label) (\(cnt))", cat: cat)
                }
            }
        }
    }

    private func filterChip(title: String, cat: NoticeCategory?) -> some View {
        let sel = (filterCat == cat)
        return Button {
            filterCat = cat
        } label: {
            Text(title)
                .font(.caption.weight(sel ? .bold : .medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(sel ? .white : CDSColors.inkPrimary(scheme))
                .background(sel ? CDSColors.brand : CDSColors.card(scheme), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var noticesList: some View {
        LazyVStack(spacing: 10) {
            if filteredNotices.isEmpty {
                EmptyStateCard(icon: "bell.slash", title: "暂无该类通知", subtitle: "点击右上角刷新同步最新学习通通知")
            } else {
                ForEach(filteredNotices) { n in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            PillBadge(
                                text: n.category.label,
                                color: n.category == .signin ? CDSColors.danger : (n.category == .homework ? CDSColors.warning : CDSColors.brand)
                            )
                            if n.unread { PillBadge(text: "未读", color: CDSColors.danger) }
                            Spacer()
                            Text(n.timeText).font(.caption2).foregroundStyle(.secondary)
                        }
                        if !n.title.isEmpty {
                            Text(n.title).font(.subheadline.weight(.semibold))
                        }
                        if !n.content.isEmpty {
                            Text(n.content).font(.caption).foregroundStyle(.secondary).lineLimit(5)
                        }
                        HStack {
                            if !n.sender.isEmpty {
                                Text("发送者：\(n.sender)").font(.caption2).foregroundStyle(.tertiary)
                            }
                            Spacer()
                            if !n.attachmentUrl.isEmpty, let u = URL(string: n.attachmentUrl) {
                                Button("打开附件") {
                                    webItem = WebURLItem(title: n.attachmentTitle.isEmpty ? "学习通详情" : n.attachmentTitle, url: u, cookies: ChaoxingClient.shared.jar.allHTTPCookies())
                                }
                                .font(.caption.weight(.semibold))
                            }
                        }
                    }
                    .cdsCard(style: app.settings.styleMode, padding: 12)
                }
            }
        }
    }

    private func performLogin() async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await ChaoxingClient.shared.login(phone: phone, password: password)
            app.chaoxingData.phone = phone
            app.chaoxingData.loggedIn = true
            KeychainStore.save(password, forKey: "chaoxing_password")
            app.saveChaoxing()
            await syncNoticesAndCourses()
        } catch {
            app.showToast(error.localizedDescription)
        }
    }

    private func syncNoticesAndCourses() async {
        isLoading = true
        defer { isLoading = false }
        do {
            do {
                let notices = try await ChaoxingClient.shared.fetchNotices(pages: 2)
                let courses = try await ChaoxingClient.shared.fetchCourses()
                app.chaoxingData.notices = notices
                app.chaoxingData.courses = courses
                app.chaoxingData.lastNoticeSyncAt = Int64(Date().timeIntervalSince1970 * 1000)
                app.saveChaoxing()
                app.showToast("已同步 \(notices.count) 条通知与 \(courses.count) 门课程")
            } catch ChaoxingError.sessionExpired {
                let pwd = KeychainStore.load(forKey: "chaoxing_password")
                guard !app.chaoxingData.phone.isEmpty, !pwd.isEmpty else { throw ChaoxingError.sessionExpired }
                try await ChaoxingClient.shared.login(phone: app.chaoxingData.phone, password: pwd)
                let notices = try await ChaoxingClient.shared.fetchNotices(pages: 2)
                let courses = try await ChaoxingClient.shared.fetchCourses()
                app.chaoxingData.notices = notices
                app.chaoxingData.courses = courses
                app.saveChaoxing()
                app.showToast("已自动重登并同步 \(notices.count) 条通知")
            }
        } catch {
            app.showToast(error.localizedDescription)
        }
    }
}
