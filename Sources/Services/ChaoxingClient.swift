import Foundation
import UIKit

enum ChaoxingError: LocalizedError {
    case sessionExpired
    case challenge(String)
    case api(String)

    var errorDescription: String? {
        switch self {
        case .sessionExpired: return "学习通登录已失效，请重新登录"
        case .challenge(let m): return m
        case .api(let m): return m
        }
    }
}

/// Complete Swift port of `XuexitongApi`, `XuexitongCrypto`, `NoticeFormat`, `HomeworkApi`, and `HomeworkParser`.
final class ChaoxingClient {
    static let shared = ChaoxingClient()
    static let mobileUA = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/118.0.0.0 Mobile Safari/537.36"
    private static let aesKey = "u2oh6Vu^HWe4_AES"

    let jar = PersistentCookieJar(filename: "chaoxing_cookies.json", forceRootPath: false)

    private init() {}

    // MARK: - Login (AES-128-CBC + PKCS7)

    func login(phone: String, password: String) async throws {
        guard let url = URL(string: "https://passport2.chaoxing.com/fanyalogin") else {
            throw ChaoxingError.api("登录地址无效")
        }
        let encUname = CryptoHelper.aes128CBCEncryptBase64(phone.trimmingCharacters(in: .whitespaces), key: Self.aesKey, iv: Self.aesKey)
        let encPwd = CryptoHelper.aes128CBCEncryptBase64(password, key: Self.aesKey, iv: Self.aesKey)

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = HTTPHelper.formEncode([
            ("fid", "-1"),
            ("uname", encUname),
            ("password", encPwd),
            ("refer", "https%3A%2F%2Fi.chaoxing.com"),
            ("t", "true"),
            ("forbidotherlogin", "0"),
            ("validate", ""),
            ("doubleFactorLogin", "0"),
            ("independentId", "0")
        ])

        let (data, _) = try await HTTPHelper.send(req, jar: jar, allowRedirects: true, timeout: 25)
        let text = String(data: data, encoding: .utf8) ?? ""
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
            throw ChaoxingError.challenge("学习通触发了安全验证，请稍后重试")
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ChaoxingError.api("学习通登录响应异常")
        }
        if (obj["status"] as? Bool) == true {
            return
        }
        let msg = (obj["msg2"] as? String) ?? (obj["msg"] as? String) ?? "手机号或密码错误"
        throw ChaoxingError.api(msg)
    }

    // MARK: - Notices

    func fetchNotices(pages: Int = 2) async throws -> [ChaoxingNotice] {
        guard let url = URL(string: "https://notice.chaoxing.com/pc/notice/getNoticeList") else {
            throw ChaoxingError.api("通知地址无效")
        }
        var all: [ChaoxingNotice] = []
        var lastValue = ""

        for _ in 0..<pages {
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://notice.chaoxing.com/pc/notice/myNotice", forHTTPHeaderField: "Referer")
            req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = HTTPHelper.formEncode([
                ("type", "0"),
                ("notice_type", "0"),
                ("lastValue", lastValue),
                ("sort", "0"),
                ("folderUUID", ""),
                ("kw", ""),
                ("startTime", ""),
                ("endTime", ""),
                ("gKw", ""),
                ("gName", ""),
                ("year", ""),
                ("tag", ""),
                ("fidsCode", ""),
                ("filterSenderPuids", ""),
                ("filterTags", "")
            ])

            let (data, http) = try await HTTPHelper.send(req, jar: jar, allowRedirects: true, timeout: 25)
            if (http.url?.host ?? "").contains("passport") {
                throw ChaoxingError.sessionExpired
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<") {
                throw ChaoxingError.sessionExpired
            }
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ChaoxingError.api("通知列表解析失败")
            }
            if (root["status"] as? Bool) == false {
                let msg = (root["msg"] as? String) ?? ""
                if msg.contains("登录") || msg.contains("失效") || msg.contains("未授权") {
                    throw ChaoxingError.sessionExpired
                }
                throw ChaoxingError.api(msg.isEmpty ? "获取通知失败" : msg)
            }

            let noticesObj = (root["notices"] as? [String: Any]) ?? [:]
            let list = (noticesObj["list"] as? [[String: Any]]) ?? []
            for item in list {
                let title = URPClient.stripHTML("\(item["title"] ?? "")")
                let content = URPClient.stripHTML("\(item["content"] ?? "")")
                let sender = URPClient.stripHTML("\(item["createrName"] ?? "")")
                let timeText = "\(item["completeTime"] ?? "")"
                let idCandidates = ["idCode", "uuid", "id", "noticeId", "noticeid", "notice_id", "noticeID"]
                var nid = idCandidates.compactMap { k -> String? in
                    let s = "\(item[k] ?? "")".trimmingCharacters(in: .whitespaces)
                    return (s.isEmpty || s == "<null>") ? nil : s
                }.first ?? ""
                if nid.isEmpty {
                    nid = String(CryptoHelper.sha256Hex("\(title)|\(timeText)|\(sender)").prefix(32))
                }
                let unread: Bool
                if let b = item["isread"] as? Bool { unread = !b }
                else if let i = item["isread"] as? Int { unread = (i == 0) }
                else { unread = true }

                var attKind = ""
                var attTitle = ""
                var attUrl = ""
                var attObj: [String: Any]? = item["attachment"] as? [String: Any]
                if attObj == nil, let arr = item["attachment"] as? [[String: Any]] {
                    attObj = arr.first
                }
                if let att = attObj {
                    if let web = att["att_web"] as? [String: Any] {
                        attKind = (web["examOrWork"] as? String) ?? "work"
                        attTitle = (web["title"] as? String) ?? (web["atypeName"] as? String) ?? ""
                        attUrl = (web["url"] as? String) ?? ""
                    } else if let disk = att["att_clouddisk"] as? [String: Any] {
                        attKind = "file"
                        attTitle = (disk["name"] as? String) ?? ""
                        attUrl = (disk["downPath"] as? String) ?? ""
                    }
                }

                let cat = Self.classifyNotice(title: title, content: content)
                let ms = DateFormatters.fullDateTime.date(from: timeText).map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
                all.append(ChaoxingNotice(
                    id: nid,
                    title: title,
                    content: content,
                    sender: sender,
                    timeText: timeText,
                    timeMillis: ms,
                    unread: unread,
                    category: cat,
                    attachmentKind: attKind,
                    attachmentTitle: attTitle,
                    attachmentUrl: attUrl
                ))
            }

            let isLast = (noticesObj["lastPage"] as? Bool) ?? true
            lastValue = "\(noticesObj["lastGetId"] ?? "")"
            if isLast || lastValue.isEmpty { break }
        }
        return all
    }

    static func classifyNotice(title: String, content: String) -> NoticeCategory {
        let joined = "\(title) \(content)"
        if joined.range(of: #"签到|手势签到|位置签到|签到码|扫码签到"#, options: .regularExpression) != nil {
            return .signin
        }
        if joined.range(of: #"作业|测验|测试|实验报告|提交|截止|习题|考试|小组任务"#, options: .regularExpression) != nil {
            return .homework
        }
        if joined.range(of: #"公告|通知|调课|停课|补课|讲座|活动|课程安排|课件|资料|附件|学习资料"#, options: .regularExpression) != nil {
            return .announcement
        }
        return .other
    }

    // MARK: - Courses

    func fetchCourses() async throws -> [ChaoxingCourse] {
        guard let url = URL(string: "https://mooc1-api.chaoxing.com/mycourse/backclazzdata?view=json&getTchClazzType=1&mcode=") else {
            throw ChaoxingError.api("课程地址无效")
        }
        var req = URLRequest(url: url)
        req.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://mooc1.chaoxing.com/", forHTTPHeaderField: "Referer")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")

        let (data, http) = try await HTTPHelper.send(req, jar: jar, allowRedirects: true, timeout: 25)
        if (http.url?.host ?? "").contains("passport") { throw ChaoxingError.sessionExpired }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ChaoxingError.sessionExpired
        }
        if let locked = root["locked_ip"] as? String, !locked.isEmpty {
            throw ChaoxingError.challenge("当前 IP 触发了学习通验证码，请稍后再试")
        }
        guard (root["result"] as? Int) == 1,
              let channels = root["channelList"] as? [[String: Any]] else {
            throw ChaoxingError.sessionExpired
        }

        var out: [ChaoxingCourse] = []
        for ch in channels {
            guard let content = ch["content"] as? [String: Any] else { continue }
            if let state = content["state"] as? Int, state != 0 { continue }
            let classId = "\(content["id"] ?? "")"
            let cpi = "\(content["cpi"] ?? "")"
            guard let courseWrap = content["course"] as? [String: Any],
                  let cList = courseWrap["data"] as? [[String: Any]],
                  let c = cList.first else { continue }
            let courseId = "\(c["id"] ?? "")"
            let name = "\(c["name"] ?? "")"
            let teacher = "\(c["teacherfactor"] ?? "")"
            if !courseId.isEmpty && !classId.isEmpty {
                out.append(ChaoxingCourse(courseId: courseId, classId: classId, cpi: cpi, name: name, teacher: teacher))
            }
        }
        return out
    }

    // MARK: - Homework Pipeline

    private func fetchCourseCredential(course: ChaoxingCourse) async throws -> (cpi: String, workEnc: String, stuenc: String, t: String) {
        let urls = [
            "https://mooc1.chaoxing.com/visit/stucoursemiddle?courseid=\(course.courseId)&clazzid=\(course.classId)&ismooc2=1&v=2",
            "https://mooc2-ans.chaoxing.com/mooc2-ans/visit/stucoursemiddle?courseid=\(course.courseId)&clazzid=\(course.classId)&ismooc2=1&v=2",
            "https://mooc1-1.chaoxing.com/visit/stucoursemiddle?courseid=\(course.courseId)&clazzid=\(course.classId)&ismooc2=1&v=2"
        ]
        for raw in urls {
            guard let url = URL(string: raw) else { continue }
            var req = URLRequest(url: url)
            req.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://mooc2-ans.chaoxing.com/mooc2-ans/visit/interaction", forHTTPHeaderField: "Referer")
            let (data, _) = try await HTTPHelper.send(req, jar: jar, allowRedirects: true, timeout: 20)
            let html = String(data: data, encoding: .utf8) ?? ""
            if html.contains("passport2.chaoxing.com/login") || html.contains("fanyalogin") || html.contains("请先登录") {
                throw ChaoxingError.sessionExpired
            }
            let cpi = Self.extractInputOrVar(html, name: "cpi") ?? course.cpi
            let workEnc = Self.extractInputOrVar(html, name: "workEnc") ?? ""
            let stuenc = Self.extractInputOrVar(html, name: "enc") ?? ""
            let t = Self.extractInputOrVar(html, name: "t") ?? ""
            if !workEnc.isEmpty {
                return (cpi, workEnc, stuenc, t)
            }
        }
        return (course.cpi, "", "", "")
    }

    func fetchHomeworks(for courses: [ChaoxingCourse], maxCourses: Int = 20) async throws -> [HomeworkItem] {
        var all: [HomeworkItem] = []
        var seen = Set<String>()

        for course in courses.prefix(maxCourses) {
            let cred = try await fetchCourseCredential(course: course)
            guard !cred.workEnc.isEmpty else { continue }

            let listURLStr = "https://mooc1.chaoxing.com/mooc2/work/list?courseId=\(course.courseId)&classId=\(course.classId)&cpi=\(cred.cpi)&ut=s&t=\(cred.t)&stuenc=\(cred.stuenc)&enc=\(cred.workEnc)"
            guard let url = URL(string: listURLStr) else { continue }
            var req = URLRequest(url: url)
            req.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://mooc1.chaoxing.com/mooc2/work/list", forHTTPHeaderField: "Referer")
            if let (data, _) = try? await HTTPHelper.send(req, jar: jar, allowRedirects: true, timeout: 20) {
                let html = String(data: data, encoding: .utf8) ?? ""
                let parsed = Self.parseHomeworkList(html: html, course: course, defaultCpi: cred.cpi)
                for hw in parsed where !seen.contains(hw.workId) {
                    seen.insert(hw.workId)
                    all.append(hw)
                }
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
        }
        return all.sorted { a, b in
            if a.isPending != b.isPending { return a.isPending }
            return (a.leftMinutes ?? 999999) < (b.leftMinutes ?? 999999)
        }
    }

    func fetchHomeworkDetail(item: HomeworkItem) async throws -> HomeworkDetail {
        let targetURLStr: String
        if !item.encTask.isEmpty {
            targetURLStr = "https://mooc1.chaoxing.com/mooc-ans/mooc2/work/task?courseId=\(item.courseId)&classId=\(item.classId)&cpi=\(item.cpi)&workId=\(item.workId)&answerId=\(item.answerId)&ut=s&enc=\(item.encTask)"
        } else if !item.dataUrl.isEmpty {
            targetURLStr = item.dataUrl.hasPrefix("http") ? item.dataUrl : "https://mooc1.chaoxing.com\(item.dataUrl)"
        } else {
            throw ChaoxingError.api("缺少作业跳转参数")
        }
        guard let url = URL(string: targetURLStr) else { throw ChaoxingError.api("作业链接无效") }

        var req = URLRequest(url: url)
        req.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://mooc1.chaoxing.com/mooc2/work/list", forHTTPHeaderField: "Referer")
        let (data, http) = try await HTTPHelper.send(req, jar: jar, allowRedirects: true, timeout: 25)
        let html = String(data: data, encoding: .utf8) ?? ""
        if html.contains("passport2.chaoxing.com/login") || html.contains("fanyalogin") {
            throw ChaoxingError.sessionExpired
        }
        return Self.parseHomeworkDetail(html: html, pageURL: http.url?.absoluteString ?? targetURLStr, item: item)
    }

    func uploadHomeworkImage(imageData: Data, detail: HomeworkDetail) async throws -> (url: String, width: Int, height: Int) {
        // Normalize JPEG <= 1600px
        let normalizedData: Data
        let w: Int
        let h: Int
        if let img = UIImage(data: imageData) {
            let maxSide: CGFloat = 1600
            let scale = min(1.0, maxSide / max(img.size.width, img.size.height))
            let newSize = CGSize(width: floor(img.size.width * scale), height: floor(img.size.height * scale))
            let renderer = UIGraphicsImageRenderer(size: newSize)
            let resized = renderer.image { _ in img.draw(in: CGRect(origin: .zero, size: newSize)) }
            normalizedData = resized.jpegData(compressionQuality: 0.9) ?? imageData
            w = Int(newSize.width)
            h = Int(newSize.height)
        } else {
            normalizedData = imageData
            w = 800
            h = 600
        }

        let uploadURLStr = detail.uploadImageUrl.isEmpty
            ? "https://mooc1.chaoxing.com/upload-ans/ueditorupload/upload?uploadtype=work"
            : detail.uploadImageUrl
        guard let url = URL(string: uploadURLStr) else { throw ChaoxingError.api("上传接口地址无效") }

        for fieldName in ["upfile", "file"] {
            let boundary = "Boundary-\(UUID().uuidString)"
            var body = Data()
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"answer.jpg\"\r\n".utf8))
            body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
            body.append(normalizedData)
            body.append(Data("\r\n--\(boundary)--\r\n".utf8))

            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.setValue("https://mooc1.chaoxing.com/mooc-ans/mooc2/work/dowork", forHTTPHeaderField: "Referer")
            req.setValue("https://mooc1.chaoxing.com", forHTTPHeaderField: "Origin")
            req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
            req.httpBody = body

            let (data, _) = try await HTTPHelper.send(req, jar: jar, allowRedirects: true, timeout: 30)
            if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let rawURL = obj["url"] as? String, !rawURL.isEmpty {
                let fullURL = rawURL.hasPrefix("http") ? rawURL : "https://p.ananas.chaoxing.com\(rawURL.hasPrefix("/") ? "" : "/")\(rawURL)"
                return (fullURL, w, h)
            }
        }
        throw ChaoxingError.api("图片上传失败")
    }

    func submitHomework(detail: HomeworkDetail, answers: [String: String], finalSubmit: Bool) async throws -> String {
        // Optional pre-submit validation
        if let valURL = URL(string: "https://mooc1.chaoxing.com/mooc-ans/work/validate?courseId=\(detail.courseId)&classId=\(detail.classId)&cpi=\(detail.cpi)") {
            var vReq = URLRequest(url: valURL)
            vReq.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
            if let (vData, _) = try? await HTTPHelper.send(vReq, jar: jar, timeout: 15),
               let vStr = String(data: vData, encoding: .utf8),
               vStr.contains("\"status\":1") {
                throw ChaoxingError.challenge("账号触发了学习通提交风控校验，请先在官方学习通 App 完成验证")
            }
        }

        let pyFlag = finalSubmit ? "" : "1"
        let actionBase: String
        if !detail.formAction.isEmpty {
            actionBase = detail.formAction.hasPrefix("http") ? detail.formAction : "https://mooc1.chaoxing.com\(detail.formAction)"
        } else {
            actionBase = "https://mooc1.chaoxing.com/work/addStudentWorkNewWeb?_classId=\(detail.classId)&courseid=\(detail.courseId)&token=\(detail.encWork)&totalQuestionNum=\(detail.questions.count)&pyFlag=\(pyFlag)&ua=pc&formType=post&saveStatus=1&version=1"
        }
        guard let url = URL(string: actionBase) else { throw ChaoxingError.api("提交地址无效") }

        let qidSet = Set(detail.questions.map(\.qid))
        var pairs: [(String, String)] = []
        var existingKeys = Set<String>()
        for (k, v) in detail.hiddenPairs {
            let isAnswerField = qidSet.contains(where: { k == "answer\($0)" || k == "answertype\($0)" || k == "answers\($0)" || k.hasPrefix("answerEditor\($0)") })
            if !isAnswerField && k != "pyFlag" && k != "answerwqbid" {
                pairs.append((k, v))
                existingKeys.insert(k)
            }
        }
        pairs.append(("pyFlag", pyFlag))
        if !existingKeys.contains("totalQuestionNum") {
            pairs.append(("totalQuestionNum", String(detail.questions.count)))
        }
        // answerwqbid MUST end with trailing comma
        let wqbid = detail.questions.map(\.qid).joined(separator: ",") + ","
        pairs.append(("answerwqbid", wqbid))

        for q in detail.questions {
            let rawAns = (answers[q.qid] ?? q.existingAnswer).trimmingCharacters(in: .whitespacesAndNewlines)
            pairs.append(("answertype\(q.qid)", q.typeValue))
            switch q.type {
            case .single:
                pairs.append(("answer\(q.qid)", rawAns.uppercased()))
            case .multi:
                let sorted = String(Set(rawAns.uppercased().filter(\.isLetter)).sorted())
                pairs.append(("answer\(q.qid)", sorted))
            case .judge:
                let low = rawAns.lowercased()
                let val = (low == "true" || low == "对" || low == "正确" || low == "t" || low == "a") ? "true" : (low.isEmpty ? "" : "false")
                pairs.append(("answer\(q.qid)", val))
            case .fill:
                if q.editorFields.count > 1 {
                    let parts = rawAns.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                    for (i, field) in q.editorFields.enumerated() {
                        pairs.append((field, i < parts.count ? parts[i] : ""))
                    }
                } else {
                    let htmlVal = rawAns.contains("<") ? rawAns : (rawAns.isEmpty ? "" : "<p>\(rawAns)</p>")
                    let field = q.editorFields.first ?? "answer\(q.qid)"
                    pairs.append((field, htmlVal))
                    if field != "answer\(q.qid)" {
                        pairs.append(("answer\(q.qid)", htmlVal))
                    }
                }
            case .essay, .group:
                let htmlVal = rawAns.contains("<") ? rawAns : (rawAns.isEmpty ? "" : "<p>\(rawAns.replacingOccurrences(of: "\n", with: "<br/>"))</p>")
                pairs.append(("answer\(q.qid)", htmlVal))
            }
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue("https://mooc1.chaoxing.com", forHTTPHeaderField: "Origin")
        req.setValue(detail.pageUrl, forHTTPHeaderField: "Referer")
        req.httpBody = HTTPHelper.formEncode(pairs)

        let (data, _) = try await HTTPHelper.send(req, jar: jar, allowRedirects: true, timeout: 30)
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let ok = (obj["status"] as? Bool) == true || (obj["status"] as? Int) == 1
            let msg = (obj["msg"] as? String) ?? (ok ? (finalSubmit ? "提交成功" : "已暂存草稿") : "提交失败")
            if ok { return msg }
            throw ChaoxingError.api(msg)
        }
        throw ChaoxingError.api("提交响应解析失败")
    }

    func redoHomework(item: HomeworkItem) async throws {
        guard let url = URL(string: "https://mooc1.chaoxing.com/work/phone/redo?workId=\(item.workId)&classId=\(item.classId)&courseId=\(item.courseId)&workAnswerId=\(item.answerId)") else {
            throw ChaoxingError.api("重做地址无效")
        }
        var req = URLRequest(url: url)
        req.setValue(Self.mobileUA, forHTTPHeaderField: "User-Agent")
        req.setValue("https://mooc1.chaoxing.com/mooc-ans/work/phone/doHomeWork", forHTTPHeaderField: "Referer")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        let (data, _) = try await HTTPHelper.send(req, jar: jar, timeout: 20)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (obj["status"] as? Int) == 1 || (obj["status"] as? Bool) == true else {
            throw ChaoxingError.api("当前作业不支持重做或请求失败")
        }
    }

    // MARK: - HTML Parsers

    private static func extractInputOrVar(_ html: String, name: String) -> String? {
        if let v = URPClient.firstMatch(in: html, pattern: #"name=["']\#(name)["'][^>]*value=["']([^"']+)["']"#) { return v }
        if let v = URPClient.firstMatch(in: html, pattern: #"id=["']\#(name)["'][^>]*value=["']([^"']+)["']"#) { return v }
        if let v = URPClient.firstMatch(in: html, pattern: #"value=["']([^"']+)["'][^>]*(?:name|id)=["']\#(name)["']"#) { return v }
        if let v = URPClient.firstMatch(in: html, pattern: #"(?:var|let|const)?\s*\#(name)\s*=\s*["']([^"']+)["']"#) { return v }
        return nil
    }

    private static func parseHomeworkList(html: String, course: ChaoxingCourse, defaultCpi: String) -> [HomeworkItem] {
        guard let regex = try? NSRegularExpression(pattern: #"(?is)<li[^>]*goTask[^>]*>(.*?)</li>"#) else { return [] }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        var out: [HomeworkItem] = []

        for m in matches {
            guard let fullR = Range(m.range(at: 0), in: html) else { continue }
            let block = String(html[fullR])
            let dataUrl = (URPClient.firstMatch(in: block, pattern: #"data=["']([^"']+)["']"#)
                ?? URPClient.firstMatch(in: block, pattern: #"href=["']([^"']+)["']"#) ?? "")
                .replacingOccurrences(of: "&amp;", with: "&")

            let comps = URLComponents(string: dataUrl)
            let qMap = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            let workId = qMap["taskrefId"] ?? qMap["workId"] ?? qMap["workRelationId"] ?? ""
            guard !workId.isEmpty else { continue }
            let encTask = qMap["enc_task"] ?? qMap["enc"] ?? ""
            let answerId = qMap["answerId"] ?? qMap["workAnswerId"] ?? "0"
            let cpi = qMap["cpi"] ?? defaultCpi

            let title = URPClient.stripHTML(
                URPClient.firstMatch(in: block, pattern: #"(?is)<p[^>]*class=["'][^"']*overHidden[^"']*["'][^>]*>(.*?)</p>"#)
                ?? URPClient.firstMatch(in: block, pattern: #"(?is)<a[^>]*>(.*?)</a>"#)
                ?? "未命名作业"
            )
            let status = URPClient.firstMatch(in: block, pattern: #"(未提交|未完成|已完成|已提交|已批阅|待批阅|重做|已过期)"#) ?? "未知"
            let remain = URPClient.firstMatch(in: block, pattern: #"(剩余[^<\n]+|已过期|已结束)"#) ?? ""
            let kind = dataUrl.lowercased().contains("exam") ? "EXAM" : "HOMEWORK"

            out.append(HomeworkItem(
                workId: workId,
                courseId: qMap["courseId"] ?? course.courseId,
                classId: qMap["clazzId"] ?? qMap["classId"] ?? course.classId,
                courseName: course.name,
                title: title,
                status: status,
                remainingText: URPClient.stripHTML(remain),
                leftMinutes: parseRemainingMinutes(remain),
                kind: kind,
                cpi: cpi,
                answerId: answerId,
                encTask: encTask,
                dataUrl: dataUrl
            ))
        }
        return out
    }

    private static func parseRemainingMinutes(_ text: String) -> Int? {
        guard text.contains("剩余") else { return nil }
        var mins = 0
        if let d = URPClient.firstMatch(in: text, pattern: #"(\d+)\s*天"#).flatMap(Int.init) { mins += d * 1440 }
        if let h = URPClient.firstMatch(in: text, pattern: #"(\d+)\s*小时"#).flatMap(Int.init) { mins += h * 60 }
        if let m = URPClient.firstMatch(in: text, pattern: #"(\d+)\s*分"#).flatMap(Int.init) { mins += m }
        return mins > 0 ? mins : nil
    }

    private static func parseHomeworkDetail(html: String, pageURL: String, item: HomeworkItem) -> HomeworkDetail {
        let title = URPClient.stripHTML(URPClient.firstMatch(in: html, pattern: #"(?is)<title>(.*?)</title>"#) ?? item.title)
        let formAction = (URPClient.firstMatch(in: html, pattern: #"(?is)<form[^>]*action=["']([^"']*addStudentWorkNewWeb[^"']*)["']"#) ?? "")
            .replacingOccurrences(of: "&amp;", with: "&")

        // Collect hidden inputs
        var hiddenPairs: [(String, String)] = []
        var seenHidden = Set<String>()
        if let inputRegex = try? NSRegularExpression(pattern: #"(?is)<input\b[^>]*>"#) {
            for m in inputRegex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                guard let r = Range(m.range(at: 0), in: html) else { continue }
                let tag = String(html[r])
                let type = (URPClient.firstMatch(in: tag, pattern: #"type=["']([^"']+)["']"#) ?? "text").lowercased()
                if ["submit", "button", "file", "radio", "checkbox", "reset"].contains(type) { continue }
                guard let name = URPClient.firstMatch(in: tag, pattern: #"name=["']([^"']+)["']"#),
                      !seenHidden.contains(name) else { continue }
                let val = URPClient.firstMatch(in: tag, pattern: #"value=["']([^"']*)["']"#) ?? ""
                seenHidden.insert(name)
                hiddenPairs.append((name, val))
            }
        }
        let encWork = hiddenPairs.first(where: { $0.0 == "enc_work" })?.1 ?? ""
        let readOnly = title.contains("作业详情") || title.contains("查看详情") || html.contains("查看模式") || (formAction.isEmpty && encWork.isEmpty)

        // Upload URLs
        let imgPath = URPClient.firstMatch(in: html, pattern: #"UEDITOR_CONFIG\.imageUrl\s*=\s*["']([^"']+)["']"#) ?? ""
        let filePath = URPClient.firstMatch(in: html, pattern: #"UEDITOR_CONFIG\.fileUrl\s*=\s*["']([^"']+)["']"#) ?? ""
        let uploadImg = imgPath.isEmpty ? "" : (imgPath.hasPrefix("http") ? imgPath : "https://mooc1.chaoxing.com/upload-ans\(imgPath.hasPrefix("/") ? "" : "/")\(imgPath)")
        let uploadFile = filePath.isEmpty ? "" : (filePath.hasPrefix("http") ? filePath : "https://mooc1.chaoxing.com/upload-ans\(filePath.hasPrefix("/") ? "" : "/")\(filePath)")

        // Split question blocks by id="question(\d+)"
        var questions: [HomeworkQuestion] = []
        if let qRegex = try? NSRegularExpression(pattern: #"(?is)<div[^>]*id=["']question(\d+)["'][^>]*>"#) {
            let matches = qRegex.matches(in: html, range: NSRange(html.startIndex..., in: html))
            for idx in 0..<matches.count {
                let m = matches[idx]
                guard let qidR = Range(m.range(at: 1), in: html),
                      let startR = Range(m.range(at: 0), in: html) else { continue }
                let qid = String(html[qidR])
                let endIdx = (idx + 1 < matches.count)
                    ? (Range(matches[idx + 1].range(at: 0), in: html)?.lowerBound ?? html.endIndex)
                    : html.endIndex
                let chunk = String(html[startR.lowerBound..<endIdx])

                let typeValue = URPClient.firstMatch(in: chunk, pattern: #"name=["']answertype\#(qid)["'][^>]*value=["']([^"']+)["']"#)
                    ?? URPClient.firstMatch(in: chunk, pattern: #"value=["']([^"']+)["'][^>]*name=["']answertype\#(qid)["']"#)
                    ?? "4"
                let typeName = URPClient.stripHTML(URPClient.firstMatch(in: chunk, pattern: #"(?is)<span[^>]*class=["'][^"']*colorShallow[^"']*["'][^>]*>(.*?)</span>"#) ?? "")
                let qType: QuestionType
                switch typeValue {
                case "0": qType = .single
                case "1": qType = .multi
                case "2", "9", "10": qType = .fill
                case "3": qType = .judge
                case "15", "19": qType = .group
                default: qType = typeName.contains("填空") ? .fill : .essay
                }

                let stemRaw = URPClient.firstMatch(in: chunk, pattern: #"(?is)<h3[^>]*class=["'][^"']*mark_name[^"']*["'][^>]*>(.*?)</h3>"#)
                    ?? URPClient.firstMatch(in: chunk, pattern: #"(?is)<div[^>]*class=["'][^"']*qtContent[^"']*["'][^>]*>(.*?)</div>"#)
                    ?? ""
                let stem = URPClient.stripHTML(stemRaw)
                let score = URPClient.firstMatch(in: chunk, pattern: #"(\d+(?:\.\d+)?)\s*分"#) ?? ""

                // Options
                var options: [HomeworkOption] = []
                if let optRegex = try? NSRegularExpression(pattern: #"(?is)<div[^>]*class=["'][^"']*answerBg[^"']*["'][^>]*>(.*?)</div>\s*</div>"#) {
                    for om in optRegex.matches(in: chunk, range: NSRange(chunk.startIndex..., in: chunk)) {
                        if let or = Range(om.range(at: 0), in: chunk) {
                            let oBlock = String(chunk[or])
                            let key = URPClient.stripHTML(URPClient.firstMatch(in: oBlock, pattern: #"(?is)<span[^>]*class=["'][^"']*num_option[^"']*["'][^>]*>(.*?)</span>"#) ?? "")
                            let text = URPClient.stripHTML(URPClient.firstMatch(in: oBlock, pattern: #"(?is)<div[^>]*class=["'][^"']*answer_p[^"']*["'][^>]*>(.*?)</div>"#) ?? "")
                            if !key.isEmpty { options.append(HomeworkOption(key: key, text: text)) }
                        }
                    }
                }
                if options.isEmpty && (qType == .single || qType == .multi || qType == .judge) {
                    if qType == .judge {
                        options = [HomeworkOption(key: "true", text: "对"), HomeworkOption(key: "false", text: "错")]
                    } else if let liRegex = try? NSRegularExpression(pattern: #"(?is)<li[^>]*>(.*?)</li>"#) {
                        for lm in liRegex.matches(in: chunk, range: NSRange(chunk.startIndex..., in: chunk)) {
                            if let lr = Range(lm.range(at: 1), in: chunk) {
                                let txt = URPClient.stripHTML(String(chunk[lr]))
                                if let first = txt.first, first >= "A" && first <= "H" {
                                    let rest = String(txt.dropFirst()).trimmingCharacters(in: CharacterSet(charactersIn: ".、:： "))
                                    options.append(HomeworkOption(key: String(first), text: rest))
                                }
                            }
                        }
                    }
                }

                // Existing answer
                var existing = URPClient.firstMatch(in: chunk, pattern: #"id=["']answer\#(qid)["'][^>]*value=["']([^"']*)["']"#) ?? ""
                if existing.isEmpty {
                    let ta = URPClient.firstMatch(in: chunk, pattern: #"(?is)<textarea[^>]*id=["']answer\#(qid)["'][^>]*>(.*?)</textarea>"#)
                        ?? URPClient.firstMatch(in: chunk, pattern: #"(?is)<dd[^>]*class=["'][^"']*stuAnswerContent[^"']*["'][^>]*>(.*?)</dd>"#)
                        ?? ""
                    existing = URPClient.stripHTML(ta)
                }

                // Editor fields
                var editorFields: [String] = []
                if let edRegex = try? NSRegularExpression(pattern: #"(?:id|name)=["'](answerEditor\#(qid)\d*|answer\#(qid)\d+)["']"#) {
                    for em in edRegex.matches(in: chunk, range: NSRange(chunk.startIndex..., in: chunk)) {
                        if let er = Range(em.range(at: 1), in: chunk) {
                            let f = String(chunk[er])
                            if !editorFields.contains(f) { editorFields.append(f) }
                        }
                    }
                }

                // Images in answer
                var imgs: [String] = []
                if let imgRegex = try? NSRegularExpression(pattern: #"(?is)<img[^>]*src=["']([^"']+)["']"#) {
                    for im in imgRegex.matches(in: chunk, range: NSRange(chunk.startIndex..., in: chunk)) {
                        if let ir = Range(im.range(at: 1), in: chunk) {
                            let src = String(chunk[ir])
                            if src.hasPrefix("http") { imgs.append(src) }
                        }
                    }
                }

                questions.append(HomeworkQuestion(
                    qid: qid,
                    index: idx + 1,
                    typeValue: typeValue,
                    type: qType,
                    typeName: typeName.isEmpty ? qType.rawValue : typeName,
                    stem: stem.isEmpty ? "第 \(idx + 1) 题" : stem,
                    score: score,
                    options: options,
                    existingAnswer: existing,
                    editorFields: editorFields,
                    answerImages: imgs
                ))
            }
        }

        return HomeworkDetail(
            pageUrl: pageURL,
            title: title,
            readOnly: readOnly,
            formAction: formAction,
            encWork: encWork,
            hiddenPairs: hiddenPairs,
            questions: questions,
            uploadImageUrl: uploadImg,
            uploadFileUrl: uploadFile,
            courseId: item.courseId,
            classId: item.classId,
            cpi: item.cpi,
            workId: item.workId,
            answerId: item.answerId
        )
    }
}
