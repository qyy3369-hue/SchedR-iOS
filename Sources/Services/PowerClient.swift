import Foundation

enum PowerError: LocalizedError {
    case authExpired
    case api(String)

    var errorDescription: String? {
        switch self {
        case .authExpired: return "电费登录已过期"
        case .api(let msg): return msg
        }
    }
}

/// Complete Swift port of `PowerApi.kt` — TGU Lighting (慧新E校) & Air Conditioning (hfopte).
enum PowerClient {
    static let lightBase = "http://wxykt.tiangong.edu.cn"
    static let lightPayWebURL = "http://wxykt.tiangong.edu.cn/charge-app/#/pays?id=468"
    static let airApiBase = "http://39.98.190.195:8090/aircontroltest"
    static let airWebBase = "http://air.hfopte.com/test/new/html"
    static let airCampuses = ["东苑", "西苑", "北苑"]

    private static let basicAuth = "Basic bW9iaWxlX3NlcnZpY2VfcGxhdGZvcm06bW9iaWxlX3NlcnZpY2VfcGxhdGZvcm1fc2VjcmV0"
    private static let feeItem = "468"
    private static let ua = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36"

    // MARK: - Lighting (慧新E校)

    static func loginLight(account: String, password: String) async throws -> (token: String, name: String) {
        // Step 1: Fetch keyboard substitution map
        guard let kbURL = URL(string: "\(lightBase)/berserker-secure/keyboard?type=Standard&order=0&synAccessSource=h5") else {
            throw PowerError.api("无效地址")
        }
        var kbReq = URLRequest(url: kbURL)
        kbReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        kbReq.setValue("application/json", forHTTPHeaderField: "Accept")
        let (kbData, _) = try await HTTPHelper.send(kbReq, timeout: 15)
        guard let kbObj = try? JSONSerialization.jsonObject(with: kbData) as? [String: Any],
              let kbInner = kbObj["data"] as? [String: Any],
              let numberKeyboard = kbInner["numberKeyboard"] as? String,
              let uuid = kbInner["uuid"] as? String,
              numberKeyboard.count >= 10 else {
            throw PowerError.api("获取安全键盘失败")
        }

        let kbChars = Array(numberKeyboard)
        var mapped = ""
        for ch in password {
            if let ascii = ch.asciiValue, ascii >= 48 && ascii <= 57 {
                mapped.append(kbChars[Int(ascii - 48)])
            } else {
                mapped.append(ch)
            }
        }
        let encodedPw = "\(mapped)$1$\(uuid)"

        // Step 2: OAuth token
        guard let tokURL = URL(string: "\(lightBase)/berserker-auth/oauth/token") else {
            throw PowerError.api("无效登录地址")
        }
        var tokReq = URLRequest(url: tokURL)
        tokReq.httpMethod = "POST"
        tokReq.setValue(ua, forHTTPHeaderField: "User-Agent")
        tokReq.setValue("application/json", forHTTPHeaderField: "Accept")
        tokReq.setValue(basicAuth, forHTTPHeaderField: "Authorization")
        tokReq.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        tokReq.httpBody = HTTPHelper.formEncode([
            ("username", account.trimmingCharacters(in: .whitespaces)),
            ("password", encodedPw),
            ("grant_type", "password"),
            ("scope", "all"),
            ("loginFrom", "h5"),
            ("logintype", "snoNew"),
            ("device_token", "h5"),
            ("synAccessSource", "h5")
        ])

        let (tokData, _) = try await HTTPHelper.send(tokReq, timeout: 18)
        guard let tokObj = try? JSONSerialization.jsonObject(with: tokData) as? [String: Any] else {
            throw PowerError.api("电费登录响应解析失败")
        }
        if let token = tokObj["access_token"] as? String, !token.isEmpty {
            let name = (tokObj["name"] as? String) ?? ""
            return (token, name)
        }
        let err = (tokObj["message"] as? String) ?? (tokObj["msg"] as? String) ?? "学号或一卡通密码错误"
        throw PowerError.api(err)
    }

    static func fetchLightNodes(token: String, level: Int, campus: String = "", building: String = "", floor: String = "") async throws -> [PowerNode] {
        var params: [(String, String)] = [
            ("feeitemid", feeItem),
            ("type", "select"),
            ("level", String(level))
        ]
        if level >= 1 { params.append(("campus", campus)) }
        if level >= 2 { params.append(("building", building)) }
        if level >= 3 { params.append(("floor", floor)) }

        let obj = try await postThirdData(token: token, params: params)
        guard let map = obj["map"] as? [String: Any],
              let list = map["data"] as? [[String: Any]] else {
            return []
        }
        return list.compactMap { row in
            guard let name = row["name"] as? String, let val = row["value"] as? String else { return nil }
            return PowerNode(name: name, value: val)
        }
    }

    static func readLightMeter(token: String, campus: String, building: String, floor: String, room: String) async throws -> PowerMeter {
        let params: [(String, String)] = [
            ("feeitemid", feeItem),
            ("type", "IEC"),
            ("level", "4"),
            ("campus", campus),
            ("building", building),
            ("floor", floor),
            ("room", room)
        ]
        let obj = try await postThirdData(token: token, params: params)
        guard let map = obj["map"] as? [String: Any] else {
            throw PowerError.api("电表数据为空")
        }
        let showData = (map["showData"] as? [String: Any]) ?? [:]
        let dataObj = (map["data"] as? [String: Any]) ?? [:]
        let battery = "\(showData["剩余电量"] ?? "")"
        let deviceName = "\(showData["设备名称"] ?? "")"
        let deviceCode = "\(showData["设备编号"] ?? dataObj["deviceCode"] ?? "")"
        let roomId = "\(dataObj["roomId"] ?? room)"
        return PowerMeter(battery: battery, deviceName: deviceName, deviceCode: deviceCode, roomId: roomId)
    }

    private static func postThirdData(token: String, params: [(String, String)]) async throws -> [String: Any] {
        guard let url = URL(string: "\(lightBase)/charge/feeitem/getThirdData") else {
            throw PowerError.api("接口地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("bearer \(token)", forHTTPHeaderField: "synjones-auth")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = HTTPHelper.formEncode(params)

        let (data, http) = try await HTTPHelper.send(req, timeout: 18)
        if http.statusCode == 401 { throw PowerError.authExpired }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PowerError.api("响应格式错误")
        }
        if let code = obj["code"] as? Int, code != 200 {
            if code == 401 { throw PowerError.authExpired }
            let msg = (obj["message"] as? String) ?? (obj["msg"] as? String) ?? "电费查询失败(\(code))"
            throw PowerError.api(msg)
        }
        return obj
    }

    // MARK: - Air Conditioning (hfopte 智能用电)

    static func fetchAirBuildings(campus: String) async throws -> [String] {
        let obj = try await postAir(path: "getuserbuilding.php/", params: [
            ("campus", campus),
            ("university", "天津工业大学")
        ])
        let list = (obj["data"] as? [[String: Any]]) ?? []
        return list.compactMap { $0["dormitory_building"] as? String }
    }

    static func fetchAirRooms(campus: String, building: String) async throws -> [String] {
        let obj = try await postAir(path: "getuserroom.php/", params: [
            ("campus", campus),
            ("dormitory_building", building),
            ("university", "天津工业大学")
        ])
        let list = (obj["data"] as? [[String: Any]]) ?? []
        return list.compactMap { $0["dormitory_number"] as? String }
    }

    static func bindAirRoom(campus: String, building: String, room: String) async throws -> (userInfo: String, dormId: String) {
        let obj = try await postAir(path: "getuserinfo.php/", params: [
            ("campus", campus),
            ("dormitory_building", building),
            ("dormitory_number", room),
            ("university", "天津工业大学")
        ])
        guard let dormId = obj["dormitory_id"] as? String, !dormId.isEmpty else {
            throw PowerError.api((obj["msg"] as? String) ?? "绑定空调宿舍失败")
        }
        return ("\(campus)_\(building)_\(room)", dormId)
    }

    static func queryAirMoney(userInfo: String, dormId: String) async throws -> String {
        let parts = userInfo.split(separator: "_", maxSplits: 2).map(String.init)
        guard parts.count == 3 else { throw PowerError.api("空调房间信息格式错误") }
        let obj = try await postAir(path: "findmoney.php/", params: [
            ("campus", parts[0]),
            ("dormitory_building", parts[1]),
            ("dormitory_number", parts[2]),
            ("dormitory_id", dormId)
        ])
        if let money = obj["money"] as? String, !money.isEmpty { return money }
        if let moneyNum = obj["money"] as? NSNumber { return String(format: "%.2f", moneyNum.doubleValue) }
        throw PowerError.api((obj["msg"] as? String) ?? "读取空调电费失败")
    }

    static func airRechargeURL(userInfo: String, dormId: String) -> URL? {
        var comps = URLComponents(string: "\(airWebBase)/recharge_tjgy.html")
        comps?.queryItems = [
            URLQueryItem(name: "user_info", value: userInfo),
            URLQueryItem(name: "dormitory_id", value: dormId)
        ]
        return comps?.url
    }

    static func airHistoryURL(userInfo: String, dormId: String) -> URL? {
        var comps = URLComponents(string: "\(airWebBase)/recharge-record-tjgy.html")
        comps?.queryItems = [
            URLQueryItem(name: "user_info", value: userInfo),
            URLQueryItem(name: "dormitory_id", value: dormId)
        ]
        return comps?.url
    }

    private static func postAir(path: String, params: [(String, String)]) async throws -> [String: Any] {
        guard let url = URL(string: "\(airApiBase)/\(path)") else { throw PowerError.api("空调接口无效") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = HTTPHelper.formEncode(params)
        let (data, _) = try await HTTPHelper.send(req, timeout: 15)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PowerError.api("空调接口返回异常")
        }
        return obj
    }
}
