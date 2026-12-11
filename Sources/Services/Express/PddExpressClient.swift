import Foundation
import WebKit

/// Offscreen WKWebView executing PDD's `module_8oxB.js` + `module_fbeZ.js` on the required
/// `https://mdkd.pinduoduo.com/weixin/package` origin to synthesize fresh `anti-content` tokens.
@MainActor
final class PddAntiContentGenerator: NSObject, WKNavigationDelegate {
    static let shared = PddAntiContentGenerator()

    private var webView: WKWebView?
    private var ready = false
    private var loadContinuation: CheckedContinuation<Void, Error>?
    private var inFlight = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func acquireGate() async {
        if !inFlight {
            inFlight = true
            return
        }
        await withCheckedContinuation { cont in
            waiters.append(cont)
        }
    }

    private func releaseGate() {
        if waiters.isEmpty {
            inFlight = false
        } else {
            let next = waiters.removeFirst()
            next.resume()
        }
    }

    private func ensureLoaded() async throws {
        if ready, webView != nil { return }
        guard let url8 = Bundle.main.url(forResource: "module_8oxB", withExtension: "js", subdirectory: "express")
                ?? Bundle.main.url(forResource: "module_8oxB", withExtension: "js"),
              let urlF = Bundle.main.url(forResource: "module_fbeZ", withExtension: "js", subdirectory: "express")
                ?? Bundle.main.url(forResource: "module_fbeZ", withExtension: "js"),
              let js8 = try? String(contentsOf: url8, encoding: .utf8),
              var jsF = try? String(contentsOf: urlF, encoding: .utf8) else {
            throw ExpressError.signFailed(.pdd, "缺少拼多多 anti-content 脚本资源")
        }
        jsF = jsF.trimmingCharacters(in: .whitespacesAndNewlines)
        if jsF.hasPrefix("fbeZ:") {
            jsF = String(jsF.dropFirst("fbeZ:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let quoted8 = String(data: try JSONEncoder().encode(js8), encoding: .utf8) ?? "\"\""
        let quotedF = String(data: try JSONEncoder().encode(jsF), encoding: .utf8) ?? "\"\""

        let html = """
        <!doctype html><html><body><script>
        var registry = {};
        function req(key) {
          if (registry[key]) return registry[key].exports;
          var mod = registry[key] = { i: key, l: false, exports: {} };
          if (key === '8oxB') {
            new Function('e', 't', \(quoted8))(mod.exports, mod);
          } else {
            var make = new Function('return (' + \(quotedF) + ');');
            make()(mod, mod.exports, req);
          }
          mod.l = true;
          return mod.exports;
        }
        window.genAnti = function(serverTime) {
          var C = req('fbeZ');
          return new C({ serverTime: String(serverTime) }).messagePackSync().then(String);
        };
        </script></body></html>
        """

        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: cfg)
        wv.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
        wv.navigationDelegate = self
        self.webView = wv

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.loadContinuation = cont
            wv.loadHTMLString(html, baseURL: URL(string: "https://mdkd.pinduoduo.com/weixin/package"))
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.ready = true
            self.loadContinuation?.resume()
            self.loadContinuation = nil
        }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in
            self.ready = false
            self.loadContinuation?.resume(throwing: error)
            self.loadContinuation = nil
        }
    }

    private func fetchServerTime() async -> String {
        let fallback = String(Int64(Date().timeIntervalSince1970 * 1000))
        guard let url = URL(string: "https://api.pinduoduo.com/api/server/_stm") else { return fallback }
        var req = URLRequest(url: url)
        req.timeoutInterval = 6
        if let (data, _) = try? await URLSession.shared.data(for: req),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let n = obj["server_time"] as? NSNumber { return n.stringValue }
            if let s = obj["server_time"] as? String, !s.isEmpty { return s }
        }
        return fallback
    }

    func generate() async throws -> String {
        await acquireGate()
        defer { releaseGate() }

        try await ensureLoaded()
        guard let wv = webView else {
            throw ExpressError.signFailed(.pdd, "WebView 初始化失败")
        }
        let stm = await fetchServerTime()
        let result = try await wv.callAsyncJavaScript(
            "return await window.genAnti(serverTime);",
            arguments: ["serverTime": stm],
            in: nil,
            contentWorld: .page
        )
        guard let token = result as? String, token.count > 50 else {
            throw ExpressError.signFailed(.pdd, "anti-content 生成结果异常")
        }
        return token
    }
}

actor PddExpressClient {
    static let shared = PddExpressClient()

    private static let base = "https://mobile.yangkeduo.com/proxy/api"
    private static let rsaModulusHex = "00B5F32E7F62AC544E16C185366CC4D743A28C6D23D94648862530A1A984090ED6B59C6C8F04C4874245F26C9693C8085AE5E36A411D29D769C2210FFEDFE330254812D88C559E9618AE945FD4AD197FE8E4C148B439F3C277E78B38B90058759C8EAC3E67C7A6EB4B3B76650971BCA6B6E41FC74437A4012ECE410D8B0AD194C1B5CDD8BED891670274A4F88AAA4438361A384A5CA89EA6DBAB27E7934A5B82EFD5854D114803195572EAC50908C9335A523B81AD0C5AFA8E50C626B403965F2622CF38BDD2246A807B552D7344D6EE1A6E30A4E3B3A4A94C6CA76C3A96782639521FF91D3C0C076150F117DEE1E36E0A35E8A50AC1A465686DAD1AB7078592C1"
    private static let aesCharset = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

    private var trackCooldownUntil: Date = .distantPast

    private let noRedirectSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 18
        return URLSession(configuration: cfg, delegate: NoRedirectSessionDelegate.shared, delegateQueue: nil)
    }()

    // Session AES key/iv for active 54002 2FA flow
    private var twoFAKey: String = ""
    private var twoFAIV: String = ""

    private func genAnti() async throws -> String {
        try await PddAntiContentGenerator.shared.generate()
    }

    // MARK: - QR Login Flow

    func queryQRCode() async throws -> PddQRSession {
        let ac = try await genAnti()
        let body: [String: Any] = [
            "pdd_biz_scene": "AUTH_LOGIN",
            "anti_content": ac,
            "scene_data": ["app_id": 512]
        ]
        let (json, _) = try await postQR(api: "/api/cupid/query_qr_code", body: body, ac: ac)
        guard let sk = json["secret_key"] as? String, !sk.isEmpty,
              let data = json["data"] as? String, !data.isEmpty else {
            let msg = (json["error_msg"] as? String) ?? "获取登录二维码失败"
            throw ExpressError.parseFailed(.pdd, msg)
        }
        return PddQRSession(secretKey: sk, qrContent: data)
    }

    /// Returns `(ticket, expired)`
    func checkQRCode(secretKey: String) async throws -> (ticket: String?, expired: Bool) {
        let ac = try await genAnti()
        let body: [String: Any] = [
            "secret_key": secretKey,
            "anti_content": ac,
            "pdd_biz_scene": "AUTH_LOGIN"
        ]
        let (json, _) = try await postQR(api: "/api/cupid/login/check_qr_code", body: body, ac: ac)
        if let ticket = json["ticket"] as? String, !ticket.isEmpty {
            return (ticket, false)
        }
        let code = Self.str(json["error_code"]) ?? ""
        if code == "60020" {
            return (nil, true)
        }
        return (nil, false)
    }

    func authTicket(ticket: String, secretKey: String, verifyAuthToken: String? = nil, status: Int? = nil) async throws -> PddQRTicketOutcome {
        let ac = try await genAnti()
        var body: [String: Any] = [
            "ticket": ticket,
            "secret_key": secretKey,
            "add_cookie": true,
            "anti_content": ac
        ]
        if let vat = verifyAuthToken, !vat.isEmpty {
            body["verify_auth_token"] = vat
        }
        if let status {
            body["status"] = status
        }
        let (json, http) = try await postQR(api: "/api/sigerus/auth/ticket", body: body, ac: ac)
        let store = FlatCookieStore()
        store.absorb(response: http)

        if let access = store["PDDAccessToken"], !access.isEmpty {
            var extra: [String: String] = [:]
            if let uid = store["pdd_user_id"], !uid.isEmpty { extra["pdd_user_id"] = uid }
            if let uin = store["pdd_user_uin"], !uin.isEmpty { extra["pdd_uin"] = uin }
            return .success(ExpressCredential(platform: .pdd, token: access, extra: extra))
        }

        let errCode = Self.str(json["error_code"]) ?? ""
        if errCode == "54002", let vat = json["verify_auth_token"] as? String, !vat.isEmpty {
            return .need2FA(verifyAuthToken: vat, ticket: ticket, secretKey: secretKey)
        }
        let msg = (json["error_msg"] as? String) ?? "登录确认失败(\(errCode))"
        return .failed(msg)
    }

    // MARK: - 54002 Secondary Verification

    func start2FA(verifyAuthToken: String, ticket: String, secretKey: String) async throws -> Pdd2FAMode {
        twoFAKey = ExpressCrypto.randomASCII(length: 16, charset: Self.aesCharset)
        twoFAIV = ExpressCrypto.randomASCII(length: 16, charset: Self.aesCharset)

        guard let rsaA = ExpressCrypto.rsaEncryptPKCS1(plaintext: twoFAKey, modulusHex: Self.rsaModulusHex),
              let rsaV = ExpressCrypto.rsaEncryptPKCS1(plaintext: twoFAIV, modulusHex: Self.rsaModulusHex) else {
            return .webView(url: build2FAWebViewURL(vat: verifyAuthToken, ticket: ticket, secretKey: secretKey))
        }

        // 4a. vc_pre_ck
        let ac1 = try await genAnti()
        let inner1: [String: Any] = [
            "anti_content": ac1,
            "sdk_type": 1,
            "client_time": Int64(Date().timeIntervalSince1970 * 1000)
        ]
        guard let enc1 = encryptInner(inner1) else {
            return .webView(url: build2FAWebViewURL(vat: verifyAuthToken, ticket: ticket, secretKey: secretKey))
        }
        let body1: [String: Any] = [
            "e": true,
            "verify_auth_token": verifyAuthToken,
            "content": enc1,
            "a": rsaA,
            "v": rsaV
        ]
        let (outer1, _) = try await postQR(api: "/api/phantom/vc_pre_ck", body: body1, ac: ac1)
        let dec1 = decryptEnvelope(outer1)
        guard let salt = dec1["salt"] as? String, !salt.isEmpty else {
            return .webView(url: build2FAWebViewURL(vat: verifyAuthToken, ticket: ticket, secretKey: secretKey))
        }

        // 4b. obtain_captcha
        let ac2 = try await genAnti()
        let inner2: [String: Any] = [
            "anti_content": ac2,
            "verify_auth_token": verifyAuthToken,
            "captcha_collect": "",
            "salt": salt,
            "wp": false
        ]
        guard let enc2 = encryptInner(inner2) else {
            return .webView(url: build2FAWebViewURL(vat: verifyAuthToken, ticket: ticket, secretKey: secretKey))
        }
        let (outer2, _) = try await postQR(
            api: "/api/phantom/obtain_captcha",
            body: ["e": true, "verify_auth_token": verifyAuthToken, "content": enc2],
            ac: ac2
        )
        let dec2 = decryptEnvelope(outer2)
        let code = Self.int(dec2["code"]) ?? -1
        let type = Self.int(dec2["type"]) ?? -1
        if code == 0, (1...3).contains(type) {
            return .sms(salt: salt)
        }

        // Try knowledge quiz (type 101)
        if let quiz = try? await fetchQuizChallenge(verifyAuthToken: verifyAuthToken, salt: salt) {
            return .quiz(salt: salt, challenge: quiz)
        }

        return .webView(url: build2FAWebViewURL(vat: verifyAuthToken, ticket: ticket, secretKey: secretKey))
    }

    func verify2FASMS(verifyAuthToken: String, salt: String, code: String) async throws -> Bool {
        let ac = try await genAnti()
        let inner: [String: Any] = [
            "anti_content": ac,
            "verify_auth_token": verifyAuthToken,
            "salt": salt,
            "captcha_collect": "",
            "verify_code": code.trimmingCharacters(in: .whitespacesAndNewlines)
        ]
        guard let enc = encryptInner(inner) else { return false }
        let (outer, _) = try await postQR(
            api: "/api/phantom/user_verify",
            body: ["e": true, "verify_auth_token": verifyAuthToken, "content": enc],
            ac: ac
        )
        let dec = decryptEnvelope(outer)
        return (Self.int(dec["code"]) ?? -1) == 0
    }

    func fetchQuizChallenge(verifyAuthToken: String, salt: String) async throws -> PddQuizChallenge {
        let ac = try await genAnti()
        let inner: [String: Any] = [
            "anti_content": ac,
            "verify_auth_token": verifyAuthToken,
            "salt": salt
        ]
        guard let enc = encryptInner(inner) else {
            throw ExpressError.parseFailed(.pdd, "加密验证请求失败")
        }
        let (outer, _) = try await postQR(
            api: "/api/phantom/challenge_captcha",
            body: ["e": true, "verify_auth_token": verifyAuthToken, "content": enc],
            ac: ac
        )
        let dec = decryptEnvelope(outer)
        guard (Self.int(dec["code"]) ?? -1) == 0,
              let qid = Self.str(dec["question_id"]),
              let desc = dec["question_desc"] as? String else {
            throw ExpressError.parseFailed(.pdd, "无法获取安全问答题目")
        }
        var opts: [(String, String)] = []
        if let optDict = dec["options"] as? [String: Any] {
            for (k, v) in optDict.sorted(by: { $0.key < $1.key }) {
                opts.append((k, Self.str(v) ?? ""))
            }
        }
        return PddQuizChallenge(
            questionId: qid,
            desc: desc,
            style: Self.int(dec["question_style"]) ?? 0,
            correctCount: Self.int(dec["correct_answer_cnt"]) ?? 1,
            orderNumber: Self.int(dec["question_order"]) ?? 1,
            options: opts
        )
    }

    func submitQuizAnswer(verifyAuthToken: String, salt: String, questionId: String, selectedKeys: [String], orderNumber: Int) async throws -> (passed: Bool, retryNext: Bool) {
        let ac = try await genAnti()
        let body: [String: Any] = [
            "anti_content": ac,
            "verify_auth_token": verifyAuthToken,
            "useNativeAntiToken": true,
            "salt": salt,
            "question_id": Int(questionId) ?? questionId,
            "user_options": selectedKeys,
            "question_order_number": orderNumber
        ]
        let (json, _) = try await postQR(api: "/api/phantom/challenge_verify", body: body, ac: ac)
        let code = Self.int(json["code"]) ?? -1
        if code == 0 { return (true, false) }
        if code == 3002 { return (false, true) }
        return (false, false)
    }

    func build2FAWebViewURL(vat: String, ticket: String, secretKey: String) -> String {
        "https://mobile.yangkeduo.com/psnl_verification.html?VerifyAuthToken=\(ExpressFormEncoding.encode(vat))&secret_key=\(ExpressFormEncoding.encode(secretKey))&ticket=\(ExpressFormEncoding.encode(ticket))&from=qr_code_login"
    }

    private func encryptInner(_ dict: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let str = String(data: data, encoding: .utf8) else { return nil }
        return ExpressCrypto.aes128CBCEncrypt(plaintext: str, key: twoFAKey, iv: twoFAIV)
    }

    private func decryptEnvelope(_ outer: [String: Any]) -> [String: Any] {
        if (outer["e"] as? Bool) == true,
           let content = outer["content"] as? String,
           let plain = ExpressCrypto.aes128CBCDecrypt(base64Cipher: content, key: twoFAKey, iv: twoFAIV),
           let data = plain.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }
        return outer
    }

    private func postQR(api: String, body: [String: Any], ac: String) async throws -> ([String: Any], HTTPURLResponse) {
        guard let url = URL(string: "\(Self.base)\(api)?pdduid=0") else {
            throw ExpressError.networkError(.pdd, "无效 URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue(ac, forHTTPHeaderField: "anti-content")
        req.setValue("https://mobile.yangkeduo.com/login.html", forHTTPHeaderField: "Referer")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await noRedirectSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ExpressError.networkError(.pdd, "无效响应")
        }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        return (json, http)
    }

    // MARK: - Business APIs

    private func postApi(cred: ExpressCredential, api: String, body: [String: Any]) async throws -> [String: Any] {
        let ac = try await genAnti()
        guard let url = URL(string: "\(Self.base)\(api)") else {
            throw ExpressError.networkError(.pdd, "无效 URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue(ac, forHTTPHeaderField: "anti-content")
        req.setValue(cred.token, forHTTPHeaderField: "accesstoken")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = 18

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ExpressError.networkError(.pdd, "无效响应")
        }
        guard (200...299).contains(http.statusCode) else {
            throw ExpressError.networkError(.pdd, "HTTP \(http.statusCode)")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ExpressError.parseFailed(.pdd, "响应解析失败")
        }
        if let errCode = Self.str(json["error_code"]), !errCode.isEmpty, errCode != "0" {
            if errCode == "40001" { throw ExpressError.needRelogin(.pdd) }
            if errCode == "54001" { throw ExpressError.rateLimited(.pdd) }
            let msg = (json["error_msg"] as? String) ?? "接口错误"
            throw ExpressError.parseFailed(.pdd, "\(msg) (\(errCode))")
        }
        return json
    }

    func checkAlive(cred: ExpressCredential) async -> Bool {
        do {
            _ = try await postApi(cred: cred, api: "/api/express_trackbox/station/package", body: [:])
            return true
        } catch {
            return false
        }
    }

    func fetchIdentityCode(cred: ExpressCredential) async throws -> ExpressIdentityCode {
        let json = try await postApi(
            cred: cred,
            api: "/api/express_trackbox/generate_identification_code",
            body: ["entry_source": "WX"]
        )
        let result = json["result"] as? [String: Any] ?? [:]
        guard let code = result["identification_code"] as? String, !code.isEmpty else {
            throw ExpressError.parseFailed(.pdd, "未返回身份码")
        }
        var expireAt: Int64? = nil
        if let ms = (result["expire_mills"] as? NSNumber)?.int64Value, ms > 0 {
            expireAt = ms
        } else {
            expireAt = Int64(Date().timeIntervalSince1970 * 1000) + 580_000
        }
        return ExpressIdentityCode(platform: .pdd, type: .barcode, content: code, expireAt: expireAt)
    }

    func fetchExpressList(cred: ExpressCredential) async throws -> [ExpressParcel] {
        var byNo: [String: ExpressParcel] = [:]
        var order: [String] = []

        // Source 1: Express Assistant (paginated up to 5 pages)
        for page in 0..<5 {
            if page > 0 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            let body: [String: Any] = [
                "offset": page * 20,
                "count": 20,
                "channel": "express",
                "entry_source": "assistant_search",
                "status_type": 0,
                "query_type": 0
            ]
            guard let json = try? await postApi(cred: cred, api: "/api/express_trackbox/list", body: body),
                  let result = json["result"] as? [String: Any],
                  let list = result["track_info_list"] as? [[String: Any]] else {
                break
            }
            for t in list {
                guard let no = (t["tracking_number"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !no.isEmpty else { continue }
                let stCode = Self.int(t["status_type"]) ?? 0
                let status: ExpressStatus
                switch stCode {
                case 200: status = .inTransit
                case 400: status = .waitPickup
                case 500: status = .picked
                default: status = .unknown
                }
                let pickCode = Self.cleanPickCode(t["pick_code"] as? String)
                let summary = (t["goods_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (t["shipping_name"] as? String)
                let picUrl = t["pic_url"] as? String
                let trackDesc = (t["track_desc"] as? String) ?? ""
                let station = Self.extractStation(from: trackDesc, fallback: (t["status_type_desc"] as? String) ?? "拼多多快递")
                let rawStr = (try? JSONSerialization.data(withJSONObject: t)).flatMap { String(data: $0, encoding: .utf8) }

                let parcel = ExpressParcel(
                    id: no,
                    platform: .pdd,
                    station: station,
                    stationAddress: nil,
                    trackingNo: no,
                    pickupCode: pickCode,
                    pickupCodeSource: nil,
                    summary: summary,
                    imageUrl: picUrl,
                    status: status,
                    arrivedAt: nil,
                    raw: rawStr
                )
                if byNo[no] == nil { order.append(no) }
                byNo[no] = parcel
            }
            if list.count < 20 { break }
        }

        // Source 2: Duoduo Station on-shelf packages
        try? await Task.sleep(nanoseconds: 800_000_000)
        if let json = try? await postApi(cred: cred, api: "/api/express_trackbox/station/package", body: ["entry_source": "WX"]),
           let result = json["result"] as? [String: Any],
           let stations = result["combine_list"] as? [[String: Any]] {
            let df = DateFormatter()
            df.locale = Locale(identifier: "zh_CN")
            df.dateFormat = "yyyy-MM-dd HH:mm:ss"

            for st in stations {
                let stName = (st["company_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (st["address"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? "多多驿站"
                let stAddr = st["address"] as? String
                let pkgs = st["combine_track_list"] as? [[String: Any]] ?? []
                for p in pkgs {
                    guard let no = (p["tracking_number"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !no.isEmpty else { continue }
                    let pickCode = Self.cleanPickCode(p["pick_code"] as? String)
                    let summary = p["shipping_name"] as? String
                    let picUrl = p["pic_url"] as? String
                    let opTime = (p["operation_time"] as? String).flatMap { df.date(from: $0) }
                    let arrivedMs = opTime.map { Int64($0.timeIntervalSince1970 * 1000) }
                    let rawStr = (try? JSONSerialization.data(withJSONObject: p)).flatMap { String(data: $0, encoding: .utf8) }

                    if var existing = byNo[no] {
                        if existing.pickupCode == nil || existing.pickupCode?.isEmpty == true {
                            existing.pickupCode = pickCode
                        }
                        existing.station = stName
                        if existing.stationAddress == nil { existing.stationAddress = stAddr }
                        if existing.arrivedAt == nil { existing.arrivedAt = arrivedMs }
                        if existing.status != .picked { existing.status = .waitPickup }
                        if existing.summary == nil || existing.summary?.isEmpty == true { existing.summary = summary }
                        if existing.imageUrl == nil || existing.imageUrl?.isEmpty == true { existing.imageUrl = picUrl }
                        byNo[no] = existing
                    } else {
                        order.append(no)
                        byNo[no] = ExpressParcel(
                            id: no,
                            platform: .pdd,
                            station: stName,
                            stationAddress: stAddr,
                            trackingNo: no,
                            pickupCode: pickCode,
                            pickupCodeSource: nil,
                            summary: summary,
                            imageUrl: picUrl,
                            status: .waitPickup,
                            arrivedAt: arrivedMs,
                            raw: rawStr
                        )
                    }
                }
            }
        }

        return order.compactMap { byNo[$0] }
    }

    func fetchPickupCode(cred: ExpressCredential, trackingNo: String) async -> String? {
        if let list = try? await fetchExpressList(cred: cred),
           let hit = list.first(where: { $0.trackingNo == trackingNo }),
           let code = hit.pickupCode, !code.isEmpty {
            return code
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
        var shippingId = Self.str(rawDict["shipping_id"]) ?? ""
        var shippingName = Self.str(rawDict["shipping_name"]) ?? ""
        var orderSn = Self.str(rawDict["order_sn"]) ?? ""
        let sourceType = Self.str(rawDict["source_type"]) ?? "6"

        if shippingId.isEmpty || shippingName.isEmpty || orderSn.isEmpty {
            if let searchJson = try? await postApi(cred: cred, api: "/api/express_trackbox/express/tracking/search", body: ["tracking_number": no]),
               let res = searchJson["result"] as? [String: Any] {
                if shippingId.isEmpty { shippingId = Self.str(res["shipping_id"]) ?? "" }
                if shippingName.isEmpty { shippingName = Self.str(res["shipping_name"]) ?? "" }
                if orderSn.isEmpty, let jump = res["jump_url"] as? String,
                   let match = URPClient.firstMatch(in: jump, pattern: #"order_sn=([^&]+)"#) {
                    orderSn = match.removingPercentEncoding ?? match
                }
            }
        }

        var shippingObj: [String: Any]? = nil
        if Date() >= trackCooldownUntil, !shippingId.isEmpty {
            let ac = try await genAnti()
            let qs = "tracking_number=\(ExpressFormEncoding.encode(no))&entry_source=9&shipping_id=\(ExpressFormEncoding.encode(shippingId))&source_type=\(ExpressFormEncoding.encode(sourceType))"
            if let url = URL(string: "\(Self.base)/api/express/shipping/track?\(qs)") {
                var req = URLRequest(url: url)
                req.setValue(ac, forHTTPHeaderField: "anti-content")
                req.setValue(cred.token, forHTTPHeaderField: "accesstoken")
                if let (data, _) = try? await URLSession.shared.data(for: req),
                   let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if Self.str(obj["error_code"]) == "54001" {
                        trackCooldownUntil = Date().addingTimeInterval(90)
                    } else if let sh = obj["shipping"] as? [String: Any] {
                        shippingObj = sh
                    }
                }
            }
        }

        if shippingObj == nil {
            let body: [String: Any] = [
                "order_sn": orderSn,
                "shipping_id": shippingId,
                "shipping_name": shippingName,
                "tracking_number": no,
                "source_type": sourceType,
                "entry_source": 9,
                "partial_shipment_period": ""
            ]
            if let obj = try? await postApi(cred: cred, api: "/api/express/dsd/trackbox/shipping/track", body: body),
               let sh = obj["shipping"] as? [String: Any] {
                shippingObj = sh
            }
        }

        var tracks: [ExpressTrackPoint] = []
        var statusDesc: String? = item.status.label
        if let sh = shippingObj {
            if let st = Self.int(sh["shipping_status"]) {
                switch st {
                case 20, 200: statusDesc = "运输中"
                case 40, 400: statusDesc = "待取件"
                case 50, 500: statusDesc = "已签收"
                default: break
                }
            }
            let rawTraces = sh["traces"] as? [[String: Any]] ?? []
            for tr in rawTraces {
                let opName = (tr["statusTag"] as? String) ?? (tr["desc"] as? String) ?? (tr["op_name"] as? String)
                let opTime = (tr["time"] as? String) ?? (tr["op_time"] as? String) ?? (tr["scan_time"] as? String)
                let info = tr["info"] as? String
                tracks.append(ExpressTrackPoint(opName: opName, opTime: opTime, description: info))
            }
        }

        return ExpressDetail(
            trackingNo: no,
            statusDesc: statusDesc,
            courier: shippingName.isEmpty ? nil : shippingName,
            goodsName: item.summary,
            goodsImage: item.imageUrl,
            tracks: tracks
        )
    }

    // MARK: - Helpers

    private static func cleanPickCode(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .replacingOccurrences(of: "取件码", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func extractStation(from desc: String, fallback: String) -> String {
        if let rx1 = try? NSRegularExpression(pattern: #"到达\[([^\]]+)\]([^，。\s]{2,25})"#),
           let m = rx1.firstMatch(in: desc, range: NSRange(desc.startIndex..., in: desc)),
           m.numberOfRanges >= 3,
           let r1 = Range(m.range(at: 1), in: desc),
           let r2 = Range(m.range(at: 2), in: desc) {
            return String(desc[r1]) + String(desc[r2])
        }
        if desc.range(of: #"投递|派送|代收|驿站|放至|存放"#, options: .regularExpression) != nil,
           let inner = URPClient.firstMatch(in: desc, pattern: #"【([^】]+)】"#), !inner.isEmpty {
            return inner
        }
        return fallback.isEmpty ? "拼多多快递" : fallback
    }

    private static func str(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }

    private static func int(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }
}
