import Foundation

enum SeatError: LocalizedError {
    case api(String)
    var errorDescription: String? {
        switch self { case .api(let m): return m }
    }
}

/// Complete Swift port of `SeatRepository.kt` (Chaoxing seat reservation + MD5 submit_enc signing).
final class SeatClient {
    static let shared = SeatClient()
    static let base = "https://reserve.chaoxing.com"
    static let office = "https://office.chaoxing.com"
    // WebView UA containing "wv" is required by reserve.chaoxing.com
    private static let webViewUA = "Mozilla/5.0 (Linux; Android 14; Pixel 7 Build/UQ1A; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/124.0.0.0 Mobile Safari/537.36"

    private var jar: PersistentCookieJar { ChaoxingClient.shared.jar }
    private var lastSalt: String = ""
    private var lastSaltPage: String = ""

    private init() {}

    // MARK: - Rooms

    func fetchRooms(day: String, config: SeatSchoolConfig) async throws -> [SeatRoom] {
        let urlStr = "\(Self.base)/data/apps/seatengine/room/list?cpage=1&pageSize=100&firstLevelName=&secondLevelName=&thirdLevelName=&day=\(day)&deptIdEnc=\(config.deptIdEnc)&seatId=\(config.seatId)"
        guard let url = URL(string: urlStr) else { throw SeatError.api("场馆地址无效") }
        var req = URLRequest(url: url)
        req.setValue(Self.webViewUA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        let (data, _) = try await HTTPHelper.send(req, jar: jar, timeout: 20)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dObj = root["data"] as? [String: Any],
              let list = dObj["seatRoomList"] as? [[String: Any]] else {
            throw SeatError.api("获取场馆列表失败（请确认已登录学习通且学校参数正确）")
        }

        let wdKey = Self.dayPrefix(for: day)
        return list.compactMap { row in
            let id = "\(row["id"] ?? "")"
            guard !id.isEmpty else { return nil }
            let parts = ["firstLevelName", "secondLevelName", "thirdLevelName"]
                .compactMap { row[$0] as? String }
                .filter { !$0.isEmpty }
            let name = parts.isEmpty ? "场馆 \(id)" : parts.joined(separator: " · ")
            let cap = (row["capacity"] as? Int) ?? 0
            let special = (row["seatEngineSpecialTime"] as? [String: Any]) ?? [:]
            let st = (special["\(wdKey)StartTime"] as? String) ?? (row["visitStartTime"] as? String) ?? "08:00"
            let et = (special["\(wdKey)EndTime"] as? String) ?? (row["visitEndTime"] as? String) ?? "22:00"
            return SeatRoom(id: id, name: name, capacity: cap, startTime: st, endTime: et)
        }
    }

    // MARK: - Room Info, Slots & Used Seats

    func fetchRoomSlotsAndSeats(roomId: String, day: String, config: SeatSchoolConfig) async throws -> (availability: SeatDayAvailability, seatNums: [String]) {
        guard let url = URL(string: "\(Self.base)/data/apps/seatengine/room/info") else {
            throw SeatError.api("房间接口无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.webViewUA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue(Self.base, forHTTPHeaderField: "Origin")
        req.setValue("\(Self.base)/front/apps/seatengine/select?id=\(roomId)&day=\(day)&seatId=\(config.seatId)", forHTTPHeaderField: "Referer")
        req.httpBody = HTTPHelper.formEncode([
            ("id", roomId),
            ("toDay", day),
            ("queryReserve", "true")
        ])

        let (data, _) = try await HTTPHelper.send(req, jar: jar, timeout: 20)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dObj = root["data"] as? [String: Any],
              let room = dObj["seatRoom"] as? [String: Any],
              let dayStart = DateFormatters.isoDay.date(from: day) else {
            throw SeatError.api("读取房间座位失败")
        }

        let cfg = (dObj["seatConfig"] as? [String: Any]) ?? [:]
        let capacity = max(0, (room["capacity"] as? Int) ?? 0)
        let startNum = (room["startSeatNum"] as? Int) ?? 1
        let timeUnit = max(15, (cfg["timeUnit"] as? Int) ?? 30)
        let wdKey = Self.dayPrefix(for: day)
        let special = (room["seatEngineSpecialTime"] as? [String: Any]) ?? [:]
        let openStart = (special["\(wdKey)StartTime"] as? String).flatMap(Self.parseHHMM)
        let openEnd = (special["\(wdKey)EndTime"] as? String).flatMap(Self.parseHHMM)

        // Slice slots
        let sMin = openStart ?? (room["visitStartTime"] as? String).flatMap(Self.parseHHMM)
        let eMin = openEnd ?? (room["visitEndTime"] as? String).flatMap(Self.parseHHMM)
        var slots: [SeatSlot] = []
        if var cur = sMin, let eMin {
            while cur + timeUnit <= eMin {
                slots.append(SeatSlot(startTime: Self.formatHHMM(cur), endTime: Self.formatHHMM(cur + timeUnit)))
                cur += timeUnit
            }
        }

        // Seat numbers padded to 3 digits
        let seatNums = (startNum..<(startNum + capacity)).map { String(format: "%03d", $0) }

        let occupied = Self.parseOccupancy(dObj["groupedReservesMap"])
        let dayStartMs = Int64(dayStart.timeIntervalSince1970 * 1000)
        return (SeatDayAvailability(slots: slots, dayStartMs: dayStartMs, occupied: occupied), seatNums)
    }

    private static func parseOccupancy(_ raw: Any?) -> [Int: [Range<Int64>]]? {
        guard let grouped = raw as? [String: [[String: Any]]] else { return nil }
        var occupied: [Int: [Range<Int64>]] = [:]
        for (key, reservations) in grouped {
            guard let seat = Int(key.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
            for reservation in reservations {
                guard let start = timestamp(reservation["startTime"]),
                      let end = timestamp(reservation["endTime"]), start < end else { return nil }
                occupied[seat, default: []].append(start..<end)
            }
        }
        return occupied
    }

    private static func timestamp(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let text = value as? String { return Int64(text) }
        return nil
    }

    func fetchUsedSeats(roomId: String, day: String, startTime: String, endTime: String, config: SeatSchoolConfig) async -> Set<String>? {
        let urlStr = "\(Self.base)/data/apps/seatengine/getusedseatnums?seatId=\(config.seatId)&roomId=\(roomId)&startTime=\(startTime)&endTime=\(endTime)&day=\(day)"
        guard let url = URL(string: urlStr) else { return nil }
        var req = URLRequest(url: url)
        req.setValue(Self.webViewUA, forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await HTTPHelper.send(req, jar: jar, timeout: 15),
              response.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let numbers = root["data"] as? [Any] ?? (root["data"] as? [String: Any])?["seatNums"] as? [Any] else { return nil }
        let normalized = numbers.compactMap { value -> String? in
            let raw = (value as? [String: Any])?["seatNum"] ?? value
            guard let number = raw as? Int ?? (raw as? String).flatMap(Int.init) else { return nil }
            return String(format: "%03d", number)
        }
        return normalized.count == numbers.count ? Set(normalized) : nil
    }

    // MARK: - Prepare Session, Salt & Submit (`submitVerify.min.js` MD5 rule)

    func submitReservation(roomId: String, day: String, startTime: String, endTime: String, seatNum: String, config: SeatSchoolConfig) async throws -> String {
        try await prepareSession(roomId: roomId, day: day, seatNum: seatNum, config: config)
        do {
            return try await postSubmit(roomId: roomId, day: day, startTime: startTime, endTime: endTime, seatNum: seatNum)
        } catch SeatError.api(let msg) where msg.contains("303") || msg.contains("超时") || msg.contains("过久") {
            try await prepareSession(roomId: roomId, day: day, seatNum: seatNum, config: config)
            return try await postSubmit(roomId: roomId, day: day, startTime: startTime, endTime: endTime, seatNum: seatNum)
        }
    }

    private func prepareSession(roomId: String, day: String, seatNum: String, config: SeatSchoolConfig) async throws {
        let selectReferer = "\(Self.base)/front/apps/seatengine/select?id=\(roomId)&day=\(day)&seatId=\(config.seatId)"

        // 1. captcha/type
        if let capURL = URL(string: "\(Self.base)/data/apps/seat/captcha/type") {
            var r = URLRequest(url: capURL)
            r.httpMethod = "POST"
            r.setValue(Self.webViewUA, forHTTPHeaderField: "User-Agent")
            r.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            r.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            r.setValue("\(Self.base)/front/apps/seatengine/select?seatId=\(config.seatId)", forHTTPHeaderField: "Referer")
            r.httpBody = HTTPHelper.formEncode([("appType", "2"), ("appId", config.seatId)])
            _ = try? await HTTPHelper.send(r, jar: jar, timeout: 12)
        }

        // 2. Fetch #submit_enc salt
        let ts = Int64(Date().timeIntervalSince1970 * 1000)
        let saltCandidates = [
            "\(Self.base)/front/apps/seatengine/select?id=\(roomId)&day=\(day)&backLevel=1&seatId=\(config.seatId)&fidEnc=\(config.deptIdEnc)&wfwEngineEnc=&_t=\(ts)",
            "\(Self.base)/front/apps/seatengine/select?id=\(roomId)&day=\(day)&backLevel=1&seatId=\(config.seatId)&seatNum=\(seatNum)&_t=\(ts)",
            "\(Self.office)/front/third/apps/seatengine/select?id=\(roomId)&day=\(day)&backLevel=2&seatId=\(config.seatId)&fidEnc=\(config.deptIdEnc)&_t=\(ts)"
        ]
        var foundSalt = ""
        var foundPage = selectReferer
        for cand in saltCandidates {
            guard let u = URL(string: cand) else { continue }
            var r = URLRequest(url: u)
            r.setValue(Self.webViewUA, forHTTPHeaderField: "User-Agent")
            if let (d, _) = try? await HTTPHelper.send(r, jar: jar, timeout: 15),
               let html = String(data: d, encoding: .utf8),
               let salt = URPClient.firstMatch(in: html, pattern: #"id=["']submit_enc["'][^>]*value=["']([^"']+)["']"#) {
                foundSalt = salt
                foundPage = cand
                break
            }
        }
        guard !foundSalt.isEmpty else {
            throw SeatError.api("未能获取预约校验盐值（submit_enc），请确认学习通会话有效")
        }
        lastSalt = foundSalt
        lastSaltPage = foundPage

        // 3. Risk check config (must run right before submit to open server window)
        if let riskURL = URL(string: "\(Self.office)/data/apps/seat/risk/check/config") {
            var r = URLRequest(url: riskURL)
            r.httpMethod = "POST"
            r.setValue(Self.webViewUA, forHTTPHeaderField: "User-Agent")
            r.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            r.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            r.setValue(foundPage, forHTTPHeaderField: "Referer")
            r.httpBody = HTTPHelper.formEncode([("appType", "2"), ("appId", config.seatId)])
            _ = try? await HTTPHelper.send(r, jar: jar, timeout: 12)
        }
    }

    private func postSubmit(roomId: String, day: String, startTime: String, endTime: String, seatNum: String) async throws -> String {
        let signDict: [String: String] = [
            "roomId": roomId,
            "day": day,
            "startTime": startTime,
            "endTime": endTime,
            "seatNum": seatNum,
            "captcha": "",
            "wyToken": "",
            "wfwEngineEnc": ""
        ]
        // Exact submitVerify.min.js rule: sorted keys [k=v] + [salt] at the END
        let sortedKeys = signDict.keys.sorted()
        let plain = sortedKeys.map { "[\($0)=\(signDict[$0] ?? "")]" }.joined() + "[\(lastSalt)]"
        let enc = CryptoHelper.md5Hex(plain)

        guard let url = URL(string: "\(Self.base)/data/apps/seatengine/submit") else {
            throw SeatError.api("提交地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.webViewUA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue(Self.base, forHTTPHeaderField: "Origin")
        req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
        req.setValue(lastSaltPage, forHTTPHeaderField: "Referer")
        var bodyPairs = sortedKeys.map { ($0, signDict[$0] ?? "") }
        bodyPairs.append(("enc", enc))
        req.httpBody = HTTPHelper.formEncode(bodyPairs)

        let (data, _) = try await HTTPHelper.send(req, jar: jar, timeout: 20)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SeatError.api("预约响应解析失败")
        }
        let ok = (obj["success"] as? Bool) == true
        let msg = (obj["msg"] as? String) ?? (ok ? "预约成功" : "预约失败")
        if ok { return msg }
        throw SeatError.api(msg)
    }

    // MARK: - My Reservations & Actions

    func fetchMyReservations(config: SeatSchoolConfig) async throws -> [SeatReserveRecord] {
        let urlStr = "\(Self.base)/data/apps/seatengine/reservelist?cpage=1&pageSize=20&type=-1&seatId=\(config.seatId)&seatIdEnc=\(config.seatIdEnc)&showQrCode=1"
        guard let url = URL(string: urlStr) else { throw SeatError.api("预约列表地址无效") }
        var req = URLRequest(url: url)
        req.setValue(Self.webViewUA, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await HTTPHelper.send(req, jar: jar, timeout: 20)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dObj = root["data"] as? [String: Any],
              let list = dObj["reserveList"] as? [[String: Any]] else {
            return []
        }

        return list.compactMap { r in
            let id = "\(r["id"] ?? "")"
            guard !id.isEmpty else { return nil }
            let parts = ["firstLevelName", "secondLevelName", "thirdLevelName"]
                .compactMap { r[$0] as? String }
                .filter { !$0.isEmpty }
            let roomName = parts.isEmpty ? ((r["roomName"] as? String) ?? "自习室") : parts.joined(separator: " · ")
            return SeatReserveRecord(
                id: id,
                seatNum: "\(r["seatNum"] ?? "")",
                roomId: "\(r["roomId"] ?? "")",
                roomName: roomName,
                startTimeMs: (r["startTime"] as? NSNumber)?.int64Value ?? 0,
                endTimeMs: (r["endTime"] as? NSNumber)?.int64Value ?? 0,
                status: (r["status"] as? Int) ?? 0
            )
        }
    }

    /// action: "cancel" | "signlongback" (暂离) | "signlongout" (退座)
    func performAction(_ action: String, reserveId: String) async throws -> String {
        let urls = [
            "\(Self.base)/data/apps/seatengine/\(action)?id=\(reserveId)",
            "\(Self.base)/data/apps/seat/\(action)?id=\(reserveId)"
        ]
        var lastMsg = "操作失败"
        for raw in urls {
            guard let url = URL(string: raw) else { continue }
            var req = URLRequest(url: url)
            req.setValue(Self.webViewUA, forHTTPHeaderField: "User-Agent")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
            if let (data, _) = try? await HTTPHelper.send(req, jar: jar, timeout: 15),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if (obj["success"] as? Bool) == true {
                    return (obj["msg"] as? String) ?? "操作成功"
                }
                lastMsg = (obj["msg"] as? String) ?? lastMsg
            }
        }
        throw SeatError.api(lastMsg)
    }

    /// Builds authenticated WebView sign-in URL from scanned desk QR code.
    static func buildSignInURL(scannedRaw: String, reserve: SeatReserveRecord, signType: Int) -> URL? {
        guard scannedRaw.contains("front/apps/seatengine/code") else { return nil }
        let sep = scannedRaw.contains("?") ? "&" : "?"
        let full = "\(scannedRaw)\(sep)num=\(reserve.seatNum)&reserveId=\(reserve.id)&room=\(reserve.roomId)&signType=\(signType)"
        return URL(string: full)
    }

    private static func dayPrefix(for isoDay: String) -> String {
        let date = DateFormatters.isoDay.date(from: isoDay) ?? Date()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = DateFormatters.isoDay.timeZone
        let prefixes = ["sun", "mon", "tues", "wed", "thur", "fri", "sat"]
        return prefixes[calendar.component(.weekday, from: date) - 1]
    }

    private static func parseHHMM(_ s: String) -> Int? {
        let parts = s.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...24).contains(hour), (0..<60).contains(minute), hour < 24 || minute == 0 else { return nil }
        return hour * 60 + minute
    }

    private static func formatHHMM(_ m: Int) -> String {
        String(format: "%02d:%02d", m / 60, m % 60)
    }
}
