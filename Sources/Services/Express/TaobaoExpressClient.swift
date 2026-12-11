import Foundation

actor TaobaoExpressClient {
    static let shared = TaobaoExpressClient()

    private static let appKey = "12574478"
    private static let tbUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/142.0.0.0 Safari/537.36"
    private static let loginUA = "Mozilla/5.0 (Linux; Android 6.0; Nexus 5 Build/MRA58N) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36"
    private static let loginReferer = "https://login.m.taobao.com/havanaone/login/login.htm?bizEntrance=taobao_h5&bizName=taobao&loginFrom=wap_tb"

    // In-memory _m_h5_tk cache keyed by credential token hash
    private var h5TkCache: [Int: (tk: String, enc: String)] = [:]

    // Active SMS login session state
    private var loginCookies = FlatCookieStore()
    private var loginCsrf = ""
    private var loginSmsToken = ""
    private var loginPhone = ""
    private var multiReturnUrl = ""

    private let noRedirectSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 18
        return URLSession(configuration: cfg, delegate: NoRedirectSessionDelegate.shared, delegateQueue: nil)
    }()

    // MARK: - H5 SMS Protocol Login

    func sendSmsCode(phone: String) async throws {
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanPhone.count >= 11 else {
            throw ExpressError.parseFailed(.taobao, "请输入正确的手机号")
        }
        loginCookies = FlatCookieStore()
        loginCsrf = ""
        loginSmsToken = ""
        loginPhone = cleanPhone

        // Step 1: openLoginPage
        guard let pageURL = URL(string: Self.loginReferer) else {
            throw ExpressError.networkError(.taobao, "无效登录页地址")
        }
        var getReq = URLRequest(url: pageURL)
        getReq.setValue(Self.loginUA, forHTTPHeaderField: "User-Agent")
        getReq.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
        let (pageData, pageResp) = try await noRedirectSession.data(for: getReq)
        if let http = pageResp as? HTTPURLResponse {
            loginCookies.absorb(response: http)
        }
        let html = String(data: pageData, encoding: .utf8) ?? ""
        loginCsrf = URPClient.firstMatch(in: html, pattern: #""csrfId"\s*:\s*"([0-9a-f]+)""#)
            ?? URPClient.firstMatch(in: html, pattern: #"_csrf["'=:\s]+([0-9a-f]{32})"#)
            ?? ""

        // Step 2: sendSms.do
        guard let smsURL = URL(string: "https://login.m.taobao.com/havanaone/loginLegacy/sms/sendSms.do?bizEntrance=taobao_h5&bizName=taobao") else {
            throw ExpressError.networkError(.taobao, "无效短信接口")
        }
        var fields = commonLoginFields()
        fields.append(contentsOf: [
            ("phoneCode", "86"),
            ("loginId", cleanPhone),
            ("loginId2", ""),
            ("countryCode", "CN"),
            ("codeLength", "4")
        ])
        let (smsText, _) = try await postLoginForm(url: smsURL, fields: fields)
        if let msg = URPClient.firstMatch(in: smsText, pattern: #""titleMsg"\s*:\s*"([^"]+)""#), !msg.isEmpty {
            throw ExpressError.parseFailed(.taobao, msg)
        }
        guard let token = URPClient.firstMatch(in: smsText, pattern: #""smsToken"\s*:\s*"([^"]+)""#), !token.isEmpty else {
            throw ExpressError.parseFailed(.taobao, "短信发送失败，请尝试网页登录或稍后重试")
        }
        loginSmsToken = token
    }

    func loginWithSmsCode(smsCode: String) async throws -> TaobaoLoginOutcome {
        let cleanCode = smsCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanCode.range(of: #"^\d{4}$"#, options: .regularExpression) != nil else {
            throw ExpressError.parseFailed(.taobao, "淘宝验证码为 4 位数字")
        }
        guard !loginSmsToken.isEmpty, !loginPhone.isEmpty else {
            throw ExpressError.parseFailed(.taobao, "请先获取短信验证码")
        }
        guard let url = URL(string: "https://login.m.taobao.com/havanaone/loginLegacy/sms/login.do?bizEntrance=taobao_h5&bizName=taobao") else {
            throw ExpressError.networkError(.taobao, "无效登录接口")
        }
        var fields = commonLoginFields()
        fields.append(contentsOf: [
            ("loginId", loginPhone),
            ("loginId2", ""),
            ("phoneCode", "86"),
            ("countryCode", "CN"),
            ("smsCode", cleanCode),
            ("smsToken", loginSmsToken),
            ("keepLogin", "false"),
            ("contextToken", "")
        ])
        let (text, _) = try await postLoginForm(url: url, fields: fields)

        if let redirectRaw = URPClient.firstMatch(in: text, pattern: #""redirectUrl"\s*:\s*"([^"]+)""#), !redirectRaw.isEmpty {
            let redirect = redirectRaw.replacingOccurrences(of: "\\/", with: "/")
            if redirect.contains("multiAccountSelect.htm") {
                return try await handleMultiAccount(redirectUrl: redirect)
            } else {
                if let risk = try await followManualRedirects(startURL: redirect) {
                    return .riskCheck(url: risk, cookies: loginCookies.cookies)
                }
            }
        }

        if let msg = URPClient.firstMatch(in: text, pattern: #""titleMsg"\s*:\s*"([^"]+)""#), !msg.isEmpty,
           (loginCookies["cookie2"] ?? "").isEmpty {
            throw ExpressError.parseFailed(.taobao, msg)
        }

        return try buildCredentialFromLoginCookies()
    }

    func selectMultiAccount(uniqId: String) async throws -> TaobaoLoginOutcome {
        guard !multiReturnUrl.isEmpty else {
            throw ExpressError.parseFailed(.taobao, "多账号会话已过期，请重新获取验证码")
        }
        let sep = multiReturnUrl.contains("?") ? "&" : "?"
        let nextURL = "\(multiReturnUrl)\(sep)uniqId=\(ExpressFormEncoding.encode(uniqId))"
        if let risk = try await followManualRedirects(startURL: nextURL) {
            return .riskCheck(url: risk, cookies: loginCookies.cookies)
        }
        return try buildCredentialFromLoginCookies()
    }

    func completeRiskCheck(webViewCookies: [String: String]) async throws -> ExpressCredential {
        for (k, v) in webViewCookies {
            loginCookies[k] = v
        }
        guard case .success(let cred) = try buildCredentialFromLoginCookies() else {
            throw ExpressError.needRelogin(.taobao)
        }
        let alive = await checkAlive(cred: cred)
        guard alive else {
            throw ExpressError.needRelogin(.taobao)
        }
        return cred
    }

    func buildCredentialFromCookies(_ cookies: [String: String], mobile: String = "") throws -> ExpressCredential {
        let store = FlatCookieStore()
        for (k, v) in cookies { store[k] = v }
        guard let c2 = store["cookie2"], !c2.isEmpty,
              let unb = store["unb"], !unb.isEmpty else {
            throw ExpressError.parseFailed(.taobao, "未检测到淘宝登录态（cookie2 / unb）")
        }
        var extra: [String: String] = ["unb": unb]
        if let tk = store["_m_h5_tk"], !tk.isEmpty { extra["_m_h5_tk"] = tk }
        if let nick = store["tracknick"], !nick.isEmpty { extra["tracknick"] = nick }
        if !mobile.isEmpty { extra["mobile"] = mobile }
        return ExpressCredential(platform: .taobao, token: store.header(), extra: extra)
    }

    private func buildCredentialFromLoginCookies() throws -> TaobaoLoginOutcome {
        let cred = try buildCredentialFromCookies(loginCookies.cookies, mobile: loginPhone)
        return .success(cred)
    }

    private func handleMultiAccount(redirectUrl: String) async throws -> TaobaoLoginOutcome {
        guard let url = URL(string: redirectUrl) else {
            throw ExpressError.networkError(.taobao, "无效多账号页面地址")
        }
        var req = URLRequest(url: url)
        req.setValue(Self.loginUA, forHTTPHeaderField: "User-Agent")
        req.setValue(loginCookies.header(), forHTTPHeaderField: "Cookie")
        let (data, resp) = try await noRedirectSession.data(for: req)
        if let http = resp as? HTTPURLResponse { loginCookies.absorb(response: http) }
        let html = String(data: data, encoding: .utf8) ?? ""

        let retUrl = URPClient.firstMatch(in: html, pattern: #""returnUrl"\s*:\s*"([^"]+)""#)?
            .replacingOccurrences(of: "\\/", with: "/") ?? ""
        multiReturnUrl = retUrl

        var accounts: [TaobaoAccountOption] = []
        if let rx = try? NSRegularExpression(pattern: #"\{[^{}]*"uniqId"\s*:\s*"([^"]+)"[^{}]*\}"#) {
            let matches = rx.matches(in: html, range: NSRange(html.startIndex..., in: html))
            for m in matches {
                guard let r = Range(m.range(at: 0), in: html) else { continue }
                let snippet = String(html[r])
                if let d = snippet.data(using: .utf8),
                   let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   let uid = obj["uniqId"] as? String {
                    let nick = (obj["taobaoNick"] as? String) ?? uid
                    let img = (obj["imageUrl"] as? String) ?? ""
                    let freq = (obj["isMostFrequently"] as? Bool) ?? false
                    let last = (obj["lastActiveTime"] as? String) ?? ""
                    accounts.append(TaobaoAccountOption(uniqId: uid, nick: nick, imageUrl: img, isMostFrequently: freq, lastActiveTime: last))
                }
            }
        }

        if accounts.isEmpty {
            throw ExpressError.parseFailed(.taobao, "该手机号绑定多个淘宝账号，请使用网页登录选择账号")
        }
        return .multiAccount(accounts: accounts, returnUrl: retUrl)
    }

    /// Follows up to 5 manual hops capturing Set-Cookie. Returns a risk-check URL if IV verification is required.
    private func followManualRedirects(startURL: String) async throws -> String? {
        var current = startURL
        for _ in 0..<5 {
            guard let url = URL(string: current) else { return nil }
            var req = URLRequest(url: url)
            req.setValue(Self.loginUA, forHTTPHeaderField: "User-Agent")
            req.setValue(loginCookies.header(), forHTTPHeaderField: "Cookie")
            let (data, resp) = try await noRedirectSession.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return nil }
            loginCookies.absorb(response: http)

            if (300...399).contains(http.statusCode),
               let loc = http.value(forHTTPHeaderField: "Location"), !loc.isEmpty {
                let resolved = URL(string: loc, relativeTo: url)?.absoluteString ?? loc
                if resolved.contains("iv/verify_modes") { return resolved }
                current = resolved
                continue
            }

            let body = String(data: data, encoding: .utf8) ?? ""
            if current.contains("iv/verify_modes") || body.contains("/iv/verify_modes")
                || body.contains("window.ivModel") || body.contains("list_strategy_tpl") {
                return current
            }
            if let ivUrl = URPClient.firstMatch(in: body, pattern: #"(https://passport\.taobao\.com/iv/[^"'\s]+havana_iv_token=[A-Za-z0-9\-_]+)"#) {
                current = ivUrl
                continue
            }
            break
        }
        return nil
    }

    private func postLoginForm(url: URL, fields: [(String, String)]) async throws -> (String, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.loginUA, forHTTPHeaderField: "User-Agent")
        req.setValue(Self.loginReferer, forHTTPHeaderField: "Referer")
        req.setValue("https://login.m.taobao.com", forHTTPHeaderField: "Origin")
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue(loginCookies.header(), forHTTPHeaderField: "Cookie")
        req.httpBody = ExpressFormEncoding.body(fields)

        let (data, resp) = try await noRedirectSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ExpressError.networkError(.taobao, "无效响应")
        }
        loginCookies.absorb(response: http)
        return (String(data: data, encoding: .utf8) ?? "", http)
    }

    private func commonLoginFields() -> [(String, String)] {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return [
            ("isIframe", "false"),
            ("banThirdPartyCookie", "false"),
            ("documentReferer", ""),
            ("defaultView", "sms"),
            ("ua", ""),
            ("umidGetStatusVal", ""),
            ("screenPixel", "399x683"),
            ("navlanguage", "zh-CN"),
            ("navUserAgent", Self.loginUA),
            ("navPlatform", "Linux armv8l"),
            ("hitRSA2048Gray", "true"),
            ("bizEntrance", "taobao_h5"),
            ("bizName", "taobao"),
            ("_csrf", loginCsrf),
            ("lang", "zh_CN"),
            ("umidToken", ""),
            ("umidTag", "NOT_INIT"),
            ("weiBoMpBridge", ""),
            ("jsVersion", "0.10.37"),
            ("deviceId", loginCookies["cna"] ?? ""),
            ("pageTraceId", "215046e1\(nowMs)a324ad")
        ]
    }

    // MARK: - MTOP H5 Gateway & 2-Step Token Handshake

    private func callMtop(cred: ExpressCredential, api: String, version: String = "1.0", dataJSON: String = "{}") async throws -> [String: Any] {
        let credKey = cred.token.hashValue
        var retriedToken = false

        while true {
            let store = FlatCookieStore(header: cred.token)
            if let cached = h5TkCache[credKey] {
                store["_m_h5_tk"] = cached.tk
                if !cached.enc.isEmpty { store["_m_h5_tk_enc"] = cached.enc }
            }
            let rawTk = store["_m_h5_tk"] ?? ""
            let tkPrefix = rawTk.components(separatedBy: "_").first ?? ""
            let t = String(Int64(Date().timeIntervalSince1970 * 1000))
            let sign = ExpressCrypto.md5Hex("\(tkPrefix)&\(t)&\(Self.appKey)&\(dataJSON)")

            let urlStr = "https://h5api.m.taobao.com/h5/\(api.lowercased())/\(version.lowercased())/?"
                + "jsv=2.6.1&appKey=\(Self.appKey)&t=\(t)&sign=\(sign)"
                + "&api=\(ExpressFormEncoding.encode(api))"
                + "&v=\(ExpressFormEncoding.encode(version))"
                + "&needLogin=true&type=originaljson&dataType=json"
                + "&data=\(ExpressFormEncoding.encode(dataJSON))"

            guard let url = URL(string: urlStr) else {
                throw ExpressError.networkError(.taobao, "无效 MTOP 地址")
            }
            var req = URLRequest(url: url)
            req.setValue(Self.tbUA, forHTTPHeaderField: "User-Agent")
            req.setValue("https://pages-fast.m.taobao.com/", forHTTPHeaderField: "Referer")
            req.setValue(store.header(), forHTTPHeaderField: "Cookie")
            req.timeoutInterval = 18

            let (data, resp) = try await noRedirectSession.data(for: req)
            guard let http = resp as? HTTPURLResponse else {
                throw ExpressError.networkError(.taobao, "无效响应")
            }
            guard (200...299).contains(http.statusCode) else {
                throw ExpressError.networkError(.taobao, "HTTP \(http.statusCode)")
            }

            // Always absorb refreshed _m_h5_tk / _m_h5_tk_enc before inspecting ret
            let respStore = FlatCookieStore()
            respStore.absorb(response: http)
            let newTk = respStore["_m_h5_tk"]
            let newEnc = respStore["_m_h5_tk_enc"]
            if let newTk, !newTk.isEmpty {
                h5TkCache[credKey] = (newTk, newEnc ?? h5TkCache[credKey]?.enc ?? "")
            }

            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ExpressError.parseFailed(.taobao, "MTOP JSON 解析失败")
            }
            let retArr = json["ret"] as? [String] ?? []
            let ret0 = retArr.first ?? ""

            if ret0.hasPrefix("SUCCESS") {
                return json
            }
            if ret0.contains("TOKEN_EMPTY") || ret0.contains("TOKEN_EXPIRED") || ret0.contains("TOKEN_EXOIRED") {
                if !retriedToken {
                    retriedToken = true
                    if newTk == nil { h5TkCache.removeValue(forKey: credKey) }
                    continue
                }
                throw ExpressError.needRelogin(.taobao)
            }
            if ret0.contains("SESSION_EXPIRED") {
                throw ExpressError.needRelogin(.taobao)
            }
            if ret0.contains("LIMIT") {
                throw ExpressError.rateLimited(.taobao)
            }
            if ret0.contains("waybill-5026") || ret0.contains("手淘用户不存在") {
                throw ExpressError.needActivate(.taobao, "淘宝账号在菜鸟驿站暂无档案，请先在手机淘宝打开「菜鸟」激活身份码")
            }
            throw ExpressError.parseFailed(.taobao, ret0.isEmpty ? "MTOP 请求失败" : ret0)
        }
    }

    // MARK: - Business APIs

    func checkAlive(cred: ExpressCredential) async -> Bool {
        do {
            _ = try await callMtop(cred: cred, api: "mtop.cainiao.pickup.search.getTimeStamp")
            return true
        } catch ExpressError.needRelogin {
            return false
        } catch {
            return false
        }
    }

    func fetchIdentityCode(cred: ExpressCredential) async throws -> ExpressIdentityCode {
        let json = try await callMtop(cred: cred, api: "mtop.cainiao.pickup.identity.getIdentityMessage")
        let d1 = json["data"] as? [String: Any] ?? [:]
        let d2 = d1["data"] as? [String: Any] ?? d1
        guard let code = d2["identityCode"] as? String, !code.isEmpty else {
            throw ExpressError.parseFailed(.taobao, "未返回菜鸟身份码")
        }
        let expireAt = Int64(Date().timeIntervalSince1970 * 1000) + 180_000
        return ExpressIdentityCode(platform: .taobao, type: .qr, content: code, expireAt: expireAt)
    }

    func fetchExpressList(cred: ExpressCredential, page: Int) async throws -> [ExpressParcel] {
        let dataJSON = #"{"stationType":"XY","pageNo":\#(page),"pageSize":10}"#
        let json = try await callMtop(cred: cred, api: "mtop.cainiao.pickup.search.queryMultiStationPackages", dataJSON: dataJSON)
        let d1 = json["data"] as? [String: Any] ?? [:]
        let d2 = d1["data"] as? [String: Any] ?? d1
        let stationList = d2["stationPackageAssembleList"] as? [[String: Any]] ?? []

        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"

        var out: [ExpressParcel] = []
        for st in stationList {
            let dto = st["stationMessageDTO"] as? [String: Any] ?? [:]
            let stName = (dto["stationName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (dto["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (st["stationName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? "菜鸟驿站"
            let stAddr = (dto["stationAddress"] as? String) ?? (dto["address"] as? String)

            var pkgs: [[String: Any]] = []
            if let groups = st["groupList"] as? [[String: Any]], !groups.isEmpty {
                for g in groups {
                    if let list = g["certainPickupWaybillList"] as? [[String: Any]] {
                        pkgs.append(contentsOf: list)
                    }
                }
            } else {
                let fallbackKeys = ["packageList", "packages", "pkgList", "waybillList", "cabinetPackages", "packageDTOList", "mailNoList", "list"]
                for k in fallbackKeys {
                    if let list = st[k] as? [[String: Any]], !list.isEmpty {
                        pkgs.append(contentsOf: list)
                        break
                    }
                }
            }

            for pkg in pkgs {
                guard let waybill = (pkg["waybillNo"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !waybill.isEmpty else { continue }
                let pickCode = (pkg["pickupCode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanPick = (pickCode?.isEmpty == false && pickCode != "***") ? pickCode : nil
                let cp = (pkg["upCpCode"] as? String) ?? (pkg["cpCode"] as? String) ?? ""
                let summary = cp.isEmpty ? nil : "承运：\(cp)"
                let img = (pkg["inStorePicUrl"] as? String) ?? (pkg["picUrl"] as? String)
                let arrivedMs = (pkg["collectionTime"] as? String).flatMap { df.date(from: $0) }.map { Int64($0.timeIntervalSince1970 * 1000) }

                let statusStr = Self.str(pkg["status"])
                let signTime = Self.str(pkg["signTime"])
                let pickedFlag = Self.str(pkg["pickedWaybill"])?.lowercased()
                let isPicked = (statusStr != nil && statusStr != "3") || (signTime != nil && !signTime!.isEmpty) || pickedFlag == "true"

                var enrichedRaw = pkg
                if enrichedRaw["stationId"] == nil, let sid = dto["stationId"] ?? st["stationId"] {
                    enrichedRaw["stationId"] = sid
                }
                let rawStr = (try? JSONSerialization.data(withJSONObject: enrichedRaw)).flatMap { String(data: $0, encoding: .utf8) }

                out.append(ExpressParcel(
                    id: waybill,
                    platform: .taobao,
                    station: stName,
                    stationAddress: stAddr,
                    trackingNo: waybill,
                    pickupCode: cleanPick,
                    pickupCodeSource: nil,
                    summary: summary,
                    imageUrl: img,
                    status: isPicked ? .picked : .waitPickup,
                    arrivedAt: arrivedMs,
                    raw: rawStr
                ))
            }
        }
        return out
    }

    func fetchPickupCode(cred: ExpressCredential, trackingNo: String) async -> String? {
        for page in 1...3 {
            guard let batch = try? await fetchExpressList(cred: cred, page: page) else { break }
            if let hit = batch.first(where: { $0.trackingNo == trackingNo }),
               let code = hit.pickupCode, !code.isEmpty, code != "***" {
                return code
            }
            if batch.count < 10 { break }
        }
        return nil
    }

    func fetchDetail(cred: ExpressCredential, item: ExpressParcel) async throws -> ExpressDetail {
        let no = item.trackingNo ?? item.id
        var rawDict: [String: Any] = [:]
        if let raw = item.raw, let data = raw.data(using: .utf8),
           let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            rawDict = d
        }
        let stationId = Self.str(rawDict["stationId"]) ?? ""
        let stationType = Self.str(rawDict["stationType"]) ?? "YZ"
        let cpCode = Self.str(rawDict["upCpCode"]) ?? Self.str(rawDict["cpCode"]) ?? ""

        guard !stationId.isEmpty else {
            return ExpressDetail(trackingNo: no, statusDesc: item.status.label, courier: cpCode.isEmpty ? nil : cpCode, goodsName: item.summary, goodsImage: item.imageUrl)
        }

        let payload: [String: Any] = [
            "stationId": stationId,
            "stationType": stationType,
            "mailNo": no,
            "cpCode": cpCode,
            "bizVersion": "3.6"
        ]
        let payloadData = try JSONSerialization.data(withJSONObject: payload)
        let payloadStr = String(data: payloadData, encoding: .utf8) ?? "{}"

        let json = try await callMtop(cred: cred, api: "mtop.cainiao.pickup.query.logicdetail", dataJSON: payloadStr)
        let d1 = json["data"] as? [String: Any] ?? [:]
        let d2 = d1["data"] as? [String: Any] ?? d1
        let basic = d2["pkgBasicInfo"] as? [String: Any] ?? [:]
        let list = d2["pkgLogicDetailList"] as? [[String: Any]] ?? []

        let tracks = list.map { row in
            ExpressTrackPoint(
                opName: row["currentStatus"] as? String,
                opTime: row["timeNode"] as? String,
                description: row["traceDesc"] as? String
            )
        }
        return ExpressDetail(
            trackingNo: no,
            statusDesc: (basic["pkgStatus"] as? String) ?? (basic["signTimeDesc"] as? String) ?? item.status.label,
            courier: cpCode.isEmpty ? nil : cpCode,
            goodsName: item.summary,
            goodsImage: (rawDict["inStorePicUrl"] as? String) ?? item.imageUrl,
            tracks: tracks,
            receiver: basic["name"] as? String
        )
    }

    private static func str(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }
}
