import SwiftUI
import UIKit

struct FriendsView: View {
    @EnvironmentObject private var app: AppState
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    var initialFriendId: String? = nil

    @State private var selectedFriendId: String? = nil
    @State private var showImportCode = false
    @State private var showImportURP = false
    @State private var codeInput = ""
    @State private var urpNickname = ""
    @State private var urpAccount = ""
    @State private var urpPassword = ""
    @State private var isImportingURP = false

    private var activeFriend: FriendRecord? {
        app.friends.first(where: { $0.id == selectedFriendId }) ?? app.friends.first
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    myShareCodeCard

                    if app.friends.isEmpty {
                        EmptyStateCard(
                            icon: "person.2.wave.2",
                            title: "还没有添加好友课表",
                            subtitle: "粘贴好友的 SCHEDR1: 分享码（与 Android 版互通）或输入对方教务账号一键导入"
                        )
                    } else {
                        friendSelectorRow
                        if let friend = activeFriend {
                            mutualFreeTimeCard(friend: friend)
                            friendWeekCoursesCard(friend: friend)
                        }
                    }
                }
                .padding(16)
            }
            .background(CDSColors.canvas(scheme).ignoresSafeArea())
            .navigationTitle("好友课表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Button { showImportCode = true } label: { Label("粘贴 SCHEDR1 好友码导入", systemImage: "doc.on.clipboard") }
                        Button { showImportURP = true } label: { Label("通过天工大教务账号导入", systemImage: "person.badge.plus") }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .onAppear {
                selectedFriendId = initialFriendId ?? app.friends.first?.id
            }
            .sheet(isPresented: $showImportCode) {
                NavigationStack {
                    Form {
                        Section("粘贴好友分享码（以 SCHEDR1: 开头）") {
                            TextEditor(text: $codeInput).frame(height: 140)
                        }
                    }
                    .navigationTitle("导入好友码")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { showImportCode = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("导入") { importFromCode() }
                        }
                    }
                }
            }
            .sheet(isPresented: $showImportURP) {
                NavigationStack {
                    Form {
                        Section("对方天工大教务账号（仅本机直连同步）") {
                            TextField("好友备注昵称", text: $urpNickname)
                            TextField("学号", text: $urpAccount).textInputAutocapitalization(.never)
                            SecureField("教务密码", text: $urpPassword)
                        }
                    }
                    .navigationTitle("教务账号导入好友")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { showImportURP = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button(isImportingURP ? "同步中..." : "导入") {
                                Task { await importFromURP() }
                            }
                            .disabled(isImportingURP || urpAccount.isEmpty || urpPassword.isEmpty)
                        }
                    }
                }
            }
        }
    }

    private var myShareCodeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("我的好友码").font(.subheadline.weight(.semibold))
                PillBadge(text: FriendShare.localFriendCode(), color: CDSColors.brand)
                Spacer()
                Button("复制我的课表分享码") {
                    let payload = FriendSharePayload(
                        code: FriendShare.localFriendCode(),
                        nickname: app.settings.nickname.isEmpty ? (app.settings.account.isEmpty ? "我" : app.settings.account) : app.settings.nickname,
                        account: app.settings.account,
                        baseUrl: app.settings.baseUrl,
                        xnm: app.currentTerm.xnm,
                        term: app.currentTerm.term,
                        student: app.schedule?.student ?? StudentInfo(),
                        courses: EffectiveCourses.allCombined(schedule: app.schedule, settings: app.settings),
                        periodTimes: app.settings.resolvedPeriodTimes()
                    )
                    if let encoded = FriendShare.encode(payload) {
                        UIPasteboard.general.string = encoded
                        app.showToast("已复制 SCHEDR1 课表分享码（与安卓版互通）")
                    }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(CDSColors.brand)
            }
            Text("分享码仅包含你的课表与节次，不含任何密码或 Cookie。")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .cdsCard(style: app.settings.styleMode)
    }

    private var friendSelectorRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(app.friends) { f in
                    let isSel = f.id == activeFriend?.id
                    HStack(spacing: 6) {
                        Button {
                            selectedFriendId = f.id
                        } label: {
                            Text(f.nickname)
                                .font(.caption.weight(isSel ? .bold : .medium))
                        }
                        .buttonStyle(.plain)
                        if isSel {
                            Button {
                                app.friends.removeAll { $0.id == f.id }
                                app.saveFriends()
                                selectedFriendId = app.friends.first?.id
                            } label: {
                                Image(systemName: "xmark.circle.fill").font(.caption2)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .foregroundStyle(isSel ? .white : CDSColors.inkPrimary(scheme))
                    .background(isSel ? CDSColors.brand : CDSColors.card(scheme), in: Capsule())
                }
            }
        }
    }

    private func mutualFreeTimeCard(friend: FriendRecord) -> some View {
        let myCourses = EffectiveCourses.allCombined(schedule: app.schedule, settings: app.settings)
        let freeMap = FriendShare.mutualFreePeriods(myCourses: myCourses, friendCourses: friend.courses, week: app.selectedWeek)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("第 \(app.selectedWeek) 周共同空闲节次")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("与 \(friend.nickname)").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(1...7, id: \.self) { day in
                let free = freeMap[day] ?? []
                HStack(alignment: .top) {
                    Text(TermCalculator.weekdayName(day))
                        .font(.caption.weight(.semibold))
                        .frame(width: 36, alignment: .leading)
                    Text(free.isEmpty ? "全天均有课" : formatPeriodsCompact(free))
                        .font(.caption)
                        .foregroundStyle(free.isEmpty ? .secondary : CDSColors.success)
                    Spacer()
                }
            }
        }
        .cdsCard(style: app.settings.styleMode)
    }

    private func friendWeekCoursesCard(friend: FriendRecord) -> some View {
        let courses = friend.courses.filter { $0.weeks.isEmpty || $0.weeks.contains(app.selectedWeek) }
            .sorted { ($0.dayOfWeek, $0.startPeriod) < ($1.dayOfWeek, $1.startPeriod) }
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(friend.nickname) 的第 \(app.selectedWeek) 周课程（\(courses.count) 条）")
                .font(.subheadline.weight(.semibold))
            if courses.isEmpty {
                Text("本周无课").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(courses) { c in
                    HStack {
                        PillBadge(text: "\(TermCalculator.weekdayName(c.dayOfWeek)) \(c.startPeriod)-\(c.endPeriod)节", color: CDSColors.brand)
                        Text(c.name).font(.caption.weight(.medium))
                        Spacer()
                        Text(c.place).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .cdsCard(style: app.settings.styleMode)
    }

    private func formatPeriodsCompact(_ nums: [Int]) -> String {
        guard !nums.isEmpty else { return "" }
        var ranges: [String] = []
        var s = nums[0], e = nums[0]
        for n in nums.dropFirst() {
            if n == e + 1 { e = n }
            else { ranges.append(s == e ? "第\(s)节" : "第\(s)-\(e)节"); s = n; e = n }
        }
        ranges.append(s == e ? "第\(s)节" : "第\(s)-\(e)节")
        return ranges.joined(separator: "、")
    }

    private func importFromCode() {
        guard let payload = FriendShare.decode(codeInput) else {
            app.showToast("好友码格式无效，请确认以 SCHEDR1: 开头且完整复制")
            return
        }
        let rec = FriendRecord(
            code: payload.code,
            nickname: payload.nickname.isEmpty ? "好友" : payload.nickname,
            baseUrl: payload.baseUrl,
            account: payload.account,
            xnm: payload.xnm,
            term: payload.term,
            student: payload.student,
            courses: payload.courses,
            periodTimes: payload.periodTimes
        )
        app.friends.append(rec)
        app.saveFriends()
        selectedFriendId = rec.id
        codeInput = ""
        showImportCode = false
        app.showToast("已导入好友「\(rec.nickname)」")
    }

    private func importFromURP() async {
        isImportingURP = true
        defer { isImportingURP = false }
        let client = URPClient(baseURL: app.settings.baseUrl, scopeKey: "friend_\(urpAccount)")
        do {
            try await client.loginAuto(account: urpAccount, password: urpPassword, ocrBase: app.settings.ocrBaseUrl, ocrToken: app.settings.ocrToken)
            let sched = try await client.fetchSchedule(account: urpAccount)
            let rec = FriendRecord(
                nickname: urpNickname.isEmpty ? urpAccount : urpNickname,
                baseUrl: app.settings.baseUrl,
                account: urpAccount,
                xnm: sched.xnm,
                term: sched.term,
                student: sched.student,
                courses: sched.courses,
                periodTimes: app.settings.resolvedPeriodTimes()
            )
            app.friends.append(rec)
            app.saveFriends()
            selectedFriendId = rec.id
            showImportURP = false
            app.showToast("已导入「\(rec.nickname)」的 \(sched.courses.count) 条课程")
        } catch {
            app.showToast("导入失败：\(error.localizedDescription)")
        }
    }
}
