import SwiftUI
import PhotosUI

struct HomeworkListScreen: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    @State private var isLoading = false
    @State private var onlyPending = false
    @State private var activeHomework: HomeworkItem? = nil

    private var displayed: [HomeworkItem] {
        app.chaoxingData.homeworks.filter { !onlyPending || $0.isPending }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if !app.chaoxingData.loggedIn {
                        EmptyStateCard(
                            icon: "person.badge.key",
                            title: "请先登录学习通",
                            subtitle: "前往学习通中心登录后即可拉取全课程作业并原生作答提交",
                            actionTitle: "去登录学习通"
                        ) {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                app.activeOverlay = .chaoxing
                            }
                        }
                    } else {
                        Toggle("仅显示未提交/待完成", isOn: $onlyPending)
                            .font(.subheadline)
                            .cdsCard(padding: 12)

                        if displayed.isEmpty {
                            EmptyStateCard(
                                icon: "checkmark.circle",
                                title: onlyPending ? "暂无待提交作业" : "暂无作业缓存",
                                subtitle: "点击右上角刷新遍历学习通课程作业列表",
                                actionTitle: isLoading ? "拉取中..." : "立即刷新作业"
                            ) {
                                Task { await refreshHomeworks() }
                            }
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(displayed) { hw in
                                    Button {
                                        activeHomework = hw
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack {
                                                PillBadge(
                                                    text: hw.status,
                                                    color: hw.isPending ? CDSColors.danger : CDSColors.success
                                                )
                                                Text(hw.courseName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                                Spacer()
                                                if !hw.remainingText.isEmpty {
                                                    Text(hw.remainingText).font(.caption2).foregroundStyle(CDSColors.warning)
                                                }
                                            }
                                            Text(hw.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(CDSColors.inkPrimary(scheme))
                                                .multilineTextAlignment(.leading)
                                        }
                                        .cdsCard(style: app.settings.styleMode, padding: 12)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("学习通作业")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if app.chaoxingData.loggedIn {
                    ToolbarItem(placement: .primaryAction) {
                        Button { Task { await refreshHomeworks() } } label: {
                            if isLoading { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                        }
                        .disabled(isLoading)
                    }
                }
            }
            .sheet(item: $activeHomework) { hw in
                HomeworkDetailSheet(item: hw)
            }
        }
    }

    private func refreshHomeworks() async {
        isLoading = true
        defer { isLoading = false }
        do {
            var courses = app.chaoxingData.courses
            if courses.isEmpty {
                courses = try await ChaoxingClient.shared.fetchCourses()
                app.chaoxingData.courses = courses
            }
            let hws = try await ChaoxingClient.shared.fetchHomeworks(for: courses)
            app.chaoxingData.homeworks = hws
            app.saveChaoxing()
            app.showToast("已拉取 \(hws.count) 份作业")
        } catch {
            app.showToast(error.localizedDescription)
        }
    }
}

struct HomeworkDetailSheet: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    let item: HomeworkItem

    @State private var detail: HomeworkDetail? = nil
    @State private var answers: [String: String] = [:]
    @State private var isLoading = true
    @State private var isSubmitting = false
    @State private var errorMsg = ""
    @State private var photoPickerItem: PhotosPickerItem? = nil
    @State private var uploadTargetQid: String? = nil
    @State private var showWebFallback = false

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("正在解析作业题目...")
                } else if !errorMsg.isEmpty {
                    EmptyStateCard(icon: "exclamationmark.triangle", title: "加载失败", subtitle: errorMsg, actionTitle: "重试") {
                        Task { await loadDetail() }
                    }
                    .padding()
                } else if let d = detail {
                    ScrollView {
                        VStack(spacing: 12) {
                            HStack {
                                PillBadge(text: d.readOnly ? "只读查看模式" : "可作答提交", color: d.readOnly ? .secondary : CDSColors.success)
                                Text("共 \(d.questions.count) 题").font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                if d.readOnly {
                                    Button("申请重做") {
                                        Task {
                                            do {
                                                try await ChaoxingClient.shared.redoHomework(item: item)
                                                app.showToast("已开启重做，重新加载中...")
                                                await loadDetail()
                                            } catch { app.showToast(error.localizedDescription) }
                                        }
                                    }
                                    .font(.caption.weight(.semibold))
                                }
                            }
                            .cdsCard(padding: 12)

                            if d.questions.isEmpty {
                                EmptyStateCard(
                                    icon: "safari",
                                    title: "该作业包含特殊题型",
                                    subtitle: "可直接在内置带 Cookie 浏览器中打开作答",
                                    actionTitle: "内置浏览器打开"
                                ) { showWebFallback = true }
                            } else {
                                ForEach(d.questions) { q in
                                    questionCard(q: q, detail: d)
                                }
                            }

                            if !d.readOnly && !d.questions.isEmpty {
                                HStack(spacing: 12) {
                                    Button {
                                        Task { await submit(final: false) }
                                    } label: {
                                        Text("暂存草稿").frame(maxWidth: .infinity).padding(.vertical, 10)
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(isSubmitting)

                                    Button {
                                        Task { await submit(final: true) }
                                    } label: {
                                        Text(isSubmitting ? "提交中..." : "提交作业")
                                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(CDSColors.brand)
                                    .disabled(isSubmitting)
                                }
                                .padding(.top, 8)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { showWebFallback = true } label: { Image(systemName: "safari") }
                }
            }
            .task { await loadDetail() }
            .onChange(of: photoPickerItem) { newItem in
                guard let newItem, let qid = uploadTargetQid, let d = detail else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        do {
                            let res = try await ChaoxingClient.shared.uploadHomeworkImage(imageData: data, detail: d)
                            let imgTag = "<p><img src=\"\(res.url)\" width=\"\(res.width)\" height=\"\(res.height)\" style=\"max-width:100%;height:auto;\"/></p>"
                            let prev = answers[qid] ?? ""
                            answers[qid] = prev + imgTag
                            app.showToast("图片已上传并插入答案")
                        } catch {
                            app.showToast(error.localizedDescription)
                        }
                    }
                    photoPickerItem = nil
                }
            }
            .sheet(isPresented: $showWebFallback) {
                if let url = URL(string: detail?.pageUrl ?? item.dataUrl) {
                    CookieWebViewSheet(title: item.title, url: url, cookies: ChaoxingClient.shared.jar.allHTTPCookies())
                }
            }
        }
    }

    private func questionCard(q: HomeworkQuestion, detail: HomeworkDetail) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                PillBadge(text: "\(q.index). \(q.typeName)", color: CDSColors.brand)
                if !q.score.isEmpty { Text("\(q.score)分").font(.caption2).foregroundStyle(.secondary) }
                Spacer()
            }
            Text(q.stem).font(.subheadline)

            switch q.type {
            case .single, .judge:
                ForEach(q.options) { opt in
                    let sel = (answers[q.qid] ?? q.existingAnswer) == opt.key
                    Button {
                        if !detail.readOnly { answers[q.qid] = opt.key }
                    } label: {
                        HStack {
                            Image(systemName: sel ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(sel ? CDSColors.brand : .secondary)
                            Text("\(opt.key). \(opt.text)").font(.caption).foregroundStyle(CDSColors.inkPrimary(scheme))
                            Spacer()
                        }
                        .padding(8)
                        .background(sel ? CDSColors.brandSoft(scheme) : CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }

            case .multi:
                let currentSet = Set((answers[q.qid] ?? q.existingAnswer).uppercased().map(String.init))
                ForEach(q.options) { opt in
                    let sel = currentSet.contains(opt.key.uppercased())
                    Button {
                        guard !detail.readOnly else { return }
                        var next = currentSet
                        if sel { next.remove(opt.key.uppercased()) } else { next.insert(opt.key.uppercased()) }
                        answers[q.qid] = next.sorted().joined()
                    } label: {
                        HStack {
                            Image(systemName: sel ? "checkmark.square.fill" : "square")
                                .foregroundStyle(sel ? CDSColors.brand : .secondary)
                            Text("\(opt.key). \(opt.text)").font(.caption).foregroundStyle(CDSColors.inkPrimary(scheme))
                            Spacer()
                        }
                        .padding(8)
                        .background(sel ? CDSColors.brandSoft(scheme) : CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }

            case .fill, .essay, .group:
                TextField(
                    q.type == .fill ? "多空请用 | 分隔填写..." : "输入主观题答案...",
                    text: Binding(
                        get: { answers[q.qid] ?? q.existingAnswer },
                        set: { answers[q.qid] = $0 }
                    ),
                    axis: .vertical
                )
                .disabled(detail.readOnly)
                .lineLimit(3...8)
                .padding(10)
                .background(CDSColors.canvas(scheme), in: RoundedRectangle(cornerRadius: 8))

                if !detail.readOnly {
                    PhotosPicker(selection: $photoPickerItem, matching: .images) {
                        Label("上传答题图片", systemImage: "photo.badge.plus")
                            .font(.caption.weight(.medium))
                    }
                    .simultaneousGesture(TapGesture().onEnded { uploadTargetQid = q.qid })
                }
            }
        }
        .cdsCard(style: app.settings.styleMode)
    }

    private func loadDetail() async {
        isLoading = true
        errorMsg = ""
        defer { isLoading = false }
        do {
            let d = try await ChaoxingClient.shared.fetchHomeworkDetail(item: item)
            detail = d
            for q in d.questions {
                if answers[q.qid] == nil { answers[q.qid] = q.existingAnswer }
            }
        } catch {
            errorMsg = error.localizedDescription
        }
    }

    private func submit(final: Bool) async {
        guard let d = detail else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let msg = try await ChaoxingClient.shared.submitHomework(detail: d, answers: answers, finalSubmit: final)
            app.showToast(msg)
            if final { await loadDetail() }
        } catch {
            app.showToast(error.localizedDescription)
        }
    }
}
