import Foundation

enum UJingError: LocalizedError {
    case api(code: Int, message: String)
    var errorDescription: String? {
        switch self { case .api(_, let msg): return msg }
    }
}

/// Complete Swift port of `UJingApi.kt` (Dual-channel Weex ZA/BA/DA/FA + H5 CA/).
final class UJingClient {
    static let shared = UJingClient()
    static let base = "https://phoenix.ujing.online/api/v1/"
    private static let appVersion = "2.4.14"
    private static let weexVersion = "1.1.68"

    // 10-minute water session cache (cd -> (subjectId, timestamp))
    private var waterSessionCache: [String: (subjectId: Int, at: Date)] = [:]

    private init() {}

    // MARK: - Core Dual-Channel Request

    private func request(
        channel: String, // ZA, BA, CA, DA, FA
        method: String,
        path: String,
        body: [String: Any]? = nil,
        token: String? = nil,
        timeout: TimeInterval = 22
    ) async throws -> (code: Int, message: String, data: Any?) {
        let isH5 = (channel == "CA")
        let fullURLStr = isH5 ? "\(Self.base)CA/\(path)" : "\(Self.base)\(path)"
        guard let url = URL(string: fullURLStr) else {
            throw UJingError.api(code: -1, message: "无效请求地址")
        }

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(channel, forHTTPHeaderField: "x-app-code")
        req.setValue(Self.appVersion, forHTTPHeaderField: "x-app-version")
        if isH5 {
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        } else {
            req.setValue("HUAWEI", forHTTPHeaderField: "x-mobile-brand")
            req.setValue("HBN-AL00", forHTTPHeaderField: "x-mobile-model")
            req.setValue("", forHTTPHeaderField: "x-mobile-id")
            req.setValue(Self.weexVersion, forHTTPHeaderField: "weex-version")
            req.setValue("identity", forHTTPHeaderField: "accept-encoding")
            req.setValue("okhttp/4.3.1", forHTTPHeaderField: "User-Agent")
            if body != nil {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        if let tok = token, !tok.isEmpty {
            req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        }
        if let body = body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, http) = try await HTTPHelper.send(req, timeout: timeout)
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if (200...299).contains(http.statusCode) && (text.isEmpty || (!text.hasPrefix("{") && !text.hasPrefix("["))) {
            return (0, "OK", nil)
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw UJingError.api(code: http.statusCode, message: "服务器返回异常（HTTP \(http.statusCode)）")
        }
        let code = (obj["code"] as? Int) ?? -1
        let msg = (obj["message"] as? String) ?? (obj["msg"] as? String) ?? "请求失败(\(code))"
        let payload = obj["data"]
        if code == 0 { return (0, msg, payload) }
        if code == 1703, let d = payload as? [String: Any], (d["errorCode"] as? Int) == 0 {
            return (0, msg, payload)
        }
        throw UJingError.api(code: code, message: msg)
    }

    // MARK: - Auth (ZA)

    /// Note double v1: /api/v1/v1/captcha
    func sendCaptcha(mobile: String, voice: Bool = false) async throws {
        let type = voice ? 3 : 1
        _ = try await request(
            channel: "ZA",
            method: "GET",
            path: "v1/captcha?mobile=\(mobile)&type=\(type)&sessionId=AFS_SWITCH_OFF&token=AFS_SWITCH_OFF&sig=AFS_SWITCH_OFF"
        )
    }

    func login(mobile: String, captcha: String) async throws -> UJingAccount {
        let res = try await request(channel: "ZA", method: "POST", path: "login", body: [
            "mobile": mobile,
            "captcha": captcha
        ])
        guard let d = res.data as? [String: Any], let token = d["token"] as? String, !token.isEmpty else {
            throw UJingError.api(code: -1, message: "登录未返回凭证")
        }
        return UJingAccount(
            token: token,
            mobile: (d["mobile"] as? String) ?? mobile,
            nick: (d["nickName"] as? String) ?? "",
            userId: "\(d["userId"] ?? d["id"] ?? "")",
            serviceSubjectId: (d["serviceSubjectId"] as? Int) ?? 38057,
            college: (d["college"] as? String) ?? "",
            loginAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
    }

    // MARK: - Balance & Recharge (BA)

    func fetchBalance(token: String, subjectId: Int) async throws -> (totalFen: Int, giftFen: Int) {
        let res = try await request(channel: "BA", method: "GET", path: "bill/user/balance?serviceSubjectId=\(subjectId)", token: token)
        guard let d = res.data as? [String: Any] else { return (0, 0) }
        let recharge = (d["rechargeBalance"] as? Int) ?? 0
        let gift = (d["giftBalance"] as? Int) ?? 0
        return (recharge + gift, gift)
    }

    func fetchRechargeTiers(token: String) async throws -> [RechargeTier] {
        let res = try await request(channel: "BA", method: "GET", path: "app/bill/recharge/itemV2", token: token)
        guard let d = res.data as? [String: Any], let list = d["list"] as? [[String: Any]] else { return [] }
        return list.map { r in
            RechargeTier(
                id: "\(r["id"] ?? UUID().uuidString)",
                priceFen: (r["price"] as? Int) ?? 0,
                giftFen: (r["giftAmount"] as? Int) ?? 0
            )
        }
    }

    func createRechargeOrder(token: String, subjectId: Int, priceFen: Int) async throws -> String {
        let res = try await request(channel: "BA", method: "POST", path: "bill/recharge/create", body: [
            "serviceSubjectId": subjectId,
            "totalFee": priceFen,
            "channel": "alipay",
            "redPacketId": 0,
            "branchType": 0,
            "payVersion": 1
        ], token: token)
        if let d = res.data as? [String: Any],
           let payInfo = d["payInfo"] as? [String: Any],
           let orderInfo = payInfo["orderInfo"] as? String, !orderInfo.isEmpty {
            return orderInfo
        }
        throw UJingError.api(code: -1, message: "未获取到支付宝充值参数")
    }

    func fetchRechargeBills(token: String, subjectId: Int) async throws -> [UJingUnifiedOrder] {
        let res = try await request(channel: "BA", method: "POST", path: "app/bill/recharge/list", body: [
            "skip": 0, "limit": 30, "serviceSubjectId": subjectId
        ], token: token)
        let list = (res.data as? [[String: Any]]) ?? []
        return list.map { r in
            let feeFen = (r["totalFee"] as? Int) ?? 0
            let giftFen = (r["giftAmount"] as? Int) ?? 0
            let rawTime = (r["CreatedAt"] as? String) ?? (r["createdAt"] as? String) ?? ""
            let channel = (r["rechargeChannelName"] as? String) ?? "支付宝"
            let paid = (r["payFlag"] as? Int) == 2
            return UJingUnifiedOrder(
                id: "rc-\(r["orderNo"] ?? UUID().uuidString)",
                category: "充值",
                storeName: "店铺小票充值（\(channel)）",
                deviceNo: "\(r["orderNo"] ?? "")",
                createdAt: DateFormatters.formatUTCToLocal(rawTime),
                amountText: String(format: "+¥%.2f", Double(feeFen) / 100.0),
                statusText: paid ? "已到账" : "待支付",
                detailNote: giftFen > 0 ? String(format: "含赠金 ¥%.2f", Double(giftFen) / 100.0) : ""
            )
        }
    }

    // MARK: - Washer (BA)

    func fetchCampusWasherStores(token: String, lat: Double = 39.060886, lon: Double = 117.107388) async throws -> [WasherStore] {
        var byId: [String: WasherStore] = [:]
        let keywords = ["东苑", "西苑", "北苑", "南苑", ""]
        for kw in keywords {
            let encKw = kw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            let kwParam = kw.isEmpty ? "" : "&keyword=\(encKw)"
            let path = "stores/near?lat=\(lat)&lont=\(lon)&page=1&size=50&scope=20000&mode=BA\(kwParam)"
            if let res = try? await request(channel: "BA", method: "GET", path: path, token: token),
               let d = res.data as? [String: Any],
               let list = d["storeList"] as? [[String: Any]] {
                for s in list {
                    let id = "\(s["id"] ?? "")"
                    guard !id.isEmpty else { continue }
                    let name = (s["name"] as? String) ?? "洗衣房"
                    let dist = (s["distance"] as? Double) ?? 0
                    let subj = ((s["serviceSubject"] as? [String: Any])?["name"] as? String) ?? ""
                    let infoArr = (s["storeInfo"] as? [[String: Any]]) ?? []
                    let summaries = infoArr.map { row in
                        WasherDeviceSummary(
                            name: (row["name"] as? String) ?? "设备",
                            access: (row["access"] as? Int) ?? 0,
                            num: (row["num"] as? Int) ?? 0
                        )
                    }
                    byId[id] = WasherStore(id: id, name: name, distanceKm: dist, subjectName: subj, summaries: summaries)
                }
            }
        }
        return byId.values.sorted { $0.distanceKm < $1.distanceKm }
    }

    func fetchWasherStoreDetail(token: String, storeId: String) async throws -> (tags: [WasherDeviceTag], notice: String) {
        let res = try await request(channel: "BA", method: "GET", path: "app/washer/store/info?storeId=\(storeId)", token: token)
        guard let d = res.data as? [String: Any] else { return ([], "") }
        let tags = ((d["deviceTags"] as? [[String: Any]]) ?? []).map { r in
            WasherDeviceTag(
                deviceTypeId: "\(r["deviceTypeId"] ?? "")",
                deviceTypeName: (r["deviceTypeName"] as? String) ?? "设备",
                idleNum: (r["idleNum"] as? Int) ?? 0,
                totalNum: (r["totalNum"] as? Int) ?? 0
            )
        }
        let notice = ((d["notification"] as? [String: Any])?["content"] as? String) ?? ""
        return (tags, notice)
    }

    func scanWasherQR(token: String, qrCode: String) async throws -> (deviceId: String, deviceTypeId: String, enabled: Bool, reason: String) {
        let res = try await request(channel: "BA", method: "POST", path: "devices/scanWasherCode", body: ["qrCode": qrCode], token: token)
        guard let d = res.data as? [String: Any], let r = d["result"] as? [String: Any] else {
            throw UJingError.api(code: -1, message: "无法识别该洗衣机二维码")
        }
        return (
            "\(r["deviceId"] ?? "")",
            "\(r["deviceTypeId"] ?? "")",
            (r["createOrderEnabled"] as? Bool) ?? true,
            (r["reason"] as? String) ?? ""
        )
    }

    func fetchWasherPrograms(token: String, storeId: String, deviceTypeId: String, deviceId: String = "") async throws -> [WasherProgram] {
        let path = deviceId.isEmpty
            ? "app/washer/devices/program/info?storeId=\(storeId)&deviceTypeId=\(deviceTypeId)"
            : "app/washer/devices/program/info?deviceId=\(deviceId)"
        let res = try await request(channel: "BA", method: "GET", path: path, token: token)
        guard let d = res.data as? [String: Any], let list = d["deviceWashModel"] as? [[String: Any]] else { return [] }
        return list.compactMap { m in
            if (m["hide"] as? Int) == 1 { return nil }
            let wid = (m["workModelId"] as? NSNumber)?.int64Value ?? 0
            var addParams: [String: String] = [:]
            if let ap = m["additionParams"] as? [[String: Any]] {
                for p in ap {
                    if let key = p["key"] as? String,
                       let opts = p["options"] as? [[String: Any]],
                       let firstId = opts.first?["id"] {
                        addParams[key] = "\(firstId)"
                    }
                }
            }
            var addons: [WasherAddonFeature] = []
            if let ad = m["additionDevices"] as? [String: Any],
               let feats = ad["washingPartnerFeature"] as? [[String: Any]] {
                for f in feats {
                    let opts = ((f["options"] as? [[String: Any]]) ?? []).map { o in
                        WasherAddonOption(id: "\(o["id"] ?? "")", name: (o["name"] as? String) ?? "", priceFen: (o["price"] as? Int) ?? 0)
                    }
                    addons.append(WasherAddonFeature(
                        key: (f["key"] as? String) ?? "",
                        name: (f["name"] as? String) ?? "",
                        tip: (f["tip"] as? String) ?? "",
                        options: opts
                    ))
                }
            }
            let dryOpts = ((m["additionDryTime"] as? [String: Any])?["options"] as? [Int]) ?? []
            return WasherProgram(
                workModelId: wid,
                workModelName: (m["workModelName"] as? String) ?? "标准洗",
                basePriceFen: (m["basePrice"] as? Int) ?? 0,
                timeMinutes: (m["time"] as? Int) ?? 30,
                tags: (m["tags"] as? [String]) ?? [],
                description: (m["description"] as? String) ?? "",
                additionParams: addParams,
                addons: addons,
                dryTimeOptions: dryOpts
            )
        }
    }

    func fetchWasherSelfCleanId(token: String, storeId: String, deviceTypeId: String) async -> String? {
        guard let res = try? await request(channel: "BA", method: "GET", path: "devices/reserve?storeId=\(storeId)&deviceTypeId=\(deviceTypeId)", token: token),
              let d = res.data as? [String: Any],
              let devs = d["devices"] as? [[String: Any]],
              let first = devs.first,
              let feats = first["feature"] as? [[String: Any]] else { return nil }
        for f in feats where (f["key"] as? String) == "selfCleanId" {
            if let opts = f["options"] as? [[String: Any]], let id = opts.first?["id"] {
                return "\(id)"
            }
        }
        return nil
    }

    func createWasherOrder(
        token: String,
        storeId: String,
        deviceTypeId: String,
        deviceId: String,
        program: WasherProgram,
        selectedAddons: [String: String],
        selfCleanId: String?,
        dryMinutes: Int?,
        isDryerType: Bool = false
    ) async throws -> Int64 {
        var body: [String: Any] = [
            "type": isDryerType ? 2 : 1,
            "deviceTypeId": deviceTypeId,
            "deviceId": deviceId,
            "deviceWashModelId": program.workModelId,
            "storeId": storeId
        ]
        for (k, v) in program.additionParams { body[k] = v }
        for (k, v) in selectedAddons where !v.isEmpty { body[k] = v }
        if let sc = selfCleanId, !sc.isEmpty { body["selfCleanId"] = sc }
        if let dm = dryMinutes, dm > 0 { body["dryTime"] = max(1, dm / 10) }

        let res = try await request(channel: "BA", method: "POST", path: "orders/create", body: body, token: token)
        guard let d = res.data as? [String: Any],
              let oid = (d["orderId"] as? NSNumber)?.int64Value ?? (d["id"] as? NSNumber)?.int64Value else {
            throw UJingError.api(code: -1, message: "下单未返回订单号")
        }
        return oid
    }

    func fetchLastRunningWasher(token: String) async -> WasherRunningOrder? {
        guard let res = try? await request(channel: "BA", method: "GET", path: "home/order/lastRunning", token: token),
              let d = res.data as? [String: Any],
              let oid = (d["orderId"] as? NSNumber)?.int64Value, oid > 0 else { return nil }
        let price = (d["payPrice"] as? Double) ?? (d["orderPrice"] as? Double) ?? (d["price"] as? Double) ?? (d["totalPrice"] as? Double) ?? 0
        return WasherRunningOrder(
            orderId: oid,
            status: "\(d["status"] ?? "")",
            statusRemark: (d["statusRemark"] as? String) ?? "",
            remainTimeSec: (d["remainTime"] as? Int) ?? 0,
            payFlag: (d["payFlag"] as? Int) ?? 0,
            workModel: (d["workModel"] as? String) ?? "",
            deviceNo: (d["deviceNo"] as? String) ?? "",
            storeName: (d["storeName"] as? String) ?? "",
            deviceTypeName: (d["deviceTypeName"] as? String) ?? "",
            priceYuan: price
        )
    }

    /// action: start | stop | continue | restart | selfClean
    func controlWasher(token: String, orderId: Int64, action: String) async throws {
        _ = try await request(channel: "BA", method: "GET", path: "orders/\(orderId)/control/\(action)", token: token)
    }

    func cancelWasher(token: String, orderId: Int64) async throws {
        _ = try await request(channel: "BA", method: "POST", path: "orders/\(orderId)/cancel", body: ["orderId": orderId], token: token)
    }

    func payOrder(token: String, orderId: String, useTicketBalance: Bool, channelCode: String = "BA") async -> UJingPayResult {
        do {
            if useTicketBalance {
                let path = "payment/arguments?channel=ticketPay&orderId=\(orderId)&payVersion=1&couponId=&isUseRedPacket=false&redPacketId=0&alipayF2FNoAds=false&branchType=0&jumpToAliMini=false"
                let res = try await request(channel: channelCode, method: "GET", path: path, token: token)
                return parsePayArguments(res.data)
            } else {
                // Query available payment methods first for BA
                var chosenChannel = "alipay"
                var branchType = 0
                var chooseSign = 0
                if channelCode == "BA",
                   let mRes = try? await request(channel: "BA", method: "GET", path: "payment/methods?orderId=\(orderId)", token: token),
                   let mList = mRes.data as? [[String: Any]] {
                    let valid = mList.filter { ($0["needUpgrade"] as? Bool) != true }
                    for pref in ["alipayF2F", "alipay"] {
                        if let hit = valid.first(where: { ($0["channel"] as? String) == pref }) {
                            chosenChannel = pref
                            branchType = (hit["branchType"] as? Int) ?? 0
                            let signed = ((hit["isPaymentSignAgreen"] as? Bool) == true) || ((hit["paymentSigned"] as? Bool) == true)
                            chooseSign = signed ? 1 : 0
                            break
                        }
                    }
                }
                let path = "payment/arguments?channel=\(chosenChannel)&orderId=\(orderId)&payVersion=1&couponId=&isUseRedPacket=false&redPacketId=0&alipayF2FNoAds=false&branchType=\(branchType)&chooseSign=\(chooseSign)&jumpToAliMini=false"
                let res = try await request(channel: channelCode, method: "GET", path: path, token: token)
                return parsePayArguments(res.data)
            }
        } catch let UJingError.api(code, msg) {
            if code == 2317 { return .insufficientBalance(msg) }
            return .failed(msg)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func parsePayArguments(_ raw: Any?) -> UJingPayResult {
        guard let d = raw as? [String: Any] else { return .failed("支付参数为空") }
        if (d["skipPay"] as? Bool) == true { return .paidImmediately }
        if (d["jumpToQuery"] as? Bool) == true { return .needsPoll }
        if let payInfo = d["payInfo"] as? [String: Any] {
            if let url = payInfo["url"] as? String, !url.isEmpty { return .openAlipayURL(url) }
            if let orderInfo = payInfo["orderInfo"] as? String, !orderInfo.isEmpty { return .alipayOrderInfo(orderInfo) }
        }
        return .paidImmediately
    }

    func fetchWasherHistory(token: String) async -> [UJingUnifiedOrder] {
        guard let res = try? await request(channel: "BA", method: "GET", path: "orders/history", token: token),
              let list = res.data as? [[String: Any]] else { return [] }
        return list.map { r in
            let price = (r["payPrice"] as? Double) ?? 0
            return UJingUnifiedOrder(
                id: "w-\(r["orderId"] ?? r["orderNo"] ?? UUID().uuidString)",
                category: "洗衣",
                storeName: (r["storeName"] as? String) ?? "洗衣房",
                deviceNo: (r["deviceNo"] as? String) ?? "",
                createdAt: DateFormatters.formatUTCToLocal((r["createAt"] as? String) ?? ""),
                amountText: String(format: "¥%.2f", price),
                statusText: (r["statusRemark"] as? String) ?? ""
            )
        }
    }

    // MARK: - Water (CA - H5 channel)

    static func parseWaterQR(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let comps = URLComponents(string: trimmed),
           let cd = comps.queryItems?.first(where: { $0.name == "cd" })?.value,
           !cd.isEmpty, !cd.allSatisfy({ $0 == "0" }) {
            return cd
        }
        if trimmed.lowercased().contains("ka") && !trimmed.contains("cd=") { return nil }
        if trimmed.count >= 20 && trimmed.allSatisfy({ $0.isLetter || $0.isNumber }) && !trimmed.allSatisfy({ $0 == "0" }) {
            return trimmed
        }
        return nil
    }

    func startWater(token: String, cd: String) async throws -> (orderId: String, subjectId: Int, balanceFen: Int?) {
        var subjectId: Int?
        var balanceFen: Int?
        if let cached = waterSessionCache[cd], Date().timeIntervalSince(cached.at) < 600 {
            subjectId = cached.subjectId
        }
        if subjectId == nil {
            let change = try await changeWaterSubject(token: token, cd: cd)
            subjectId = change.subjectId
            balanceFen = change.balanceFen
        }

        do {
            let res = try await request(channel: "CA", method: "POST", path: "water/createWaterOrder", body: [
                "deviceId": cd,
                "moduleId": "7",
                "serviceSubjectId": subjectId!,
                "productNum": 1
            ], token: token)
            guard let d = res.data as? [String: Any], let oid = d["orderId"] else {
                throw UJingError.api(code: -1, message: "开启饮水未返回订单号")
            }
            return ("\(oid)", subjectId!, balanceFen)
        } catch {
            // Drop 10-min cache and retry once
            waterSessionCache.removeValue(forKey: cd)
            let change = try await changeWaterSubject(token: token, cd: cd)
            let res = try await request(channel: "CA", method: "POST", path: "water/createWaterOrder", body: [
                "deviceId": cd,
                "moduleId": "7",
                "serviceSubjectId": change.subjectId,
                "productNum": 1
            ], token: token)
            guard let d = res.data as? [String: Any], let oid = d["orderId"] else {
                throw UJingError.api(code: -1, message: "开启饮水失败")
            }
            return ("\(oid)", change.subjectId, change.balanceFen)
        }
    }

    private func changeWaterSubject(token: String, cd: String) async throws -> (subjectId: Int, balanceFen: Int?) {
        let res = try await request(channel: "CA", method: "POST", path: "water/serviceSubject/changeWithScan", body: [
            "cd": cd, "moduleId": "7"
        ], token: token)
        guard let d = res.data as? [String: Any] else {
            throw UJingError.api(code: -1, message: "饮水机绑定失败")
        }
        let sid = (d["newServiceSubjectId"] as? Int) ?? 38057
        let bal = d["balance"] as? Int
        waterSessionCache[cd] = (sid, Date())
        return (sid, bal)
    }

    func fetchWaterOrderDetail(token: String, orderId: String) async throws -> WaterOrderDetail {
        let res = try await request(channel: "CA", method: "POST", path: "water/waterOrderDetail", body: [
            "orderId": orderId, "orderType": 0
        ], token: token)
        guard let d = res.data as? [String: Any] else {
            throw UJingError.api(code: -1, message: "无法读取饮水状态")
        }
        return WaterOrderDetail(
            orderId: orderId,
            orderStatus: (d["orderStatus"] as? Int) ?? 0,
            orderStatusName: (d["orderStatusName"] as? String) ?? "出水中",
            warmWaterML: (d["warmWaterML"] as? Int) ?? 0,
            hotWaterML: (d["hotWaterML"] as? Int) ?? 0,
            payPriceYuan: (d["payPrice"] as? Double) ?? 0
        )
    }

    func fetchWaterHistory(token: String) async -> [UJingUnifiedOrder] {
        guard let res = try? await request(channel: "CA", method: "POST", path: "water/waterOrderList", body: [
            "page": 1, "limit": 20
        ], token: token), let list = res.data as? [[String: Any]] else { return [] }
        return list.map { r in
            let price = (r["payment"] as? Double) ?? (r["payPrice"] as? Double) ?? 0
            return UJingUnifiedOrder(
                id: "wt-\(r["id"] ?? UUID().uuidString)",
                category: "饮水",
                storeName: (r["storeName"] as? String) ?? "饮水机",
                deviceNo: "\(r["no"] ?? "")",
                createdAt: DateFormatters.formatUTCToLocal((r["createAt"] as? String) ?? ""),
                amountText: String(format: "¥%.2f", price),
                statusText: (r["payFlag"] as? Int) == 1 ? "已结算" : "进行中"
            )
        }
    }

    // MARK: - Shower (DA)

    func fetchShowerStores(token: String, candidateSubjects: [Int]) async throws -> (subjectId: Int, stores: [ShowerStore]) {
        let unique = Array(NSOrderedSet(array: candidateSubjects + [38057])) as? [Int] ?? [38057]
        for sid in unique {
            if let res = try? await request(channel: "DA", method: "GET", path: "shower/serviceSubject/store?serviceSubjectId=\(sid)", token: token),
               let d = res.data as? [String: Any] {
                let rawList = (d["stores"] as? [[String: Any]])
                    ?? (d["storeList"] as? [[String: Any]])
                    ?? (d["list"] as? [[String: Any]])
                    ?? (d["data"] as? [[String: Any]]) ?? []
                if !rawList.isEmpty {
                    let parsed = rawList.map { r -> ShowerStore in
                        let free = (r["free"] as? Int) ?? (r["idle"] as? Int) ?? 0
                        let busy = (r["busy"] as? Int) ?? 0
                        let fault = (r["fault"] as? Int) ?? 0
                        let total = (r["total"] as? Int) ?? (r["num"] as? Int) ?? (free + busy + fault)
                        return ShowerStore(
                            id: "\(r["id"] ?? r["storeId"] ?? "")",
                            name: (r["name"] as? String) ?? (r["storeName"] as? String) ?? "浴室",
                            free: free, busy: busy, fault: fault, total: total
                        )
                    }
                    return (sid, parsed)
                }
            }
        }
        return (unique.first ?? 38057, [])
    }

    func fetchShowerStatus(token: String, subjectId: Int) async throws -> ShowerUserStatus {
        let res = try await request(channel: "DA", method: "GET", path: "shower/user/status?serviceSubjectId=\(subjectId)", token: token)
        guard let d = res.data as? [String: Any] else {
            return ShowerUserStatus(status: 0, ttlSec: 0, minHours: 1, defaultHours: 2, maxHours: 6, rechargeBalanceFen: 0)
        }
        return ShowerUserStatus(
            status: (d["status"] as? Int) ?? 0,
            ttlSec: (d["ttl"] as? Int) ?? 0,
            minHours: (d["codeMinHours"] as? Int) ?? 1,
            defaultHours: (d["codeDefaultHours"] as? Int) ?? 2,
            maxHours: (d["codeMaxHours"] as? Int) ?? 6,
            rechargeBalanceFen: (d["rechargeBalance"] as? Int) ?? 0
        )
    }

    func fetchShowerCode(token: String, subjectId: Int) async -> String {
        guard let res = try? await request(channel: "DA", method: "GET", path: "shower/showerCode?serviceSubjectId=\(subjectId)", token: token),
              let d = res.data as? [String: Any],
              let code = d["code"] as? String else { return "" }
        return code
    }

    func activateShower(token: String, subjectId: Int, storeId: String, code8: String, hours: Int) async throws {
        do {
            _ = try await request(channel: "DA", method: "POST", path: "shower/showerCode/activate", body: [
                "serviceSubjectId": String(subjectId),
                "storeId": storeId,
                "code": code8,
                "activateTime": hours * 3600,
                "force": 1
            ], token: token)
        } catch let UJingError.api(code, _) where code == 2030223 {
            return // already active
        }
    }

    func cancelShower(token: String, subjectId: Int, storeId: String, code8: String) async throws {
        _ = try await request(channel: "DA", method: "POST", path: "shower/showerCode/cancel", body: [
            "serviceSubjectId": String(subjectId),
            "storeId": storeId,
            "code": code8
        ], token: token)
    }

    func fetchShowerHistory(token: String) async -> [UJingUnifiedOrder] {
        var out: [UJingUnifiedOrder] = []
        for t in [2, 1, 3] {
            if let res = try? await request(channel: "DA", method: "POST", path: "shower/order/list", body: [
                "orderType": t, "skip": 0, "limit": 20
            ], token: token),
               let d = res.data as? [String: Any],
               let list = d["orders"] as? [[String: Any]] {
                for r in list {
                    let payFen = (r["payment"] as? Int) ?? 0
                    let ml = (r["waterAmount"] as? Int) ?? 0
                    out.append(UJingUnifiedOrder(
                        id: "sh-\(r["orderNo"] ?? r["id"] ?? UUID().uuidString)",
                        category: "洗浴",
                        storeName: (r["storeName"] as? String) ?? "洗浴",
                        deviceNo: "\(r["deviceNo"] ?? "")",
                        createdAt: DateFormatters.formatUTCToLocal((r["createdAt"] as? String) ?? ""),
                        amountText: String(format: "¥%.2f", Double(payFen) / 100.0),
                        statusText: (r["statusRemark"] as? String) ?? "",
                        detailNote: ml > 0 ? "用水 \(ml)ml" : ""
                    ))
                }
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        return out
    }

    // MARK: - Dryer (FA - controlBox)

    func scanDryerQR(token: String, fullQR: String) async throws -> String {
        let res = try await request(channel: "FA", method: "POST", path: "controlBox/devices/scan", body: ["qrCode": fullQR], token: token)
        guard let d = res.data as? [String: Any], let hubId = d["deviceId"] as? String, !hubId.isEmpty else {
            throw UJingError.api(code: -1, message: "无法识别该吹风机二维码")
        }
        if (d["createOrderEnabled"] as? Bool) == false {
            throw UJingError.api(code: -1, message: (d["reason"] as? String) ?? "设备当前不可用")
        }
        return hubId
    }

    func fetchDryerHubInfo(token: String, hubId: String) async throws -> DryerHubInfo {
        let res = try await request(channel: "FA", method: "GET", path: "controlBox/devices/\(hubId)/info", token: token)
        guard let d = res.data as? [String: Any] else {
            throw UJingError.api(code: -1, message: "获取吹风机信息失败")
        }
        let mac = ((d["macAddress"] as? String) ?? "").replacingOccurrences(of: ":", with: "").uppercased()
        let rawSubs = (d["subDevice"] as? [[String: Any]]) ?? []
        var subs: [DryerSubDevice] = []
        for s in rawSubs {
            let sid = "\(s["subDeviceId"] ?? "")"
            let idx = (s["index"] as? Int) ?? Int("\(s["index"] ?? "")") ?? (subs.count + 1)
            let rawOid = "\(s["orderId"] ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
            let oid = (rawOid == "<null>" || rawOid == "nil") ? "" : rawOid
            // 绝不默认置为 1（空闲）：查询失败或返回非 0 码时置为 -1 / 3，避免误导用户以为空闲而下单报使用中
            var st = -1
            var reason = ""
            do {
                let stRes = try await request(channel: "FA", method: "GET", path: "controlBox/devices/\(sid)/status", token: token)
                if let sd = stRes.data as? [String: Any] {
                    if let intSt = sd["status"] as? Int {
                        st = intSt
                    } else if let numSt = sd["status"] as? NSNumber {
                        st = numSt.intValue
                    } else if let strSt = sd["status"] as? String, let parsed = Int(strSt) {
                        st = parsed
                    }
                    reason = (sd["reason"] as? String) ?? ""
                }
            } catch let UJingError.api(code, msg) {
                reason = msg
                if code == 1213 || msg.contains("使用") || msg.contains("运行") {
                    st = 3
                }
            } catch {
                reason = error.localizedDescription
            }
            subs.append(DryerSubDevice(subDeviceId: sid, index: idx, orderId: oid, status: st, reason: reason))
        }
        return DryerHubInfo(hubId: hubId, macAddress: mac, subDevices: subs)
    }

    func fetchDryerModels(token: String, subDeviceId: String) async throws -> [DryerModelOption] {
        let res = try await request(channel: "FA", method: "GET", path: "controlBox/devices/\(subDeviceId)/model", token: token)
        guard let d = res.data as? [String: Any], let list = d["workModels"] as? [[String: Any]] else { return [] }
        let wmId = (d["workModelId"] as? Int) ?? Int("\(d["workModelId"] ?? "")") ?? 1
        return list.map { m in
            DryerModelOption(
                id: "\(m["id"] ?? "")",
                name: (m["workModel"] as? String) ?? "吹风",
                timeMinutes: (m["time"] as? Int) ?? 5,
                priceYuan: (m["washPrice"] as? Double) ?? 0,
                workModelId: wmId > 0 ? wmId : 1
            )
        }
    }

    func createDryerOrder(token: String, hubId: String, subId: String, priceTagId: String, hubDeviceModelId: Int = 1) async throws -> String {
        let res = try await request(channel: "FA", method: "POST", path: "controlBox/orders/create", body: [
            "hubDeviceId": hubId,
            "subDeviceId": subId,
            "hubDeviceModelId": hubDeviceModelId,
            "hubPriceTagId": Int(priceTagId) ?? priceTagId
        ], token: token)
        guard let d = res.data as? [String: Any], let oid = d["orderId"] else {
            throw UJingError.api(code: -1, message: "创建吹风订单失败")
        }
        return "\(oid)"
    }

    func fetchDryerRunningOrders(token: String) async -> [DryerRunningOrder] {
        guard let res = try? await request(channel: "FA", method: "GET", path: "controlBox/orders/running", token: token) else {
            return []
        }
        var rawList: [[String: Any]] = []
        if let arr = res.data as? [[String: Any]] {
            rawList = arr
        } else if let dict = res.data as? [String: Any] {
            for key in ["list", "orders", "rows", "records", "data"] {
                if let arr = dict[key] as? [[String: Any]] {
                    rawList = arr
                    break
                }
            }
            if rawList.isEmpty, dict["orderId"] != nil {
                rawList = [dict]
            }
        }
        return rawList.compactMap { r in
            let oid = "\(r["orderId"] ?? r["id"] ?? "")".trimmingCharacters(in: .whitespacesAndNewlines)
            guard !oid.isEmpty, oid != "0", oid != "<null>" else { return nil }
            let price = (r["payPrice"] as? Double) ?? (r["orderPrice"] as? Double) ?? (r["washPrice"] as? Double) ?? 0
            return DryerRunningOrder(
                orderId: oid,
                subDeviceId: "\(r["subDeviceId"] ?? r["deviceId"] ?? "")",
                deviceIndex: (r["deviceIndex"] as? Int) ?? (r["index"] as? Int) ?? 1,
                storeName: (r["storeName"] as? String) ?? "吹风机",
                workModel: (r["workModel"] as? String) ?? (r["workModelName"] as? String) ?? "",
                status: "\(r["status"] ?? "")",
                statusRemark: (r["statusRemark"] as? String) ?? "进行中",
                payFlag: (r["payFlag"] as? Int) ?? 0,
                priceYuan: price,
                remainTimeSec: (r["remainTime"] as? Int) ?? 0
            )
        }
    }

    func cancelDryerOrder(token: String, orderId: String) async throws {
        do {
            _ = try await request(channel: "FA", method: "POST", path: "controlBox/orders/\(orderId)/cancel", body: ["orderId": orderId], token: token)
        } catch {
            _ = try await request(channel: "FA", method: "POST", path: "orders/\(orderId)/cancel", body: ["orderId": orderId], token: token)
        }
    }

    func fetchBLECommands(token: String, type: String, mac: String, deviceIndex: Int) async throws -> [BLECommandPacket] {
        let res = try await request(channel: "FA", method: "POST", path: "controlBox/devices/commandInfoByType", body: [
            "type": type,
            "macAddress": mac,
            "deviceIndex": deviceIndex
        ], token: token)
        guard let d = res.data as? [String: Any], let list = d["data"] as? [[String: Any]] else { return [] }
        return list.map { p in
            BLECommandPacket(
                packageSerialNum: (p["packageSerialNum"] as? Int) ?? 1,
                packagePayLength: (p["packagePayLength"] as? Int) ?? (p["packageLength"] as? Int) ?? 0,
                packagePayload: (p["packagePayload"] as? String) ?? ""
            )
        }
    }

    func fetchDryerStartWashFrames(token: String, mac: String, deviceIndex: Int, orderId: String) async throws -> (orderFrames: [String], washFrames: [String]) {
        let res = try await request(channel: "FA", method: "POST", path: "controlBox/devices/startWash", body: [
            "macAddress": mac,
            "deviceIndex": deviceIndex,
            "orderId": orderId
        ], token: token)
        guard let d = res.data as? [String: Any] else { return ([], []) }
        let orderCmd = extractFrameStrings(d["orderCommand"])
        let washCmd = extractFrameStrings(d["washCommand"])
        return (orderCmd, washCmd)
    }

    func reportBLEData(token: String, mac: String, packets: [BLECommandPacket]) async throws {
        let reportArr = packets.map { p -> [String: Any] in
            [
                "packagePayload": p.packagePayload,
                "packagePayloadLen": p.packagePayLength,
                "packageSerialNum": p.packageSerialNum
            ]
        }
        _ = try await request(channel: "FA", method: "POST", path: "controlBox/devices/dataReport", body: [
            "macAddress": mac,
            "reportData": reportArr
        ], token: token)
    }

    func fetchDryerHistory(token: String) async -> [UJingUnifiedOrder] {
        guard let res = try? await request(channel: "FA", method: "GET", path: "controlBox/orders/history", token: token),
              let list = res.data as? [[String: Any]] else { return [] }
        return list.map { r in
            UJingUnifiedOrder(
                id: "dr-\(r["orderId"] ?? UUID().uuidString)",
                category: "吹风",
                storeName: (r["storeName"] as? String) ?? "吹风机",
                deviceNo: "\(r["orderId"] ?? "")",
                createdAt: DateFormatters.formatUTCToLocal((r["createAt"] as? String) ?? ""),
                amountText: "--",
                statusText: (r["statusRemark"] as? String) ?? ""
            )
        }
    }

    private func extractFrameStrings(_ obj: Any?) -> [String] {
        guard let dict = obj as? [String: Any], let list = dict["data"] as? [Any] else { return [] }
        return list.compactMap { item in
            if let s = item as? String { return s }
            if let m = item as? [String: Any] {
                return (m["packagePayload"] as? String) ?? (m["frame"] as? String) ?? (m["value"] as? String)
            }
            return nil
        }
    }
}
