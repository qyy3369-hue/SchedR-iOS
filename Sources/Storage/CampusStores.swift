import Foundation

// MARK: - Power History Store

enum PowerHistoryStore {
    private static func fileName(for series: String) -> String {
        series == "air" ? "power_history_air.json" : "power_history.json"
    }

    static func load(series: String) -> [PowerHistoryPoint] {
        JSONFileStore.load(PowerHistoryFile.self, fileName: fileName(for: series), defaultValue: PowerHistoryFile()).points
            .sorted { $0.at < $1.at }
    }

    static func record(series: String, value: Double, at nowMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) {
        guard value.isFinite && value >= 0 else { return }
        var pts = load(series: series)
        let cutoff = nowMs - 30 * 24 * 3600 * 1000
        let dayStart = nowMs - (nowMs % 86_400_000)
        pts.removeAll { $0.at < cutoff || $0.at >= dayStart }
        pts.append(PowerHistoryPoint(at: nowMs, kwh: value))
        pts.sort { $0.at < $1.at }
        JSONFileStore.save(PowerHistoryFile(points: pts), fileName: fileName(for: series))
    }

    static func estimatedDaysLeft(points: [PowerHistoryPoint]) -> Double? {
        guard points.count >= 2 else { return nil }
        var positiveRates: [Double] = []
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            let days = Double(b.at - a.at) / 86_400_000.0
            guard days > 0.05 else { continue }
            let rate = (a.kwh - b.kwh) / days
            if rate > 0.01 { positiveRates.append(rate) }
        }
        guard !positiveRates.isEmpty else { return nil }
        let recent = positiveRates.suffix(7)
        let avg = recent.reduce(0, +) / Double(recent.count)
        guard avg > 0.01, let last = points.last else { return nil }
        return last.kwh / avg
    }
}

// MARK: - FriendShare (SCHEDR1: zlib + base64, 100% compatible with Android)

enum FriendShare {
    private static let prefix = "SCHEDR1:"
    private static let codeAlphabet = Array("23456789ABCDEFGHJKMNPQRSTUVWXYZ")

    static func localFriendCode() -> String {
        let url = AppDirectories.root.appendingPathComponent("friend_code.txt")
        if let existing = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           existing.count == 6 {
            return existing
        }
        let generated = String((0..<6).map { _ in codeAlphabet.randomElement()! })
        try? generated.write(to: url, atomically: true, encoding: .utf8)
        return generated
    }

    static func encode(_ payload: FriendSharePayload) -> String? {
        guard let json = try? JSONEncoder().encode(payload),
              let compressed = ZlibHelper.compress(json) else { return nil }
        return prefix + compressed.base64EncodedString()
    }

    static func decode(_ raw: String) -> FriendSharePayload? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard cleaned.hasPrefix(prefix) else { return nil }
        let b64 = String(cleaned.dropFirst(prefix.count))
        guard let data = Data(base64Encoded: b64),
              let inflated = ZlibHelper.decompress(data) else { return nil }
        return try? JSONDecoder().decode(FriendSharePayload.self, from: inflated)
    }

    /// Computes mutual free periods (1..maxPeriod) for each day of week (1..7) in a given week.
    static func mutualFreePeriods(
        myCourses: [CourseBlock],
        friendCourses: [CourseBlock],
        week: Int,
        maxPeriod: Int = 10
    ) -> [Int: [Int]] {
        var result: [Int: [Int]] = [:]
        for day in 1...7 {
            var busy = Set<Int>()
            for c in myCourses where c.dayOfWeek == day && (c.weeks.isEmpty || c.weeks.contains(week)) {
                for p in c.startPeriod...c.endPeriod { busy.insert(p) }
            }
            for c in friendCourses where c.dayOfWeek == day && (c.weeks.isEmpty || c.weeks.contains(week)) {
                for p in c.startPeriod...c.endPeriod { busy.insert(p) }
            }
            result[day] = (1...maxPeriod).filter { !busy.contains($0) }
        }
        return result
    }
}

// MARK: - Backup Manager (ZIP export & restore)

enum BackupManager {
    private static let maxBackups = 8

    static func listBackups() -> [BackupRecord] {
        let fm = FileManager.default
        let dir = AppDirectories.backupsDir
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else {
            return []
        }
        return urls.filter { $0.pathExtension.lowercased() == "zip" }.compactMap { url in
            let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            return BackupRecord(
                url: url,
                fileName: url.lastPathComponent,
                createdAt: vals?.contentModificationDate ?? Date(),
                sizeBytes: Int64(vals?.fileSize ?? 0)
            )
        }.sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    static func createBackup(includeAccounts: Bool, auto: Bool) -> BackupRecord? {
        let fm = FileManager.default
        let root = AppDirectories.root
        var entries: [MiniZip.Entry] = []

        if let enumerator = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let fileURL as URL in enumerator {
                let rel = fileURL.path.replacingOccurrences(of: root.path + "/", with: "")
                if rel.hasPrefix("backups/") || rel.hasPrefix(".") { continue }
                if !includeAccounts && (rel.hasPrefix("cookies/") || rel.contains("account") || rel == "power.json" || rel == "ujing.json" || rel == "chaoxing.json") {
                    continue
                }
                guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      let data = try? Data(contentsOf: fileURL),
                      data.count <= 8 * 1024 * 1024 else { continue }
                entries.append(MiniZip.Entry(name: rel, data: data))
            }
        }

        let manifest = BackupManifest(
            schemaVersion: 1,
            createdAt: Int64(Date().timeIntervalSince1970 * 1000),
            appVersionName: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0",
            fileCount: entries.count,
            includesAccounts: includeAccounts,
            auto: auto
        )
        if let mData = try? JSONEncoder().encode(manifest) {
            entries.insert(MiniZip.Entry(name: "manifest.json", data: mData), at: 0)
        }

        let zipData = MiniZip.createArchive(entries: entries)
        let prefix = auto ? "auto" : "backup"
        let name = "\(prefix)-\(DateFormatters.backupStamp.string(from: Date())).zip"
        let dest = AppDirectories.backupsDir.appendingPathComponent(name)
        do {
            try zipData.write(to: dest, options: .atomic)
            pruneOldBackups()
            return BackupRecord(url: dest, fileName: name, createdAt: Date(), sizeBytes: Int64(zipData.count))
        } catch {
            return nil
        }
    }

    static func restoreBackup(from url: URL) throws -> Int {
        let data = try Data(contentsOf: url)
        let entries = MiniZip.extractArchive(data)
        guard let manifestEntry = entries.first(where: { $0.name == "manifest.json" }),
              let manifest = try? JSONDecoder().decode(BackupManifest.self, from: manifestEntry.data),
              manifest.schemaVersion <= 1 else {
            throw NSError(domain: "Backup", code: 1, userInfo: [NSLocalizedDescriptionKey: "备份文件无效或版本不兼容"])
        }
        // Take a safety auto-backup first
        _ = createBackup(includeAccounts: true, auto: true)

        let fm = FileManager.default
        let root = AppDirectories.root
        var restored = 0
        for entry in entries {
            if entry.name == "manifest.json" || entry.name.hasPrefix("/") || entry.name.contains("..") || entry.name.hasPrefix("backups/") {
                continue
            }
            let target = root.appendingPathComponent(entry.name)
            try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try entry.data.write(to: target, options: .atomic)
            restored += 1
        }
        return restored
    }

    private static func pruneOldBackups() {
        let all = listBackups()
        if all.count > maxBackups {
            for item in all.dropFirst(maxBackups) {
                try? FileManager.default.removeItem(at: item.url)
            }
        }
    }
}

// MARK: - Update Checker

enum UpdateChecker {
    static func check(customURL: String) async -> UpdateInfo? {
        let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let sources = Array(NSOrderedSet(array: [
            customURL.trimmingCharacters(in: .whitespacesAndNewlines),
            "https://api.github.com/repos/qyy3369-hue/SchedR-iOS/releases/latest"
        ].filter { !$0.isEmpty })) as? [String] ?? []

        for src in sources {
            guard let url = URL(string: src) else { continue }
            var req = URLRequest(url: url)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("SchedR-iOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")
            guard let (data, http) = try? await HTTPHelper.send(req, timeout: 15),
                  http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            if let tag = json["tag_name"] as? String {
                let ver = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                let title = (json["name"] as? String) ?? "发现新版本 \(ver)"
                let notes = (json["body"] as? String) ?? ""
                let page = (json["html_url"] as? String) ?? src
                var ipaUrl = page
                if let assets = json["assets"] as? [[String: Any]],
                   let ipa = assets.first(where: { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".ipa") }),
                   let dl = ipa["browser_download_url"] as? String {
                    ipaUrl = dl
                }
                return UpdateInfo(version: ver, title: title, notes: notes, downloadUrl: ipaUrl, pageUrl: page, newer: compare(ver, currentVersion) > 0)
            } else if let rawVer = json["version"] as? String {
                let ver = rawVer.hasPrefix("v") ? String(rawVer.dropFirst()) : rawVer
                let title = (json["title"] as? String) ?? "发现新版本 \(ver)"
                let notes = (json["notes"] as? String) ?? ""
                let dl = (json["url"] as? String) ?? ""
                let page = (json["page"] as? String) ?? (dl.isEmpty ? src : dl)
                return UpdateInfo(version: ver, title: title, notes: notes, downloadUrl: dl.isEmpty ? page : dl, pageUrl: page, newer: compare(ver, currentVersion) > 0)
            }
        }
        return nil
    }

    static func compare(_ a: String, _ b: String) -> Int {
        let pa = a.replacingOccurrences(of: "v", with: "").split(whereSeparator: { $0 == "." || $0 == "-" }).map { Int($0) ?? 0 }
        let pb = b.replacingOccurrences(of: "v", with: "").split(whereSeparator: { $0 == "." || $0 == "-" }).map { Int($0) ?? 0 }
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va > vb ? 1 : -1 }
        }
        return 0
    }
}
