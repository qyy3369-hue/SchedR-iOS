import Foundation

actor JdExpressClient {
    static let shared = JdExpressClient()

    private static let appIdWx = "wx73247c7819d61796"
    private static let pAppId = "wxefe655223916819e"
    private static let appIdNum = "599"
    private static let clientVer = "2.0.2"
    private static let gSalt = "sb2cwlYyaCSN1KUv5RHG3tmqxfEb8NKN"
    private static let miniProgramUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/144.0.0.0 Safari/537.36 MicroMessenger/7.0.20.1781(0x6700143B) MiniProgramEnv/Windows miniProgram/wx73247c7819d61796"

    // MARK: - Step 1: Pre-Login + Jcap Fingerprint

    func prepareSmsLogin(phone: String) async throws -> JdSmsSession {
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanPhone.count >= 11 else {
            throw ExpressError.parseFailed(.jd, "请输入正确的手机号")
        }

        // Step 1a: v2/login with empty code
        let ts = String(Int(Date().timeIntervalSince1970))
        let sign = ExpressCrypto.md5Hex(Self.appIdNum + Self.appIdWx + Self.clientVer + ts + "34" + "5" + Self.gSalt)
        let loginFields: [(String, String)] = [
            ("code", ""),
            ("user_data", ""),
            ("user_iv", ""),
            ("eid_token", ""),
            ("returnurl", "/pages/login/web-view/web-view"),
            ("cmd", "34"),
            ("sub_cmd", "5"),
            ("gsalt", Self.gSalt),
            ("wxappid", Self.appIdWx),
            ("pappid", Self.pAppId),
            ("appid", Self.appIdNum),
            ("client_ver", Self.clientVer),
            ("ts", ts),
            ("sign", sign)
        ]
        let loginJson = try await postWxAppForm(urlStr: "https://wxapplogin.m.jd.com/cgi-bin/v2/login", guid: "", fields: loginFields)
        guard (Self.int(loginJson["err_code"]) ?? -1) == 0 else {
            let msg = (loginJson["err_msg"] as? String) ?? "京东预登录失败"
            throw ExpressError.parseFailed(.jd, msg)
        }
        let sid = (loginJson["phonelogin_jcap_sid"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (loginJson["login_jcap_sid"] as? String) ?? ""
        let salt = (loginJson["salt"] as? String) ?? ""
        let wxToken = (loginJson["wx_token"] as? String) ?? ""
        let guid = (loginJson["guid"] as? String) ?? ""
        guard !sid.isEmpty, !salt.isEmpty, !wxToken.isEmpty else {
            throw ExpressError.parseFailed(.jd, "京东预登录返回字段不完整")
        }

        // Step 1b: jcap/cgi-bin/wxapp/fp
        let tsMs = Int64(Date().timeIntervalSince1970 * 1000)
        let devInfo = #"{"account":"\#(cleanPhone)","ccode":"86","pr":3,"scr":"393x873,393x836","pt":"android","lan":"zh_CN","cpu":"","dnm":"Xiaomi","dbn":"Xiaomi","dmd":"23127PN0CC","anm":"wx73247c7819d61796","avs":"8.0.60","os":"Android","osv":"14","capfp":"","mem":"12GB","sdv":""}"#
        let fpPayload = ExpressCrypto.jcapRandom(Int(tsMs % 19))
            + ExpressCrypto.jcapPad(String(sid.count), width: 4)
            + sid
            + devInfo
            + String(tsMs)
        let ct = ExpressCrypto.jcapEncrypt(fpPayload)

        let fpJson = try await postWxAppForm(
            urlStr: "https://wxapplogin.m.jd.com/jcap/cgi-bin/wxapp/fp",
            guid: guid,
            fields: [
                ("client", "wxapp"),
                ("si", sid),
                ("ct", ct),
                ("version", "2"),
                ("lang", "1")
            ]
        )
        guard (Self.int(fpJson["code"]) ?? -1) == 0,
              let st = fpJson["st"] as? String, !st.isEmpty,
              let fp = fpJson["fp"] as? String, !fp.isEmpty else {
            let msg = (fpJson["msg"] as? String) ?? "获取京东安全滑块参数失败"
            throw ExpressError.parseFailed(.jd, msg)
        }

        let captchaUrl = "https://wxapplogin.m.jd.com/jcap/jcap/html/wx-captcha-v1.html"
            + "?baseUrl=\(ExpressFormEncoding.encode("https://wxapplogin.m.jd.com/jcap"))"
            + "&si=\(ExpressFormEncoding.encode(sid))"
            + "&lang=1&client=wxapp"
            + "&st=\(ExpressFormEncoding.encode(st))"
            + "&fp=\(ExpressFormEncoding.encode(fp))"
            + "&appid=\(Self.appIdWx)"

        return JdSmsSession(phone: cleanPhone, sid: sid, salt: salt, wxToken: wxToken, guid: guid, captchaUrl: captchaUrl)
    }

    // MARK: - Step 2: Send SMS Code with Captcha VT

    func sendSmsWithVT(session: JdSmsSession, vt: String) async throws {
        let ts = String(Int(Date().timeIntervalSince1970))
        let sign = ExpressCrypto.md5Hex(Self.appIdNum + Self.appIdWx + Self.clientVer + ts + "86" + session.phone + "34" + "10" + session.salt)
        let fields: [(String, String)] = [
            ("jcap_sid", session.sid),
            ("verify_token", vt),
            ("phone", session.phone),
            ("country_code", "86"),
            ("wx_token", session.wxToken),
            ("wxappid", Self.appIdWx),
            ("pappid", Self.pAppId),
            ("appid", Self.appIdNum),
            ("client_ver", Self.clientVer),
            ("ts", ts),
            ("sign", sign)
        ]
        let json = try await postWxAppForm(urlStr: "https://wxapplogin.m.jd.com/cgi-bin/v2/sendlogincode", guid: session.guid, fields: fields)
        guard (Self.int(json["err_code"]) ?? -1) == 0 else {
            let msg = (json["err_msg"] as? String) ?? "京东发送验证码失败"
            throw ExpressError.parseFailed(.jd, msg)
        }
    }

    // MARK: - Step 3: Verify SMS Code

    func verifySmsCode(session: JdSmsSession, smsCode: String) async throws -> ExpressCredential {
        let cleanCode = smsCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCode.isEmpty else {
            throw ExpressError.parseFailed(.jd, "请输入短信验证码")
        }
        let ts = String(Int(Date().timeIntervalSince1970))
        let sign = ExpressCrypto.md5Hex(Self.appIdNum + Self.appIdWx + Self.clientVer + ts + "86" + session.phone + "34" + "11" + session.salt)
        let fields: [(String, String)] = [
            ("auth_code", cleanCode),
            ("phone", session.phone),
            ("country_code", "86"),
            ("agreement", ""),
            ("wx_token", session.wxToken),
            ("returnurl", "/pages/login/web-view/web-view"),
            ("wxappid", Self.appIdWx),
            ("pappid", Self.pAppId),
            ("appid", Self.appIdNum),
            ("client_ver", Self.clientVer),
            ("ts", ts),
            ("sign", sign)
        ]
        let json = try await postWxAppForm(urlStr: "https://wxapplogin.m.jd.com/cgi-bin/v2/dophonelogin", guid: session.guid, fields: fields)
        guard (Self.int(json["err_code"]) ?? -1) == 0 else {
            let msg = (json["err_msg"] as? String) ?? "京东短信登录失败"
            throw ExpressError.parseFailed(.jd, msg)
        }
        let ptKey = (json["pt_key"] as? String) ?? ""
        let ptPin = (json["pt_pin"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (json["pin"] as? String) ?? ""
        guard !ptKey.isEmpty, !ptPin.isEmpty else {
            throw ExpressError.parseFailed(.jd, "未返回 pt_key / pt_pin")
        }
        return ExpressCredential(
            platform: .jd,
            token: "pt_key=\(ptKey); pin=\(ptPin)",
            extra: ["pin": ptPin, "mobile": session.phone]
        )
    }

    // MARK: - Identity Code & Session Check

    func checkAlive(cred: ExpressCredential) async -> Bool {
        do {
            _ = try await fetchIdentityCode(cred: cred)
            return true
        } catch {
            return false
        }
    }

    func fetchIdentityCode(cred: ExpressCredential) async throws -> ExpressIdentityCode {
        let store = FlatCookieStore(header: cred.token)
        let ptKey = store["pt_key"] ?? ""
        let pin = store["pin"] ?? store["pt_pin"] ?? cred.extra["pin"] ?? ""
        guard !ptKey.isEmpty, !pin.isEmpty else {
            throw ExpressError.needRelogin(.jd)
        }
        guard let url = URL(string: "https://lop-proxy.jd.com/generateIdentityCode") else {
            throw ExpressError.networkError(.jd, "无效接口地址")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("pt_key=\(ptKey); pin=\(pin);", forHTTPHeaderField: "Cookie")
        req.setValue(#"{"client":"m"}"#, forHTTPHeaderField: "ClientInfo")
        req.setValue(#"{"appid":"2410","ticket_type":"m"}"#, forHTTPHeaderField: "AppParams")
        req.setValue("convenient-h5.jd.com", forHTTPHeaderField: "LOP-DN")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(#"[{"source":"ConvenientH5","jdPin":-1}]"#.utf8)
        req.timeoutInterval = 15

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ExpressError.networkError(.jd, "无效响应")
        }
        let bodyText = String(data: data, encoding: .utf8) ?? ""
        if http.statusCode == 401 || http.statusCode == 403 || Self.isNotLoggedIn(bodyText) {
            throw ExpressError.needRelogin(.jd)
        }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = json["identityCode"] as? String, !code.isEmpty {
            let expireAt = Int64(Date().timeIntervalSince1970 * 1000) + 1_200_000
            return ExpressIdentityCode(platform: .jd, type: .barcode, content: code, expireAt: expireAt)
        }
        throw ExpressError.parseFailed(.jd, "未返回京东身份码")
    }

    // MARK: - Helpers

    private func postWxAppForm(urlStr: String, guid: String, fields: [(String, String)]) async throws -> [String: Any] {
        guard let url = URL(string: urlStr) else {
            throw ExpressError.networkError(.jd, "无效 URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(Self.miniProgramUA, forHTTPHeaderField: "User-Agent")
        req.setValue("guid=\(guid); pt_pin=; pt_key=; pt_token=", forHTTPHeaderField: "Cookie")
        req.httpBody = ExpressFormEncoding.body(fields)
        req.timeoutInterval = 18

        let (data, _) = try await URLSession.shared.data(for: req)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ExpressError.parseFailed(.jd, "京东登录响应解析失败")
        }
        return json
    }

    private static func isNotLoggedIn(_ body: String) -> Bool {
        let lower = body.lowercased()
        let markers = ["未登录", "请登录", "重新登录", "登录失效", "登录已过期", "notlogin", "needlogin", "nologin"]
        return markers.contains { lower.contains($0) }
    }

    private static func int(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }
}
