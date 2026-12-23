import Foundation

enum URPError: LocalizedError {
    case invalidURL
    case badCaptcha
    case badCredentials
    case needLogin
    case network(String)
    case parse(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "教务系统地址无效"
        case .badCaptcha: return "验证码错误，请重试"
        case .badCredentials: return "学号或密码错误，请核对后重试"
        case .needLogin: return "教务登录态已失效，请重新登录"
        case .network(let m): return m
        case .parse(let m): return m
        }
    }
}

struct URPCaptchaChallenge {
    let imageData: Data
    let tokenValue: String
    let effectiveBaseURL: String
}

/// Complete Swift port of `urp_bridge.py` + `captcha_ocr.py` for TGU (`https://jwxs.tiangong.edu.cn`).
final class URPClient {
    static let defaultBaseURL = "https://jwxs.tiangong.edu.cn"
    private static let ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    var baseURL: String
    let jar: PersistentCookieJar
    private(set) var lastCaptchaChallenge: URPCaptchaChallenge?

    init(baseURL: String = URPClient.defaultBaseURL, scopeKey: String? = nil) {
        let normalized = URPClient.normalizeBaseURL(baseURL)
        self.baseURL = normalized
        let jarKey = scopeKey ?? URPClient.hostKey(for: normalized)
        let hash = String(CryptoHelper.md5Hex(jarKey).prefix(16))
        // CRITICAL: forceRootPath = true so /img/captcha.jpg's JSESSIONID applies to /j_spring_security_check
        self.jar = PersistentCookieJar(filename: "urp_\(hash).json", forceRootPath: true)
    }

    static func normalizeBaseURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return defaultBaseURL }
        if !s.hasPrefix("http://") && !s.hasPrefix("https://") {
            s = "https://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    static func hostKey(for normalizedBaseURL: String) -> String {
        if let url = URL(string: normalizedBaseURL), let host = url.host, !host.isEmpty {
            if let port = url.port {
                return "\(host.lowercased()):\(port)"
            }
            return host.lowercased()
        }
        return normalizedBaseURL
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .lowercased()
    }

    static func toggledSchemeURL(_ urlString: String) -> String? {
        if urlString.hasPrefix("https://") {
            return "http://" + urlString.dropFirst("https://".count)
        }
        if urlString.hasPrefix("http://") {
            return "https://" + urlString.dropFirst("http://".count)
        }
        return nil
    }

    private static func isFallbackHTTPStatus(_ code: Int) -> Bool {
        code == 502 || code == 503 || code == 504
    }

    private static func isSchemeRedirectStatus(_ code: Int) -> Bool {
        code == 301 || code == 302 || code == 307 || code == 308
    }

    /// Detects a same-host, same-path HTTP <-> HTTPS redirect (e.g. 301 http:// -> https://)
    /// while ignoring application-level redirects such as 302 -> /gotoLogin or /login?errorCode=...
    static func schemeRedirectBase(from response: HTTPURLResponse, requestURL: URL?) -> String? {
        guard isSchemeRedirectStatus(response.statusCode),
              let reqURL = requestURL,
              let rawLocation = response.value(forHTTPHeaderField: "Location")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawLocation.isEmpty,
              let targetURL = URL(string: rawLocation, relativeTo: reqURL)?.absoluteURL,
              let reqScheme = reqURL.scheme?.lowercased(),
              let targetScheme = targetURL.scheme?.lowercased(),
              reqScheme != targetScheme,
              (reqScheme == "http" && targetScheme == "https") || (reqScheme == "https" && targetScheme == "http"),
              let reqHost = reqURL.host?.lowercased(),
              let targetHost = targetURL.host?.lowercased(),
              reqHost == targetHost else {
            return nil
        }

        let reqPath = reqURL.path.isEmpty ? "/" : reqURL.path
        let targetPath = targetURL.path.isEmpty ? "/" : targetURL.path
        guard reqPath == targetPath, reqURL.query == targetURL.query else {
            return nil
        }

        let targetPort = targetURL.port
        let isDefaultPort = (targetScheme == "http" && targetPort == 80) || (targetScheme == "https" && targetPort == 443)
        if let port = targetPort, !isDefaultPort {
            return "\(targetScheme)://\(targetHost):\(port)"
        }
        return "\(targetScheme)://\(targetHost)"
    }

    private static func propagateCancellation(_ error: Error) throws {
        try Task.checkCancellation()
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            throw CancellationError()
        }
    }

    /// Sends a request against `self.baseURL`. On HTTP 502/503/504, same-path HTTP<->HTTPS redirect
    /// (301/302/307/308), or transport/TLS error, flips `https://` <-> `http://`, updates
    /// `self.baseURL` if the alternate scheme works, and retries once.
    private func sendWithSchemeFallback(
        allowRedirects: Bool,
        timeout: TimeInterval,
        clearJarOnRetry: Bool = false,
        buildRequest: (String) throws -> URLRequest
    ) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let primaryBase = self.baseURL
        let primaryReq = try buildRequest(primaryBase)
        var primaryError: Error?
        var primaryResult: (Data, HTTPURLResponse)?
        var preferredFallbackBase: String?

        do {
            let (data, http) = try await HTTPHelper.send(primaryReq, jar: jar, allowRedirects: allowRedirects, timeout: timeout)
            try Task.checkCancellation()
            if let redirectBase = Self.schemeRedirectBase(from: http, requestURL: primaryReq.url) {
                preferredFallbackBase = redirectBase
                primaryResult = (data, http)
            } else if !Self.isFallbackHTTPStatus(http.statusCode) {
                if allowRedirects,
                   primaryBase.hasPrefix("http://"),
                   let finalURL = http.url,
                   finalURL.scheme?.lowercased() == "https",
                   let reqHost = primaryReq.url?.host?.lowercased(),
                   finalURL.host?.lowercased() == reqHost {
                    let portPart = (finalURL.port != nil && finalURL.port != 443) ? ":\(finalURL.port!)" : ""
                    self.baseURL = "https://\(reqHost)\(portPart)"
                }
                return (data, http)
            } else {
                primaryResult = (data, http)
            }
        } catch {
            try Self.propagateCancellation(error)
            if error is URPError { throw error }
            primaryError = error
        }

        guard let fallbackBase = preferredFallbackBase ?? Self.toggledSchemeURL(primaryBase) else {
            if let res = primaryResult { return res }
            throw primaryError ?? URPError.invalidURL
        }

        try Task.checkCancellation()
        if clearJarOnRetry {
            jar.clear()
        }
        let fallbackReq = try buildRequest(fallbackBase)
        do {
            let (data, http) = try await HTTPHelper.send(fallbackReq, jar: jar, allowRedirects: allowRedirects, timeout: timeout)
            try Task.checkCancellation()
            if !Self.isFallbackHTTPStatus(http.statusCode),
               Self.schemeRedirectBase(from: http, requestURL: fallbackReq.url) == nil {
                self.baseURL = fallbackBase
                return (data, http)
            }
            return primaryResult ?? (data, http)
        } catch {
            try Self.propagateCancellation(error)
            if let res = primaryResult { return res }
            throw primaryError ?? error
        }
    }

    // MARK: - Captcha + Login (CRITICAL ORDER: GET /img/captcha.jpg -> GET /login -> POST /j_spring_security_check)

    func fetchCaptcha() async throws -> URPCaptchaChallenge {
        try Task.checkCancellation()
        jar.clear()
        lastCaptchaChallenge = nil

        // Step 1: GET /img/captcha.jpg (establishes JSESSIONID & binds captcha; auto-falls back between http/https on 502/503/504 or TLS error)
        let (capData, capResp) = try await sendWithSchemeFallback(
            allowRedirects: false,
            timeout: 10,
            clearJarOnRetry: true
        ) { base in
            guard let capURL = URL(string: "\(base)/img/captcha.jpg") else {
                throw URPError.invalidURL
            }
            var capReq = URLRequest(url: capURL)
            capReq.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
            capReq.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
            capReq.setValue("\(base)/login", forHTTPHeaderField: "Referer")
            return capReq
        }
        guard capResp.statusCode == 200, !capData.isEmpty else {
            throw URPError.network("获取验证码失败（HTTP \(capResp.statusCode)）")
        }

        try Task.checkCancellation()

        // Step 2: GET /login on the confirmed working baseURL (extract hidden tokenValue without invalidating captcha)
        guard let loginURL = URL(string: "\(baseURL)/login") else {
            throw URPError.invalidURL
        }
        var loginReq = URLRequest(url: loginURL)
        loginReq.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
        loginReq.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        let (loginData, _) = try await HTTPHelper.send(loginReq, jar: jar, allowRedirects: true, timeout: 10)
        let html = String(data: loginData, encoding: .utf8) ?? ""
        let token = Self.firstMatch(in: html, pattern: #"id=["']tokenValue["'][^>]*value=["']([^"']*)["']"#)
            ?? Self.firstMatch(in: html, pattern: #"name=["']tokenValue["'][^>]*value=["']([^"']*)["']"#)
            ?? ""

        let challenge = URPCaptchaChallenge(imageData: capData, tokenValue: token, effectiveBaseURL: baseURL)
        lastCaptchaChallenge = challenge
        return challenge
    }

    func login(account: String, password: String, captcha: String, tokenValue: String) async throws {
        try Task.checkCancellation()
        // Submitting consumes the active captcha on URP
        lastCaptchaChallenge = nil
        let hashed = CryptoHelper.urpPasswordHash(password)
        let formBody = HTTPHelper.formEncode([
            ("j_username", account.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("j_password", hashed),
            ("j_captcha", captcha.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("lang", "zh"),
            ("tokenValue", tokenValue)
        ])

        let (data, http) = try await sendWithSchemeFallback(
            allowRedirects: false,
            timeout: 15,
            clearJarOnRetry: false
        ) { base in
            guard let url = URL(string: "\(base)/j_spring_security_check") else {
                throw URPError.invalidURL
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
            req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
            req.setValue("\(base)/login", forHTTPHeaderField: "Referer")
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = formBody
            return req
        }
        let location = (http.value(forHTTPHeaderField: "Location") ?? "").lowercased()
        let body = String(data: data, encoding: .utf8) ?? ""

        if location.contains("badcaptcha") || body.lowercased().contains("badcaptcha") {
            throw URPError.badCaptcha
        }
        if location.contains("badcredentials") || body.lowercased().contains("badcredentials") {
            throw URPError.badCredentials
        }
        if location.contains("gotologin") {
            throw URPError.needLogin
        }
        if [301, 302, 303].contains(http.statusCode), !location.isEmpty,
           !location.contains("j_spring_security_check") {
            return
        }
        if http.statusCode == 200 && !body.contains("j_spring_security_check") {
            return
        }
        throw URPError.network("登录未通过（HTTP \(http.statusCode)）")
    }

    /// Auto-login loop using remote OCR (up to `maxTry` attempts).
    /// Aborts immediately on `badCredentials`, cancellation, or unreachable/timed-out OCR.
    func loginAuto(
        account: String,
        password: String,
        ocrBase: String,
        ocrToken: String,
        maxTry: Int = 3,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) async throws {
        let attempts = max(1, maxTry)
        var lastError: Error = URPError.badCaptcha
        for attempt in 1...attempts {
            try Task.checkCancellation()
            onProgress?("第 \(attempt)/\(attempts) 次：拉取验证码...")
            let challenge = try await fetchCaptcha()

            try Task.checkCancellation()
            onProgress?("第 \(attempt)/\(attempts) 次：远程识别验证码...")
            guard let guess = await recognizeCaptcha(imageData: challenge.imageData, ocrBase: ocrBase, ocrToken: ocrToken),
                  !guess.isEmpty else {
                try Task.checkCancellation()
                throw URPError.network("远程验证码识别超时或不可达，已切换为手动输入")
            }

            try Task.checkCancellation()
            onProgress?("第 \(attempt)/\(attempts) 次：提交登录...")
            do {
                try await login(account: account, password: password, captcha: guess, tokenValue: challenge.tokenValue)
                try Task.checkCancellation()
                onProgress?("验证登录会话...")
                if try await isSessionAlive() {
                    return
                }
                lastError = URPError.needLogin
            } catch is CancellationError {
                throw CancellationError()
            } catch URPError.badCredentials {
                throw URPError.badCredentials
            } catch URPError.badCaptcha {
                lastError = URPError.badCaptcha
                continue
            } catch {
                throw error
            }
        }
        throw lastError
    }

    func isSessionAlive() async throws -> Bool {
        let (data, http) = try await sendWithSchemeFallback(allowRedirects: false, timeout: 15) { base in
            guard let url = URL(string: "\(base)/student/courseSelect/thisSemesterCurriculum/ajaxStudentSchedule/callback") else {
                throw URPError.invalidURL
            }
            var req = URLRequest(url: url)
            req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            req.setValue("\(base)/student/courseSelect/thisSemesterCurriculum/index", forHTTPHeaderField: "Referer")
            return req
        }
        if Self.isFallbackHTTPStatus(http.statusCode) {
            throw URPError.network("教务系统暂时不可用（HTTP \(http.statusCode)）")
        }
        guard http.statusCode == 200,
              let text = String(data: data, encoding: .utf8) else { return false }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{")
    }

    // MARK: - Remote OCR Client (`captcha_ocr.py` + `ocr_probe.py`)

    func recognizeCaptcha(imageData: Data, ocrBase: String, ocrToken: String) async -> String? {
        if Task.isCancelled { return nil }
        let base = ocrBase.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !base.isEmpty, let url = URL(string: "\(base)/ocr") else { return nil }
        let payload: [String: Any] = ["image": imageData.base64EncodedString()]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(ocrToken, forHTTPHeaderField: "X-Token")
        req.setValue("tgu-captcha-client/1.0", forHTTPHeaderField: "User-Agent")
        req.httpBody = body

        if let (data, http) = try? await HTTPHelper.send(req, timeout: 7) {
            if http.statusCode == 401 { return nil }
            if http.statusCode == 200,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let guess = obj["guess"] as? String {
                let trimmed = guess.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    static func probeOCR(ocrBase: String, ocrToken: String) async -> OCRHealthStats {
        let base = ocrBase.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let healthURL = URL(string: "\(base)/health"),
              let statsURL = URL(string: "\(base)/stats") else {
            return OCRHealthStats(ok: false, samples: 0, ok4Rate: 0, autoAccuracy: 0, manualAccuracy: 0, message: "地址无效")
        }
        var ok = false
        var samples = 0
        var ok4Rate = 0.0
        var autoAcc = 0.0
        var manualAcc = 0.0

        var hReq = URLRequest(url: healthURL)
        hReq.setValue(ocrToken, forHTTPHeaderField: "X-Token")
        hReq.setValue("tgu-captcha-client/1.0", forHTTPHeaderField: "User-Agent")
        if let (d, r) = try? await HTTPHelper.send(hReq, timeout: 10), r.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            ok = (obj["ok"] as? Bool) ?? true
            samples = (obj["samples"] as? Int) ?? 0
        }

        var sReq = URLRequest(url: statsURL)
        sReq.setValue(ocrToken, forHTTPHeaderField: "X-Token")
        sReq.setValue("tgu-captcha-client/1.0", forHTTPHeaderField: "User-Agent")
        if let (d, r) = try? await HTTPHelper.send(sReq, timeout: 10), r.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            ok4Rate = (obj["ok4_rate"] as? Double) ?? 0
            if let total = obj["total_samples"] as? Int { samples = max(samples, total) }
            if let bySource = obj["by_source"] as? [String: Any] {
                if let auto = bySource["auto_login"] as? [String: Any] {
                    autoAcc = (auto["accuracy"] as? Double) ?? 0
                }
                if let manual = bySource["manual"] as? [String: Any] {
                    manualAcc = (manual["accuracy"] as? Double) ?? 0
                }
            }
        }
        return OCRHealthStats(
            ok: ok,
            samples: samples,
            ok4Rate: ok4Rate,
            autoAccuracy: autoAcc,
            manualAccuracy: manualAcc,
            message: ok ? "OCR 服务在线" : "无法连接远程 OCR 服务"
        )
    }

    // MARK: - Fetch Schedule

    func fetchSchedule(account: String) async throws -> CachedSchedule {
        let (data, http) = try await sendWithSchemeFallback(allowRedirects: false, timeout: 30) { base in
            guard let url = URL(string: "\(base)/student/courseSelect/thisSemesterCurriculum/ajaxStudentSchedule/callback") else {
                throw URPError.invalidURL
            }
            var req = URLRequest(url: url)
            req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            req.setValue("\(base)/student/courseSelect/thisSemesterCurriculum/index", forHTTPHeaderField: "Referer")
            return req
        }
        if Self.isFallbackHTTPStatus(http.statusCode) {
            throw URPError.network("教务系统暂时不可用（HTTP \(http.statusCode)）")
        }
        if [301, 302, 303].contains(http.statusCode) {
            throw URPError.needLogin
        }
        guard http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URPError.needLogin
        }

        var rawBlocks: [CourseBlock] = []
        var courseObjects: [[String: Any]] = []

        if let xkxx = root["xkxx"] as? [[String: Any]] {
            for dict in xkxx {
                for (_, val) in dict {
                    if let courseObj = val as? [String: Any] {
                        courseObjects.append(courseObj)
                    }
                }
            }
        }
        if courseObjects.isEmpty, let dateList = root["dateList"] as? [[String: Any]] {
            for item in dateList {
                if let list = item["selectCourseList"] as? [[String: Any]] {
                    courseObjects.append(contentsOf: list)
                }
            }
        }

        for obj in courseObjects {
            let outerName = Self.str(obj["courseName"]) ?? Self.str(obj["coureName"]) ?? Self.str(obj["course_name"]) ?? ""
            let outerTeacher = (Self.str(obj["attendClassTeacher"]) ?? Self.str(obj["courseTeacher"]) ?? "")
                .replacingOccurrences(of: "*", with: " ")
                .trimmingCharacters(in: .whitespaces)
            let outerSkzcs = Self.str(obj["skzcs"]) ?? ""
            guard let slots = obj["timeAndPlaceList"] as? [[String: Any]], !slots.isEmpty else { continue }

            for slot in slots {
                let name = Self.str(slot["coureName"]) ?? Self.str(slot["courseName"]) ?? outerName
                guard !name.isEmpty else { continue }

                let day = Self.int(slot["classDay"]) ?? Self.int(slot["weekDay"]) ?? Self.int(slot["dayOfWeek"]) ?? 1
                let start = Self.int(slot["classSessions"]) ?? Self.int(slot["startUnit"]) ?? Self.int(slot["startSection"]) ?? 1
                let span = max(1, Self.int(slot["continuingSession"]) ?? Self.int(slot["continuingSessions"]) ?? Self.int(slot["step"]) ?? 1)
                let end = start + span - 1

                let classWeek = Self.str(slot["classWeek"]) ?? ""
                let weekDesc = Self.str(slot["weekDescription"]) ?? outerSkzcs
                var weeks = Self.parseWeekBitmap(classWeek)
                if weeks.isEmpty {
                    weeks = Self.parseWeeksText(weekDesc)
                }

                let building = Self.str(slot["teachingBuildingName"]) ?? ""
                let room = Self.str(slot["classroomName"]) ?? ""
                let place: String
                if !building.isEmpty && !room.isEmpty {
                    place = room.hasPrefix(building) ? room : "\(building)\(room)"
                } else {
                    place = building.isEmpty ? room : building
                }

                let slotTeacher = (Self.str(slot["courseTeacher"]) ?? "")
                    .replacingOccurrences(of: "*", with: " ")
                    .trimmingCharacters(in: .whitespaces)
                let teacher = slotTeacher.isEmpty ? outerTeacher : slotTeacher
                let campus = Self.str(slot["campusName"]) ?? ""

                rawBlocks.append(CourseBlock(
                    name: name,
                    place: place,
                    teacher: teacher,
                    campus: campus,
                    dayOfWeek: min(7, max(1, day)),
                    startPeriod: max(1, start),
                    endPeriod: max(start, end),
                    weeks: weeks,
                    weeksText: weekDesc
                ))
            }
        }

        let merged = CourseMerge.normalizeAndMerge(rawBlocks)
        let term = TermCalculator.autoTerm()
        let student = StudentInfo(name: "", studentId: account)
        return CachedSchedule(
            xnm: term.xnm,
            term: term.term,
            fetchedAt: Int64(Date().timeIntervalSince1970 * 1000),
            student: student,
            courses: merged,
            baseUrl: baseURL
        )
    }

    // MARK: - Fetch Scores (Two-step dynamic callback)

    func fetchScores() async throws -> [ScoreItem] {
        let indexPaths = [
            "/student/integratedQuery/scoreQuery/allPassingScores/index",
            "/student/integratedQuery/scoreQuery/schemeScores/index",
            "/student/integratedQuery/scoreQuery/thisTermScores/index"
        ]

        var lastError: Error = URPError.parse("未能获取到成绩接口")
        for indexPath in indexPaths {
            let (data, http) = try await sendWithSchemeFallback(allowRedirects: true, timeout: 25) { base in
                guard let indexURL = URL(string: "\(base)\(indexPath)") else {
                    throw URPError.invalidURL
                }
                var req = URLRequest(url: indexURL)
                req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
                req.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
                req.setValue("\(base)/index", forHTTPHeaderField: "Referer")
                return req
            }
            if Self.isFallbackHTTPStatus(http.statusCode) {
                lastError = URPError.network("教务系统暂时不可用（HTTP \(http.statusCode)）")
                continue
            }
            let finalURL = http.url?.absoluteString.lowercased() ?? ""
            let html = String(data: data, encoding: .utf8) ?? ""
            if finalURL.contains("/login") || finalURL.contains("gotologin")
                || html.contains("j_spring_security_check") || html.contains("j_captcha") {
                throw URPError.needLogin
            }

            let callbackPath = Self.firstMatch(in: html, pattern: #"var\s+url\s*=\s*["']([^"']*?callback[^"']*)["']"#)
                ?? Self.firstMatch(in: html, pattern: #"["'](/student/[^"']*?/callback)["']"#)

            guard let cbPath = callbackPath, !cbPath.isEmpty else {
                // Maybe HTML already contains score table
                let htmlScores = Self.parseScoreHTMLTable(html)
                if !htmlScores.isEmpty { return htmlScores }
                continue
            }

            do {
                let (cbData, cbHttp) = try await sendWithSchemeFallback(allowRedirects: false, timeout: 30) { base in
                    let cbURLStr: String
                    if cbPath.hasPrefix("http://") || cbPath.hasPrefix("https://") {
                        cbURLStr = cbPath
                    } else {
                        cbURLStr = "\(base)\(cbPath.hasPrefix("/") ? "" : "/")\(cbPath)"
                    }
                    guard let cbURL = URL(string: cbURLStr) else {
                        throw URPError.invalidURL
                    }
                    var cbReq = URLRequest(url: cbURL)
                    cbReq.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
                    cbReq.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
                    cbReq.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
                    cbReq.setValue("\(base)\(indexPath)", forHTTPHeaderField: "Referer")
                    return cbReq
                }
                if [301, 302, 303].contains(cbHttp.statusCode) { throw URPError.needLogin }
                let items = Self.parseScorePayload(cbData)
                if !items.isEmpty { return items }
            } catch URPError.needLogin {
                throw URPError.needLogin
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - Fetch Exams (URP #timeline-1 widget-box cards + HTML Table + /examPlan/detail JSON)

    func fetchExams() async throws -> [ExamItem] {
        let primaryPath = "/student/examinationManagement/examPlan/index"
        let (data, http) = try await sendWithSchemeFallback(allowRedirects: true, timeout: 25) { base in
            guard let url = URL(string: "\(base)\(primaryPath)") else {
                throw URPError.invalidURL
            }
            var req = URLRequest(url: url)
            req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
            req.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
            req.setValue("\(base)/index", forHTTPHeaderField: "Referer")
            return req
        }
        if Self.isFallbackHTTPStatus(http.statusCode) {
            throw URPError.network("教务系统暂时不可用（HTTP \(http.statusCode)）")
        }
        let finalURL = http.url?.absoluteString.lowercased() ?? ""
        let html = String(data: data, encoding: .utf8) ?? ""
        if finalURL.contains("/login") || finalURL.contains("gotologin") || html.contains("j_spring_security_check") {
            throw URPError.needLogin
        }

        // 1. Direct HTML parsing: #timeline-1 / .widget-box cards (new-URP standard) or <table>
        let directItems = Self.parseExamHTML(html)
        if !directItems.isEmpty {
            return directItems
        }

        // 2. Dynamic AJAX callback embedded in page JS (if any)
        if let cbPath = Self.firstMatch(in: html, pattern: #"var\s+url\s*=\s*["']([^"']*?(?:callback|queryExam|examPlan/detail)[^"']*)["']"#)
            ?? Self.firstMatch(in: html, pattern: #"["'](/student/examinationManagement/[^"']*?(?:callback|queryExamPlanData)[^"']*)["']"#),
           !cbPath.isEmpty {
            if let (cbData, cbHttp) = try? await sendWithSchemeFallback(allowRedirects: false, timeout: 20, buildRequest: { base in
                let cbURLStr = (cbPath.hasPrefix("http://") || cbPath.hasPrefix("https://"))
                    ? cbPath
                    : "\(base)\(cbPath.hasPrefix("/") ? "" : "/")\(cbPath)"
                guard let cbURL = URL(string: cbURLStr) else { throw URPError.invalidURL }
                var req = URLRequest(url: cbURL)
                req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
                req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
                req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
                req.setValue("\(base)\(primaryPath)", forHTTPHeaderField: "Referer")
                return req
            }), cbHttp.statusCode == 200 {
                let cbItems = Self.parseExamJSON(cbData)
                if !cbItems.isEmpty { return cbItems }
                if let cbHTML = String(data: cbData, encoding: .utf8) {
                    let parsed = Self.parseExamHTML(cbHTML)
                    if !parsed.isEmpty { return parsed }
                }
            }
        }

        // 3. Fallback: FullCalendar JSON endpoint /student/examinationManagement/examPlan/detail
        let now = Date()
        let cal = Calendar(identifier: .gregorian)
        let startDate = cal.date(byAdding: .day, value: -30, to: now) ?? now
        let endDate = cal.date(byAdding: .day, value: 180, to: now) ?? now
        let fmt = DateFormatters.isoDay
        let ts = Int64(now.timeIntervalSince1970 * 1000)
        let detailPath = "/student/examinationManagement/examPlan/detail?start=\(fmt.string(from: startDate))&end=\(fmt.string(from: endDate))&_=\(ts)"
        if let (detailData, detailHttp) = try? await sendWithSchemeFallback(allowRedirects: false, timeout: 20, buildRequest: { base in
            guard let url = URL(string: "\(base)\(detailPath)") else { throw URPError.invalidURL }
            var req = URLRequest(url: url)
            req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
            req.setValue("\(base)\(primaryPath)", forHTTPHeaderField: "Referer")
            return req
        }), detailHttp.statusCode == 200 {
            let detailItems = Self.parseExamJSON(detailData)
            if !detailItems.isEmpty { return detailItems }
        }

        return []
    }

    // MARK: - Free Classrooms (天工大 URP 空闲教室)

    /// 快速拉取指定校区的教学楼列表（不含教室，无需先 POST 切校区）。
    func fetchFreeClassroomBuildings(campusNo: String) async throws -> [FreeBuilding] {
        let q = campusNo.trimmingCharacters(in: .whitespacesAndNewlines)
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? campusNo
        let path = "/student/teachingResources/freeClassroom/queryCodeTeaBuildingList?xqh=\(q)"
        let (data, http) = try await sendWithSchemeFallback(allowRedirects: true, timeout: 12) { base in
            guard let url = URL(string: "\(base)\(path)") else { throw URPError.invalidURL }
            var req = URLRequest(url: url)
            req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
            req.setValue("\(base)/student/teachingResources/freeClassroom/index", forHTTPHeaderField: "Referer")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            return req
        }
        let finalURL = http.url?.absoluteString.lowercased() ?? ""
        let text = String(data: data, encoding: .utf8) ?? ""
        if finalURL.contains("/login") || finalURL.contains("gotologin")
            || text.contains("j_spring_security_check") || text.contains("j_captcha") {
            throw URPError.needLogin
        }
        guard http.statusCode == 200,
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw URPError.parse("获取教学楼列表失败（HTTP \(http.statusCode)）")
        }
        var seen = Set<String>()
        var result: [FreeBuilding] = []
        for item in arr {
            let ident = (item["id"] as? [String: Any]) ?? [:]
            let bno = Self.str(ident["teachingBuildingNumber"]) ?? Self.str(item["teachingBuildingNumber"]) ?? ""
            guard !bno.isEmpty, !seen.contains(bno) else { continue }
            seen.insert(bno)
            let bname = Self.str(item["teachingBuildingName"]) ?? "教学楼 \(bno)"
            result.append(FreeBuilding(no: bno, name: bname, rooms: []))
        }
        return result
    }

    /// 查询指定校区、日期偏移（0=今天 1=明天 2=后天）、节次（如 "1,2"）的空闲教室。
    /// `buildingNo` 非空时只查该栋教学楼（服务端通过 POST position=<campusNo>_<buildingNo> 生效）。
    func fetchFreeClassrooms(
        campusNo: String,
        campusName: String,
        sections: String,
        dayplus: Int,
        needSwitch: Bool = true,
        buildingNo: String = ""
    ) async throws -> FreeClassroomResult {
        let sec = sections.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "1,2" : sections.trimmingCharacters(in: .whitespacesAndNewlines)
        let bNo = buildingNo.trimmingCharacters(in: .whitespacesAndNewlines)
        let pos = "\(campusNo.trimmingCharacters(in: .whitespaces))_\(bNo.isEmpty ? "n" : bNo)"

        func postSwitch() async throws {
            let (_, http) = try await sendWithSchemeFallback(allowRedirects: true, timeout: 15) { base in
                guard let url = URL(string: "\(base)/student/teachingResources/freeClassroom/today") else {
                    throw URPError.invalidURL
                }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
                req.setValue("\(base)/student/teachingResources/freeClassroom/index", forHTTPHeaderField: "Referer")
                req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                req.httpBody = HTTPHelper.formEncode([
                    ("position", pos),
                    ("xqm", campusName.trimmingCharacters(in: .whitespaces))
                ])
                return req
            }
            if (http.url?.absoluteString.lowercased() ?? "").contains("/login") {
                throw URPError.needLogin
            }
        }

        func getData() async throws -> [String: Any] {
            let path = "/student/teachingResources/freeClassroom/today/\(sec)?dayplus=\(dayplus)"
            let (data, http) = try await sendWithSchemeFallback(allowRedirects: true, timeout: 15) { base in
                guard let url = URL(string: "\(base)\(path)") else { throw URPError.invalidURL }
                var req = URLRequest(url: url)
                req.setValue(Self.ua, forHTTPHeaderField: "User-Agent")
                req.setValue("\(base)/student/teachingResources/freeClassroom/index", forHTTPHeaderField: "Referer")
                req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
                return req
            }
            let finalURL = http.url?.absoluteString.lowercased() ?? ""
            let text = String(data: data, encoding: .utf8) ?? ""
            if finalURL.contains("/login") || finalURL.contains("gotologin")
                || text.contains("j_spring_security_check") || text.contains("j_captcha") {
                throw URPError.needLogin
            }
            guard http.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  obj["spareroomObjList"] != nil else {
                throw URPError.parse("空闲教室数据格式异常（HTTP \(http.statusCode)）")
            }
            return obj
        }

        if needSwitch || !bNo.isEmpty {
            try await postSwitch()
        }
        var obj = try await getData()

        // 每次 GET 校验 curxqm 是否与目标校区一致，防止被其它页面改掉会话校区
        let curName = (obj["curxqm"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        if !campusName.isEmpty && !curName.isEmpty && !Self.campusNameMatches(curName, campusName) {
            try await postSwitch()
            obj = try await getData()
        }

        let arr = (obj["spareroomObjList"] as? [[String: Any]]) ?? []
        var buildings: [FreeBuilding] = []
        for b in arr {
            let rArr = (b["claroom"] as? [[String: Any]]) ?? []
            let rooms = rArr.compactMap { r -> FreeRoom? in
                let name = Self.str(r["classroom"]) ?? ""
                guard !name.isEmpty else { return nil }
                return FreeRoom(
                    classroom: name,
                    seats: Self.str(r["classNumberOfSeats"]) ?? "",
                    floor: Self.str(r["szlc"]) ?? ""
                )
            }
            let sortedRooms = Self.sortFreeRooms(rooms)
            if !sortedRooms.isEmpty {
                let no = Self.str(b["acmcBuilding"]) ?? ""
                let bname = Self.str(b["acmcBuildingName"]) ?? (no.isEmpty ? "教学楼" : "楼栋 \(no)")
                buildings.append(FreeBuilding(no: no, name: bname, rooms: sortedRooms))
            }
        }
        let resolvedCampus = (obj["curxqm"] as? String)?.trimmingCharacters(in: .whitespaces)
        return FreeClassroomResult(
            campusName: (resolvedCampus?.isEmpty == false ? resolvedCampus! : campusName),
            buildings: buildings,
            fetchedAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
    }

    static func sortFreeRooms(_ rooms: [FreeRoom]) -> [FreeRoom] {
        rooms.sorted { a, b in
            if a.zonePrefix != b.zonePrefix { return a.zonePrefix < b.zonePrefix }
            if a.floorNumber != b.floorNumber { return a.floorNumber < b.floorNumber }
            return a.classroom.localizedStandardCompare(b.classroom) == .orderedAscending
        }
    }

    private static func campusNameMatches(_ serverName: String, _ targetName: String) -> Bool {
        let s = serverName.replacingOccurrences(of: "校区", with: "").replacingOccurrences(of: "院", with: "")
        let t = targetName.replacingOccurrences(of: "校区", with: "").replacingOccurrences(of: "院", with: "")
        if s.isEmpty || t.isEmpty { return true }
        return s.contains(t) || t.contains(s)
    }

    // MARK: - Parsers

    static func parseWeekBitmap(_ bitmap: String) -> [Int] {
        let trimmed = bitmap.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0 == "0" || $0 == "1" }) else { return [] }
        var out: [Int] = []
        for (idx, ch) in trimmed.enumerated() where ch == "1" {
            out.append(idx + 1)
        }
        return out
    }

    static func parseWeeksText(_ text: String) -> [Int] {
        let clean = text.replacingOccurrences(of: "周", with: "")
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "；", with: ",")
            .replacingOccurrences(of: ";", with: ",")
        let isOdd = text.contains("单")
        let isEven = text.contains("双")
        var set = Set<Int>()
        for seg in clean.split(separator: ",") {
            let s = String(seg).trimmingCharacters(in: .whitespaces)
            let nums = Self.allMatches(in: s, pattern: #"\d+"#).compactMap(Int.init)
            if nums.count >= 2 && (s.contains("-") || s.contains("~") || s.contains("至")) {
                let a = min(nums[0], nums[1]), b = max(nums[0], nums[1])
                for w in a...min(b, 30) {
                    if isOdd && w % 2 == 0 { continue }
                    if isEven && w % 2 == 1 { continue }
                    set.insert(w)
                }
            } else if let n = nums.first, n >= 1 && n <= 30 {
                set.insert(n)
            }
        }
        return set.sorted()
    }

    private static func parseScorePayload(_ data: Data) -> [ScoreItem] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            if let html = String(data: data, encoding: .utf8) {
                return parseScoreHTMLTable(html)
            }
            return []
        }

        var items: [ScoreItem] = []

        if let dict = obj as? [String: Any], let lnList = dict["lnList"] as? [[String: Any]] {
            for group in lnList {
                let term = str(group["zxjxjhh"]) ?? str(group["term"]) ?? ""
                let cjList = (group["cjList"] as? [[String: Any]]) ?? []
                for row in cjList {
                    items.append(scoreFromRow(row, defaultTerm: term))
                }
            }
        } else if let arr = obj as? [[String: Any]] {
            for row in arr {
                if let cjList = row["cjList"] as? [[String: Any]] {
                    let term = str(row["zxjxjhh"]) ?? ""
                    for r in cjList { items.append(scoreFromRow(r, defaultTerm: term)) }
                } else {
                    items.append(scoreFromRow(row, defaultTerm: ""))
                }
            }
        } else if let dict = obj as? [String: Any] {
            let keys = ["rows", "data", "list", "result", "items", "xkxx"]
            for k in keys {
                if let arr = dict[k] as? [[String: Any]] {
                    for row in arr { items.append(scoreFromRow(row, defaultTerm: "")) }
                    break
                }
            }
        }

        return items.filter { !$0.course.isEmpty }
    }

    private static func scoreFromRow(_ row: [String: Any], defaultTerm: String) -> ScoreItem {
        let course = str(row["courseName"]) ?? str(row["kcmc"]) ?? str(row["coureName"]) ?? ""
        var score = str(row["cj"]) ?? str(row["zscj"]) ?? str(row["courseScore"]) ?? str(row["score"]) ?? ""
        if score.hasSuffix(".0") { score = String(score.dropLast(2)) }
        let credit = str(row["credit"]) ?? str(row["xf"]) ?? ""
        let gpa = str(row["gradePointScore"]) ?? str(row["jd"]) ?? str(row["gpa"]) ?? ""
        let nature = str(row["courseAttributeName"]) ?? str(row["kcsx"]) ?? str(row["coursePropertyName"]) ?? ""
        let teacher = (str(row["attendClassTeacher"]) ?? str(row["skjs"]) ?? "").replacingOccurrences(of: "*", with: " ").trimmingCharacters(in: .whitespaces)
        let term = str(row["term"]) ?? str(row["kksj"]) ?? str(row["zxjxjhh"]) ?? defaultTerm
        var code = str(row["kch"]) ?? str(row["courseNumber"]) ?? ""
        if code.isEmpty, let idDict = row["id"] as? [String: Any] {
            code = str(idDict["courseNumber"]) ?? ""
        }
        return ScoreItem(course: course, score: score, credit: credit, gpa: gpa, nature: nature, teacher: teacher, term: term, code: code)
    }

    private static func parseScoreHTMLTable(_ html: String) -> [ScoreItem] {
        let rows = extractHTMLTableRows(html)
        guard rows.count >= 2 else { return [] }
        var headerIdx = -1
        var colMap: [String: Int] = [:]
        for (i, r) in rows.prefix(6).enumerated() {
            var m: [String: Int] = [:]
            for (c, cell) in r.enumerated() {
                if cell.contains("课程名") || cell == "课程" { m["course"] = c }
                else if cell.contains("成绩") { m["score"] = c }
                else if cell.contains("学分") { m["credit"] = c }
                else if cell.contains("绩点") { m["gpa"] = c }
                else if cell.contains("属性") || cell.contains("性质") { m["nature"] = c }
                else if cell.contains("学期") { m["term"] = c }
            }
            if m["course"] != nil && m["score"] != nil {
                headerIdx = i; colMap = m; break
            }
        }
        guard headerIdx >= 0 else { return [] }
        var out: [ScoreItem] = []
        for r in rows.dropFirst(headerIdx + 1) {
            let course = colMap["course"].flatMap { $0 < r.count ? r[$0] : nil } ?? ""
            guard !course.isEmpty else { continue }
            out.append(ScoreItem(
                course: course,
                score: colMap["score"].flatMap { $0 < r.count ? r[$0] : nil } ?? "",
                credit: colMap["credit"].flatMap { $0 < r.count ? r[$0] : nil } ?? "",
                gpa: colMap["gpa"].flatMap { $0 < r.count ? r[$0] : nil } ?? "",
                nature: colMap["nature"].flatMap { $0 < r.count ? r[$0] : nil } ?? "",
                teacher: "",
                term: colMap["term"].flatMap { $0 < r.count ? r[$0] : nil } ?? "",
                code: ""
            ))
        }
        return out
    }

    static func parseExamHTML(_ html: String) -> [ExamItem] {
        let timelineItems = parseExamTimelineCards(html)
        if !timelineItems.isEmpty {
            return timelineItems
        }
        return parseExamTables(html)
    }

    /// Parses new-URP Bootstrap Ace `#timeline-1` / `.timeline-item` / `.widget-box` exam cards.
    static func parseExamTimelineCards(_ html: String) -> [ExamItem] {
        guard !html.isEmpty else { return [] }
        // Remove student-ID watermark overlays so they don't pollute card text
        var cleaned = html.replacingOccurrences(
            of: #"(?is)<div[^>]*class=["'][^"']*\bwatermark-text\b[^"']*["'][^>]*>.*?</div>"#,
            with: "",
            options: .regularExpression
        )
        cleaned = cleaned.replacingOccurrences(
            of: #"(?is)<div[^>]*class=["'][^"']*\bwatermark-container\b[^"']*["'][^>]*>.*?</div>\s*</div>"#,
            with: "",
            options: .regularExpression
        )

        let section: String
        if let tl1 = firstMatch(in: cleaned, pattern: #"(?is)<div[^>]*id=["']timeline-1["'][^>]*>(.*?)(?=<div[^>]*id=["']timeline-2["']|$)"#) {
            section = tl1
        } else {
            section = cleaned
        }

        let blocks: [String]
        let timelineStarts = matchStarts(in: section, pattern: #"(?is)<div[^>]*class=["'][^"']*\btimeline-item\b[^"']*["']"#)
        if !timelineStarts.isEmpty {
            blocks = sliceBlocks(section, starts: timelineStarts)
        } else {
            let widgetStarts = matchStarts(in: section, pattern: #"(?is)<div[^>]*class=["'][^"']*\bwidget-box\b[^"']*["']"#)
            blocks = sliceBlocks(section, starts: widgetStarts)
        }
        guard !blocks.isEmpty else { return [] }

        let emptyValues = Set(["无", "暂无", "未知", "-", "--", "——"])
        var out: [ExamItem] = []

        for block in blocks {
            var infoDate = ""
            if let infoHTML = firstMatch(in: block, pattern: #"(?is)<div[^>]*class=["'][^"']*\btimeline-info\b[^"']*["'][^>]*>(.*?)</div>"#) {
                if let ymd = firstGroups(in: infoHTML, pattern: #"(?<!\d)(20\d{2})(\d{2})(\d{2})(?!\d)"#), ymd.count >= 4 {
                    infoDate = "\(ymd[1])-\(ymd[2])-\(ymd[3])"
                } else if let ymd = firstGroups(in: infoHTML, pattern: #"(20\d{2})[-/.年](\d{1,2})[-/.月](\d{1,2})"#), ymd.count >= 4 {
                    infoDate = "\(ymd[1])-\(ymd[2])-\(ymd[3])"
                }
            }

            guard let rawTitleHTML = firstMatch(
                in: block,
                pattern: #"(?is)<(?:h[1-6]|div|span)[^>]*class=["'][^"']*\bwidget-title\b[^"']*["'][^>]*>(.*?)</(?:h[1-6]|div|span)>"#
            ) else { continue }
            let rawTitle = stripHTML(rawTitleHTML)
            guard !rawTitle.isEmpty else { continue }

            let cleanedCourse = rawTitle.replacingOccurrences(
                of: #"^[（(]\s*[A-Za-z0-9]+(?:\s*[-－]\s*[A-Za-z0-9]+)?\s*[）)]\s*"#,
                with: "",
                options: .regularExpression
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            let course = cleanedCourse.isEmpty ? rawTitle : cleanedCourse

            var bodyHTML = firstMatch(in: block, pattern: #"(?is)<div[^>]*class=["'][^"']*\bwidget-main\b[^"']*["'][^>]*>(.*)$"#) ?? block
            if let hRange = bodyHTML.range(of: #"(?i)<h[1-6]\b"#, options: .regularExpression) {
                bodyHTML = String(bodyHTML[..<hRange.lowerBound])
            }

            let lineBreakToken = "\u{001F}"
            let normalizedBreaks = bodyHTML.replacingOccurrences(
                of: #"(?i)</?br\s*/?>|</p>|</li>"#,
                with: lineBreakToken,
                options: .regularExpression
            )
            let rawLines = normalizedBreaks.components(separatedBy: lineBreakToken)

            var examName = ""
            var timeText = ""
            var place = ""
            var seat = ""
            var teacher = ""

            for rawLine in rawLines {
                let line = stripHTML(rawLine)
                guard !line.isEmpty else { continue }
                guard let kv = firstGroups(in: line, pattern: #"^([^:：]{1,16})[:：]\s*(.*)$"#), kv.count >= 3 else { continue }
                let key = kv[1].replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
                let val = kv[2].trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanVal = emptyValues.contains(val) ? "" : val

                if key.contains("考试名称") || key.contains("考试批次") || key == "场次" || key == "批次" {
                    if !cleanVal.isEmpty { examName = cleanVal }
                } else if key.contains("考试时间") || key.contains("考试日期") || key == "时间" {
                    if !cleanVal.isEmpty { timeText = cleanVal }
                } else if key.contains("地点") || key.contains("考场") || key.contains("教室") {
                    if !cleanVal.isEmpty { place = cleanVal }
                } else if key.contains("座位") || key == "座号" {
                    if !cleanVal.isEmpty { seat = cleanVal }
                } else if key.contains("教师") || key.contains("监考") {
                    if !cleanVal.isEmpty { teacher = cleanVal }
                }
            }

            if !infoDate.isEmpty {
                let hasFullDate = firstGroups(in: timeText, pattern: #"20\d{2}[-/.年]\d{1,2}[-/.月]\d{1,2}"#) != nil
                if timeText.isEmpty {
                    timeText = infoDate
                } else if !hasFullDate {
                    timeText = "\(infoDate) \(timeText)"
                }
            }

            if timeText.isEmpty && place.isEmpty && examName.isEmpty && seat.isEmpty {
                continue
            }

            out.append(ExamItem(
                course: course,
                timeText: timeText,
                place: place,
                seat: seat,
                name: examName,
                teacher: teacher,
                startAt: parseExamStartMs(timeText)
            ))
        }
        return out
    }

    private static func parseExamTables(_ html: String) -> [ExamItem] {
        let tables = extractHTMLTables(html)
        let aliases: [(String, [String])] = [
            ("course", ["课程名称", "考试科目", "课程", "科目"]),
            ("time", ["考试时间", "考试日期", "时间", "日期"]),
            ("place", ["考试地点", "考场", "地点", "教室"]),
            ("seat", ["座位号", "座位", "座号"]),
            ("name", ["考试名称", "考试批次", "场次", "批次", "类型"]),
            ("teacher", ["任课教师", "教师", "监考"])
        ]
        let skipWords = Set(["暂无数据", "暂无", "无记录", "——", "--", "-"])
        var best: [ExamItem] = []

        for rows in tables {
            guard rows.count >= 2 else { continue }
            var headerIdx = -1
            var colMap: [String: Int] = [:]
            for (i, r) in rows.prefix(8).enumerated() {
                var m: [String: Int] = [:]
                for (c, cell) in r.enumerated() {
                    for (field, keys) in aliases where m[field] == nil {
                        if keys.contains(where: { cell == $0 || cell.contains($0) }) {
                            m[field] = c
                        }
                    }
                }
                if m["course"] != nil && (m["time"] != nil || m["place"] != nil) {
                    headerIdx = i; colMap = m; break
                }
            }
            guard headerIdx >= 0 else { continue }
            var out: [ExamItem] = []
            for r in rows.dropFirst(headerIdx + 1) {
                let course = (colMap["course"].flatMap { $0 < r.count ? r[$0] : nil } ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if course.isEmpty || skipWords.contains(course) || course.allSatisfy(\.isNumber) { continue }
                let timeText = colMap["time"].flatMap { $0 < r.count ? r[$0] : nil } ?? ""
                let place = colMap["place"].flatMap { $0 < r.count ? r[$0] : nil } ?? ""
                let seat = colMap["seat"].flatMap { $0 < r.count ? r[$0] : nil } ?? ""
                let name = colMap["name"].flatMap { $0 < r.count ? r[$0] : nil } ?? ""
                let teacher = colMap["teacher"].flatMap { $0 < r.count ? r[$0] : nil } ?? ""
                out.append(ExamItem(
                    course: course,
                    timeText: timeText,
                    place: place,
                    seat: seat,
                    name: name,
                    teacher: teacher,
                    startAt: parseExamStartMs(timeText)
                ))
            }
            if out.count > best.count { best = out }
        }
        return best
    }

    static func parseExamJSON(_ data: Data) -> [ExamItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows: [[String: Any]]
        if let arr = root as? [[String: Any]] {
            rows = arr
        } else if let dict = root as? [String: Any] {
            var found: [[String: Any]] = []
            for k in ["rows", "data", "list", "result", "items", "records"] {
                if let arr = dict[k] as? [[String: Any]] {
                    found = arr; break
                }
            }
            rows = found
        } else {
            return []
        }

        var out: [ExamItem] = []
        for obj in rows {
            if let title = str(obj["title"]) {
                // FullCalendar format from /student/examinationManagement/examPlan/detail
                let lines = title
                    .replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
                    .replacingOccurrences(of: "</br>", with: "\n", options: .caseInsensitive)
                    .components(separatedBy: .newlines)
                    .map { stripHTML($0) }
                    .filter { !$0.isEmpty }
                guard let first = lines.first else { continue }
                let course = first.replacingOccurrences(
                    of: #"^[（(]\s*[A-Za-z0-9]+(?:\s*[-－]\s*[A-Za-z0-9]+)?\s*[）)]\s*"#,
                    with: "",
                    options: .regularExpression
                ).trimmingCharacters(in: .whitespacesAndNewlines)
                let startStr = str(obj["start"]) ?? ""
                let detailTime = lines.count > 1 ? lines[1] : ""
                let timeText = [startStr, detailTime].filter { !$0.isEmpty }.joined(separator: " ")
                let place = lines.count > 2 ? lines.dropFirst(2).joined(separator: " ") : ""
                if course.isEmpty || course.allSatisfy({ $0 == "?" }) { continue }
                out.append(ExamItem(
                    course: course,
                    timeText: timeText,
                    place: place,
                    seat: str(obj["seatNumber"]) ?? str(obj["zwh"]) ?? "",
                    name: str(obj["examName"]) ?? "",
                    teacher: "",
                    startAt: parseExamStartMs(timeText)
                ))
                continue
            }

            let rawCourse = str(obj["courseName"]) ?? str(obj["kcmc"]) ?? str(obj["coureName"]) ?? ""
            guard !rawCourse.isEmpty else { continue }
            let timeText = str(obj["examTime"]) ?? str(obj["kssj"]) ?? str(obj["time"]) ?? ""
            let place = str(obj["examPlace"]) ?? str(obj["ksdd"]) ?? str(obj["classroomName"]) ?? str(obj["place"]) ?? ""
            let seat = str(obj["seatNumber"]) ?? str(obj["zwh"]) ?? str(obj["seat"]) ?? ""
            let name = str(obj["examName"]) ?? str(obj["ksmc"]) ?? ""
            let teacher = str(obj["teacher"]) ?? str(obj["skjs"]) ?? ""
            out.append(ExamItem(
                course: rawCourse,
                timeText: timeText,
                place: place,
                seat: seat,
                name: name,
                teacher: teacher,
                startAt: parseExamStartMs(timeText)
            ))
        }
        return out
    }

    static func parseExamStartMs(_ text: String) -> Int64 {
        let cal = Calendar(identifier: .gregorian)
        let tz = TimeZone(identifier: "Asia/Shanghai")
        var year: Int?
        var month: Int?
        var day: Int?

        if let m = firstGroups(in: text, pattern: #"(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})日?"#),
           m.count >= 4, let y = Int(m[1]), let mo = Int(m[2]), let d = Int(m[3]) {
            year = y; month = mo; day = d
        } else if let m = firstGroups(in: text, pattern: #"(?<!\d)(20\d{2})(0[1-9]|1[0-2])(0[1-9]|[12]\d|3[01])(?!\d)"#),
                  m.count >= 4, let y = Int(m[1]), let mo = Int(m[2]), let d = Int(m[3]) {
            year = y; month = mo; day = d
        }

        guard let y = year, let mo = month, let d = day else { return 0 }
        var hour = 9
        var minute = 0
        if let tm = firstGroups(in: text, pattern: #"(?<!\d)(\d{1,2})[:：](\d{2})"#),
           tm.count >= 3, let h = Int(tm[1]), let mi = Int(tm[2]), h <= 23, mi <= 59 {
            hour = h; minute = mi
        }
        if let dt = cal.date(from: DateComponents(timeZone: tz, year: y, month: mo, day: d, hour: hour, minute: minute)) {
            return Int64(dt.timeIntervalSince1970 * 1000)
        }
        return 0
    }

    private static func matchStarts(in text: String, pattern: String) -> [String.Index] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text)?.lowerBound
        }
    }

    private static func sliceBlocks(_ text: String, starts: [String.Index]) -> [String] {
        guard !starts.isEmpty else { return [] }
        var blocks: [String] = []
        for i in 0..<starts.count {
            let end = (i + 1 < starts.count) ? starts[i + 1] : text.endIndex
            blocks.append(String(text[starts[i]..<end]))
        }
        return blocks
    }

    private static func extractHTMLTables(_ html: String) -> [[[String]]] {
        let tableMatches = allGroup1Matches(in: html, pattern: #"(?is)<table[^>]*>(.*?)</table>"#)
        if tableMatches.isEmpty {
            let flat = extractHTMLTableRows(html)
            return flat.isEmpty ? [] : [flat]
        }
        return tableMatches.map { extractHTMLTableRows($0) }.filter { !$0.isEmpty }
    }

    private static func extractHTMLTableRows(_ html: String) -> [[String]] {
        let trMatches = allMatches(in: html, pattern: #"(?is)<tr[^>]*>(.*?)</tr>"#)
        var result: [[String]] = []
        for tr in trMatches {
            let cells = allGroup1Matches(in: tr, pattern: #"(?is)<t[hd][^>]*>(.*?)</t[hd]>"#)
                .map { stripHTML($0) }
            if !cells.isEmpty { result.append(cells) }
        }
        return result
    }

    static func stripHTML(_ raw: String) -> String {
        let noTags = raw.replacingOccurrences(of: #"(?is)<[^>]+>"#, with: " ", options: .regularExpression)
        return noTags
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func str(_ any: Any?) -> String? {
        if let s = any as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }

    private static func int(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let r = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    private static func firstGroups(in text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { idx in
            guard let r = Range(match.range(at: idx), in: text) else { return "" }
            return String(text[r])
        }
    }

    private static func allMatches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let r = Range(m.range(at: 0), in: text) else { return nil }
            return String(text[r])
        }
    }

    private static func allGroup1Matches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard m.numberOfRanges >= 2, let r = Range(m.range(at: 1), in: text) else { return nil }
            return String(text[r])
        }
    }
}
