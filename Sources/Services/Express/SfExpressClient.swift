import Foundation

actor SfExpressClient {
    static let shared = SfExpressClient()

    // MIMP H5 Primary Path
    private static let mimpBase = "https://mcs-mimp-web.sf-express.com"
    private static let mimpSecret = "wwesldfs29aniversaryvdld29"
    private static let mimpSysCode = "MCS-MIMP-CORE"
    private static let mimpUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/144.0.0.0 Safari/537.36"
    private static let epochOffset: Int64 = 1_640_010_000

    // Legacy YJY-Auth (ant.yshoufa.com) Fallback
    private static let yjyBase = "https://ant.yshoufa.com"
    private static let yjySignSecret = "VMnINXNTHW9ij3Il"
    private static let yjyCryptoPrefix = "iYsM5rKhgq2NNoMX"
    private var lastYjyCallAt: Date = .distantPast

    private let noRedirectSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 18
        return URLSession(configuration: cfg, delegate: NoRedirectSessionDelegate.shared, delegateQueue: nil)
    }()

    // MARK: - Primary MIMP H5 SMS + Geetest Login

    func sendSmsCode(phone: String, geetest: SfGeetestValidate) async throws {
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanPhone.count >= 11 else {
            throw ExpressError.parseFailed(.sf, "请输入正确的手机号")
        }
        let body: [String: Any] = [
            "sendMobile": cleanPhone,
            "captcha_args": [
                "lot_number": geetest.lot_number,
                "captcha_output": geetest.captcha_output,
                "pass_token": geetest.pass_token,
                "gen_time": geetest.gen_time
            ]
        ]
        let (json, _) = try await postMimp(
            path: "/mcs-mimp/sendValidCode",
            body: body,
            cookie: nil,
            referer: "\(Self.mimpBase)/login"
        )
        try checkMimpSuccess(json)
    }

    func loginByMobile(phone: String, smsCode: String) async throws -> ExpressCredential {
        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCode = smsCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCode.isEmpty else {
            throw ExpressError.parseFailed(.sf, "请输入短信验证码")
        }
        let body: [String: Any] = [
            "channel": "WEIXIN",
            "mobile": cleanPhone,
            "validCode": cleanCode,
            "from": "weixin"
        ]
        let (json, http) = try await postMimp(
            path: "/mcs-mimp/loginByMobile",
            body: body,
            cookie: nil,
            referer: "\(Self.mimpBase)/login"
        )
        try checkMimpSuccess(json)

        let store = FlatCookieStore()
        store.absorb(response: http)
        let hasSession = (store["sessionId"] != nil) || (store["JSESSIONID"] != nil) || (store["_login_user_id_"] != nil)
        guard hasSession else {
            throw ExpressError.parseFailed(.sf, "登录成功但未收到会话 Cookie")
        }

        let cookieHeader = store.header()
        var extra: [String: String] = ["mobile": cleanPhone, "mimp": "1"]
        // Immediately attempt to mint permanent 10-char staticSeg (non-fatal if deferred)
        if let seg = try? await mintStaticSeg(cookieHeader: cookieHeader) {
            extra["staticSeg"] = seg
        }
        return ExpressCredential(platform: .sf, token: cookieHeader, extra: extra)
    }

    private func mintStaticSeg(cookieHeader: String) async throws -> String {
        let (json, _) = try await postMimp(
            path: "/mcs-mimp/commonPost/~memberManage~studentService~createIdentityCode",
            body: [:],
            cookie: cookieHeader,
            referer: "\(Self.mimpBase)/origin/a/mimp-member-right/campusZoneId"
        )
        guard (json["success"] as? Bool) == true,
              let obj = json["obj"] as? String, !obj.isEmpty else {
            throw ExpressError.needRelogin(.sf)
        }
        guard let range = obj.range(of: "ACS") else {
            throw ExpressError.parseFailed(.sf, "顺丰身份码格式异常")
        }
        let seg = String(obj[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard seg.count == 10 else {
            throw ExpressError.parseFailed(.sf, "顺丰身份码后缀长度异常")
        }
        return seg
    }

    // MARK: - Session Check & Identity Code

    func checkAlive(cred: ExpressCredential) async -> Bool {
        if let seg = cred.extra["staticSeg"], seg.count == 10 {
            return true
        }
        if cred.extra["mimp"] == "1" {
            return true
        }
        // Legacy YJY-Auth JWT check
        if isJwtExpired(cred.token) { return false }
        do {
            _ = try await callYjy(cred: cred, method: "GET", path: "/e-uc/user/v2/loginUserInfo", query: [:], body: nil)
            return true
        } catch {
            return false
        }
    }

    /// Returns `(code, newlyMintedStaticSeg)` so caller can persist `staticSeg` into Keychain.
    func fetchIdentityCode(cred: ExpressCredential) async throws -> (code: ExpressIdentityCode, newStaticSeg: String?) {
        if let seg = cred.extra["staticSeg"], seg.count == 10 {
            return (makeOfflineCode(staticSeg: seg), nil)
        }
        if cred.extra["mimp"] == "1" {
            let seg = try await mintStaticSeg(cookieHeader: cred.token)
            return (makeOfflineCode(staticSeg: seg), seg)
        }
        // Legacy YJY-Auth
        let data = try await callYjy(cred: cred, method: "POST", path: "/e-mini/mini/credentialPerson", query: [:], body: "{}")
        guard let rawCode = data as? String, !rawCode.isEmpty else {
            throw ExpressError.parseFailed(.sf, "未返回顺丰身份码")
        }
        var seg: String? = nil
        if let r = rawCode.range(of: "ACS") {
            let s = String(rawCode[r.upperBound...])
            if s.count == 10 { seg = s }
        }
        let expireAt = Int64(Date().timeIntervalSince1970 * 1000) + 180_000
        return (ExpressIdentityCode(platform: .sf, type: .barcode, content: rawCode, expireAt: expireAt), seg)
    }

    private func makeOfflineCode(staticSeg: String) -> ExpressIdentityCode {
        let nowSec = Int64(Date().timeIntervalSince1970)
        let content = "\(nowSec - Self.epochOffset)ACS\(staticSeg)"
        let expireAt = Int64(Date().timeIntervalSince1970 * 1000) + 180_000
        return ExpressIdentityCode(platform: .sf, type: .barcode, content: content, expireAt: expireAt)
    }

    // MARK: - Parcel List & Detail

    func fetchExpressList(cred: ExpressCredential, page: Int) async throws -> [ExpressParcel] {
        if cred.extra["mimp"] == "1" {
            guard page == 1 else { return [] }
            let (json, _) = try await postMimp(
                path: "/mcs-mimp/commonPost/~memberManage~studentService~queryStudentWaittingWaybill",
                body: [:],
                cookie: cred.token,
                referer: "\(Self.mimpBase)/origin/a/mimp-member-right/campusZoneId"
            )
            guard (json["success"] as? Bool) == true else {
                throw ExpressError.needRelogin(.sf)
            }
            let list = json["obj"] as? [[String: Any]] ?? []
            return list.map { row in
                let store = (row["storeName"] as? String) ?? ""
                let pick = (row["pickUpCode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanPick = (pick?.isEmpty == false) ? pick : nil
                let wType = Self.str(row["waitingPickType"]) ?? ""
                let fengchao = (wType == "1")
                let idStr = "\(store)|\(cleanPick ?? "")|\(wType)"
                let stationName = store.isEmpty ? (fengchao ? "丰巢柜" : "顺丰校园驿站") : (fengchao ? "\(store)（丰巢柜）" : store)
                var parts: [String] = []
                if let orig = row["originateContacts"] as? String, !orig.isEmpty { parts.append("寄 \(orig)") }
                if let dest = row["destinationContacts"] as? String, !dest.isEmpty { parts.append("收 \(dest)") }
                let summary = parts.isEmpty ? nil : parts.joined(separator: " · ")
                let rawStr = (try? JSONSerialization.data(withJSONObject: row)).flatMap { String(data: $0, encoding: .utf8) }
                return ExpressParcel(
                    id: idStr == "||" ? "campus-\(UUID().uuidString.prefix(6))" : idStr,
                    platform: .sf,
                    station: stationName,
                    stationAddress: nil,
                    trackingNo: nil,
                    pickupCode: cleanPick,
                    pickupCodeSource: nil,
                    summary: summary,
                    imageUrl: nil,
                    status: .waitPickup,
                    arrivedAt: nil,
                    raw: rawStr
                )
            }
        }

        // Legacy YJY-Auth searchWaybill
        let bodyStr = #"{"pageNum":\#(page),"pageSize":10,"scanFlag":false}"#
        let data = try await callYjy(cred: cred, method: "POST", path: "/e-mini/mini/searchWaybill", query: [:], body: bodyStr)
        let dict = data as? [String: Any] ?? [:]
        let records = dict["records"] as? [[String: Any]] ?? []
        return records.compactMap { row in
            guard let bill = (row["billCode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !bill.isEmpty else { return nil }
            let station = (row["stationName"] as? String) ?? "顺丰驿收发"
            let pick = (row["pickupCode"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let inTime = (row["inTime"] as? NSNumber)?.int64Value
            let state = (row["state"] as? String) ?? ""
            let hasOut = row["outTime"] != nil && !(row["outTime"] is NSNull)
            let status: ExpressStatus
            if state == "wait_out_warehouse" { status = .waitPickup }
            else if state == "already_out_warehouse" || hasOut { status = .picked }
            else { status = .unknown }
            let rawStr = (try? JSONSerialization.data(withJSONObject: row)).flatMap { String(data: $0, encoding: .utf8) }
            return ExpressParcel(
                id: bill,
                platform: .sf,
                station: station,
                stationAddress: nil,
                trackingNo: bill,
                pickupCode: (pick?.isEmpty == false) ? pick : nil,
                pickupCodeSource: nil,
                summary: nil,
                imageUrl: nil,
                status: status,
                arrivedAt: inTime,
                raw: rawStr
            )
        }
    }

    func fetchDetail(cred: ExpressCredential, item: ExpressParcel) async throws -> ExpressDetail {
        let no = item.trackingNo ?? item.id
        if cred.extra["mimp"] == "1" {
            return ExpressDetail(trackingNo: no, statusDesc: item.status.label, courier: "顺丰速运", goodsName: item.summary)
        }
        let data = try await callYjy(
            cred: cred,
            method: "GET",
            path: "/e-order/order/mini/route/detail",
            query: ["billCode": no, "expressBrandCode": "SF"],
            body: nil
        )
        let tracks = Self.findTrackPoints(in: data)
        return ExpressDetail(trackingNo: no, statusDesc: item.status.label, courier: "顺丰速运", goodsName: item.summary, tracks: tracks)
    }

    // MARK: - MIMP HTTP Helper

    private func postMimp(path: String, body: [String: Any], cookie: String?, referer: String) async throws -> ([String: Any], HTTPURLResponse) {
        guard let url = URL(string: Self.mimpBase + path) else {
            throw ExpressError.networkError(.sf, "无效顺丰接口地址")
        }
        let ts = String(Int64(Date().timeIntervalSince1970 * 1000))
        let sig = ExpressCrypto.md5Hex("token=\(Self.mimpSecret)&timestamp=\(ts)&sysCode=\(Self.mimpSysCode)")

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.mimpUA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue(ts, forHTTPHeaderField: "timestamp")
        req.setValue(sig, forHTTPHeaderField: "signature")
        req.setValue(Self.mimpSysCode, forHTTPHeaderField: "sysCode")
        req.setValue("weixin", forHTTPHeaderField: "channel")
        req.setValue("OTHER", forHTTPHeaderField: "platform")
        req.setValue(Self.mimpBase, forHTTPHeaderField: "Origin")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        if let cookie, !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await noRedirectSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ExpressError.networkError(.sf, "无效响应")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ExpressError.parseFailed(.sf, "顺丰响应解析失败")
        }
        return (json, http)
    }

    private func checkMimpSuccess(_ json: [String: Any]) throws {
        let errCode = Self.str(json["errorCode"]) ?? ""
        let ok = (json["success"] as? Bool) ?? true
        if !ok || (!errCode.isEmpty && errCode.lowercased() != "null") {
            let msg = (json["errorMessage"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (json["message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (errCode.isEmpty ? "顺丰请求失败" : "错误码 \(errCode)")
            throw ExpressError.parseFailed(.sf, msg)
        }
    }

    // MARK: - Legacy YJY-Auth Signed Request + AES-ECB Decryption

    private func callYjy(cred: ExpressCredential, method: String, path: String, query: [String: String], body: String?) async throws -> Any {
        // Respect 3s+ throttle
        let elapsed = Date().timeIntervalSince(lastYjyCallAt)
        let minGap = 3.0 + Double.random(in: 0..<0.8)
        if elapsed < minGap {
            try? await Task.sleep(nanoseconds: UInt64((minGap - elapsed) * 1_000_000_000))
        }
        lastYjyCallAt = Date()

        let nonce = UUID().uuidString.lowercased()
        let ts = String(Int64(Date().timeIntervalSince1970 * 1000))
        var fields: [String: String] = [
            "METHOD": method.uppercased(),
            "X-Ca-Sign-Type": "MD5",
            "X-Ca-Nonce": nonce,
            "X-Ca-Timestamp": ts,
            "YJY-Auth": cred.token
        ]
        for (k, v) in query { fields[k] = v }
        if let body, !body.isEmpty {
            fields["BODY"] = ExpressCrypto.md5Hex(body)
        }
        let sortedPart = fields
            .filter { !$0.value.isEmpty }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "&")
        let toSign = sortedPart.isEmpty ? "key=\(Self.yjySignSecret)" : "\(sortedPart)&key=\(Self.yjySignSecret)"
        let sig = ExpressCrypto.md5Hex(toSign)

        var urlStr = Self.yjyBase + path
        if !query.isEmpty {
            let qs = query.map { "\(ExpressFormEncoding.encode($0.key))=\(ExpressFormEncoding.encode($0.value))" }.joined(separator: "&")
            urlStr += "?\(qs)"
        }
        guard let url = URL(string: urlStr) else {
            throw ExpressError.networkError(.sf, "无效驿收发 URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method.uppercased()
        req.setValue("MD5", forHTTPHeaderField: "X-Ca-Sign-Type")
        req.setValue(nonce, forHTTPHeaderField: "X-Ca-Nonce")
        req.setValue(ts, forHTTPHeaderField: "X-Ca-Timestamp")
        req.setValue(sig, forHTTPHeaderField: "X-Ca-Signature")
        req.setValue(cred.token, forHTTPHeaderField: "YJY-Auth")
        if let body {
            req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = Data(body.utf8)
        }
        req.timeoutInterval = 18

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw ExpressError.networkError(.sf, "无效响应")
        }
        if http.statusCode == 401 { throw ExpressError.needRelogin(.sf) }
        if http.statusCode == 400 { throw ExpressError.signFailed(.sf, "HTTP 400") }

        guard var env = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ExpressError.parseFailed(.sf, "响应解析失败")
        }
        if let k = env["k"] as? String, let v = env["v"] as? String, !k.isEmpty, !v.isEmpty {
            let aesKey = ExpressCrypto.sha1Data(Self.yjyCryptoPrefix + k).prefix(16)
            if let plain = ExpressCrypto.aes128ECBDecrypt(base64Cipher: v, key: Data(aesKey)),
               let decrypted = try? JSONSerialization.jsonObject(with: plain) as? [String: Any] {
                env = decrypted
            }
        }
        let code = Self.str(env["code"]) ?? ""
        if code == "e-mini_200_B_101" { throw ExpressError.needRelogin(.sf) }
        let ok = (env["success"] as? Bool) == true || code == "200"
        guard ok else {
            throw ExpressError.parseFailed(.sf, (env["msg"] as? String) ?? (env["message"] as? String) ?? "驿收发错误 \(code)")
        }
        return env["data"] ?? [:]
    }

    private func isJwtExpired(_ jwt: String) -> Bool {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return false }
        var b64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        guard let d = Data(base64Encoded: b64),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let exp = (obj["exp"] as? NSNumber)?.int64Value else { return false }
        return Int64(Date().timeIntervalSince1970) >= exp
    }

    private static func findTrackPoints(in any: Any) -> [ExpressTrackPoint] {
        let timeKeys = ["acceptTime", "opTime", "time", "scanTime", "operTime"]
        let descKeys = ["remark", "opDesc", "description", "content", "desc", "opName"]
        if let arr = any as? [[String: Any]], !arr.isEmpty {
            let first = arr[0]
            if timeKeys.contains(where: { first[$0] != nil }) && descKeys.contains(where: { first[$0] != nil }) {
                return arr.map { row in
                    let t = timeKeys.compactMap { row[$0] as? String }.first
                    let d = descKeys.compactMap { row[$0] as? String }.first
                    return ExpressTrackPoint(opName: row["opName"] as? String, opTime: t, description: d)
                }
            }
        }
        if let dict = any as? [String: Any] {
            for (_, v) in dict {
                let found = findTrackPoints(in: v)
                if !found.isEmpty { return found }
            }
        }
        return []
    }

    private static func str(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber { return n.stringValue }
        return nil
    }
}
