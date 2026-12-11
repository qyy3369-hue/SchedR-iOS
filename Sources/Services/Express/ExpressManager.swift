import Foundation
import SwiftUI

@MainActor
final class ExpressManager: ObservableObject {
    static let shared = ExpressManager()

    // Credentials & Login States
    @Published var credentials: [ExpressPlatform: ExpressCredential] = [:]
    @Published var loginStates: [ExpressPlatform: ExpressPlatformState] = [:]
    @Published var checkingAllLogins = false

    // Identity Codes
    @Published var identityCodes: [ExpressPlatform: ExpressIdentityCode] = [:]
    @Published var identityErrors: [ExpressPlatform: String] = [:]
    @Published var refreshingCodes = false
    @Published var showCainiaoActivateAlert = false

    // Parcels
    @Published var allParcels: [ExpressParcel] = []
    @Published var refreshingParcels = false
    @Published var parcelError: String = ""
    @Published var cache: ExpressDiskCache = ExpressDiskCache()

    // Throttling
    private var lastCodeRefreshAt: Date = .distantPast
    private var lastParcelRefreshAt: Date = .distantPast
    private var lastLoginCheckAt: Date = .distantPast
    private var detailCache: [String: (detail: ExpressDetail, fetchedAt: Date)] = [:]

    private init() {
        self.credentials = ExpressCredentialStore.loadAll()
        self.cache = ExpressCredentialStore.loadCache()
        self.allParcels = cache.parcels
        for p in ExpressPlatform.allCases {
            let hasCred = credentials[p] != nil
            loginStates[p] = ExpressPlatformState(platform: p, loggedIn: hasCred, needRelogin: false, lastCheckAt: nil)
        }
    }

    // MARK: - Credential Management

    func saveCredential(_ cred: ExpressCredential) {
        credentials[cred.platform] = cred
        ExpressCredentialStore.save(cred)
        loginStates[cred.platform] = ExpressPlatformState(
            platform: cred.platform,
            loggedIn: true,
            needRelogin: false,
            lastCheckAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        identityErrors.removeValue(forKey: cred.platform)
        lastLoginCheckAt = .distantPast
        lastCodeRefreshAt = .distantPast
        lastParcelRefreshAt = .distantPast
    }

    func logout(_ platform: ExpressPlatform) {
        credentials.removeValue(forKey: platform)
        ExpressCredentialStore.clear(platform)
        identityCodes.removeValue(forKey: platform)
        identityErrors.removeValue(forKey: platform)
        loginStates[platform] = ExpressPlatformState(platform: platform, loggedIn: false, needRelogin: false, lastCheckAt: nil)
        allParcels.removeAll { $0.platform == platform }
        cache.parcels = allParcels
        ExpressCredentialStore.saveCache(cache)
        lastLoginCheckAt = .distantPast
    }

    func verifyAllLogins(force: Bool) async {
        if !force, Date().timeIntervalSince(lastLoginCheckAt) < 600 { return }
        guard !checkingAllLogins else { return }
        checkingAllLogins = true
        defer {
            checkingAllLogins = false
            lastLoginCheckAt = Date()
        }

        for p in ExpressPlatform.displayOrder {
            guard let cred = credentials[p] else {
                loginStates[p] = ExpressPlatformState(platform: p, loggedIn: false, needRelogin: false, lastCheckAt: nil)
                continue
            }
            loginStates[p]?.checking = true
            let alive: Bool
            switch p {
            case .pdd: alive = await PddExpressClient.shared.checkAlive(cred: cred)
            case .taobao: alive = await TaobaoExpressClient.shared.checkAlive(cred: cred)
            case .jd: alive = await JdExpressClient.shared.checkAlive(cred: cred)
            case .sf: alive = await SfExpressClient.shared.checkAlive(cred: cred)
            }
            loginStates[p] = ExpressPlatformState(
                platform: p,
                loggedIn: alive,
                needRelogin: !alive,
                lastCheckAt: Int64(Date().timeIntervalSince1970 * 1000),
                checking: false
            )
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    // MARK: - Identity Codes

    func refreshAllIdentityCodes(force: Bool) async {
        if !force, !identityCodes.isEmpty, Date().timeIntervalSince(lastCodeRefreshAt) < 30 { return }
        guard !refreshingCodes else { return }
        refreshingCodes = true
        defer {
            refreshingCodes = false
            lastCodeRefreshAt = Date()
        }

        await withTaskGroup(of: Void.self) { group in
            for p in ExpressPlatform.displayOrder {
                guard credentials[p] != nil else { continue }
                group.addTask {
                    await self.refreshIdentityCode(for: p)
                }
            }
        }
    }

    func refreshIdentityCode(for platform: ExpressPlatform) async {
        guard let cred = credentials[platform] else {
            identityCodes.removeValue(forKey: platform)
            return
        }
        identityErrors.removeValue(forKey: platform)
        do {
            switch platform {
            case .pdd:
                let code = try await PddExpressClient.shared.fetchIdentityCode(cred: cred)
                identityCodes[.pdd] = code
            case .taobao:
                let code = try await TaobaoExpressClient.shared.fetchIdentityCode(cred: cred)
                identityCodes[.taobao] = code
            case .jd:
                let code = try await JdExpressClient.shared.fetchIdentityCode(cred: cred)
                identityCodes[.jd] = code
            case .sf:
                let (code, newSeg) = try await SfExpressClient.shared.fetchIdentityCode(cred: cred)
                identityCodes[.sf] = code
                if let newSeg, cred.extra["staticSeg"] != newSeg {
                    var updated = cred
                    updated.extra["staticSeg"] = newSeg
                    saveCredential(updated)
                }
            }
            loginStates[platform]?.loggedIn = true
            loginStates[platform]?.needRelogin = false
        } catch ExpressError.needRelogin {
            identityErrors[platform] = "\(platform.label)登录已失效，请前往「账号」重新登录"
            loginStates[platform]?.loggedIn = false
            loginStates[platform]?.needRelogin = true
        } catch ExpressError.needActivate(_, let msg) {
            identityErrors[platform] = msg
            if !cache.hideCainiaoActivateTip {
                showCainiaoActivateAlert = true
            }
        } catch {
            identityErrors[platform] = error.localizedDescription
        }
    }

    // MARK: - Parcel Aggregation, Deduplication & Backfill

    func refreshAllParcels(force: Bool) async {
        if !force, !allParcels.isEmpty, Date().timeIntervalSince(lastParcelRefreshAt) < 30 { return }
        guard !refreshingParcels else { return }
        refreshingParcels = true
        parcelError = ""
        defer {
            refreshingParcels = false
            lastParcelRefreshAt = Date()
        }

        let order: [ExpressPlatform] = [.sf, .taobao, .pdd]
        let activePlatforms = order.filter { credentials[$0] != nil }
        guard !activePlatforms.isEmpty else {
            allParcels = []
            return
        }

        var collectedByPlatform: [ExpressPlatform: [ExpressParcel]] = [:]
        var errors: [String] = []

        await withTaskGroup(of: (ExpressPlatform, Result<[ExpressParcel], Error>).self) { group in
            for p in activePlatforms {
                guard let cred = credentials[p] else { continue }
                group.addTask {
                    do {
                        let items = try await self.fetchPlatformParcels(platform: p, cred: cred)
                        return (p, .success(items))
                    } catch {
                        return (p, .failure(error))
                    }
                }
            }

            for await (p, res) in group {
                switch res {
                case .success(let items):
                    collectedByPlatform[p] = items
                    loginStates[p]?.loggedIn = true
                    loginStates[p]?.needRelogin = false
                case .failure(let err):
                    if case ExpressError.needRelogin = err {
                        loginStates[p]?.loggedIn = false
                        loginStates[p]?.needRelogin = true
                    }
                    errors.append(err.localizedDescription)
                }
                // Stream partial merged results immediately as each platform arrives
                let partialRaw = order.flatMap { collectedByPlatform[$0] ?? [] }
                if !partialRaw.isEmpty {
                    allParcels = Self.dedupeParcels(partialRaw)
                }
            }
        }

        let finalRaw = order.flatMap { collectedByPlatform[$0] ?? [] }
        if finalRaw.isEmpty && !errors.isEmpty {
            parcelError = errors.joined(separator: "；")
            return
        }

        var merged = Self.dedupeParcels(finalRaw)
        merged = await backfillPickupCodes(merged)

        allParcels = merged
        cache.parcels = merged
        cache.lastParcelSyncAt = Int64(Date().timeIntervalSince1970 * 1000)
        ExpressCredentialStore.saveCache(cache)
    }

    private func fetchPlatformParcels(platform: ExpressPlatform, cred: ExpressCredential) async throws -> [ExpressParcel] {
        switch platform {
        case .pdd:
            return try await PddExpressClient.shared.fetchExpressList(cred: cred)
        case .taobao:
            var acc: [ExpressParcel] = []
            for page in 1...3 {
                let batch = try await TaobaoExpressClient.shared.fetchExpressList(cred: cred, page: page)
                acc.append(contentsOf: batch)
                if batch.count < 10 { break }
            }
            return acc
        case .sf:
            var acc: [ExpressParcel] = []
            for page in 1...3 {
                let batch = try await SfExpressClient.shared.fetchExpressList(cred: cred, page: page)
                acc.append(contentsOf: batch)
                if batch.count < 10 { break }
            }
            return acc
        case .jd:
            return []
        }
    }

    /// Deduplicates parcels across platforms by `trackingNo` while preserving items without a waybill (e.g. SF MIMP campus).
    static func dedupeParcels(_ items: [ExpressParcel]) -> [ExpressParcel] {
        var map: [String: ExpressParcel] = [:]
        var keys: [String] = []
        for item in items {
            let key = item.canonicalKey
            if let existing = map[key] {
                map[key] = mergeDuplicate(existing, item)
            } else {
                keys.append(key)
                map[key] = item
            }
        }
        return keys.compactMap { map[$0] }
    }

    private static func mergeDuplicate(_ a: ExpressParcel, _ b: ExpressParcel) -> ExpressParcel {
        let aHasReal = !(a.pickupCode ?? "").isEmpty && !isFakePickupCode(a.pickupCode ?? "")
        let main = aHasReal ? a : b
        let other = aHasReal ? b : a
        var merged = main
        if merged.station.isEmpty { merged.station = other.station }
        if merged.stationAddress == nil { merged.stationAddress = other.stationAddress }
        if merged.pickupCode == nil || merged.pickupCode?.isEmpty == true || isFakePickupCode(merged.pickupCode ?? "") {
            if let oc = other.pickupCode, !oc.isEmpty {
                merged.pickupCode = oc
                if merged.pickupCodeSource == nil && other.platform != main.platform {
                    merged.pickupCodeSource = other.platform
                }
            }
        }
        if merged.summary == nil || merged.summary?.isEmpty == true { merged.summary = other.summary }
        if merged.imageUrl == nil || merged.imageUrl?.isEmpty == true { merged.imageUrl = other.imageUrl }
        if let t1 = main.arrivedAt, let t2 = other.arrivedAt {
            merged.arrivedAt = min(t1, t2)
        } else {
            merged.arrivedAt = main.arrivedAt ?? other.arrivedAt
        }
        return merged
    }

    private static func isFakePickupCode(_ code: String) -> Bool {
        code.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
    }

    private func backfillPickupCodes(_ items: [ExpressParcel]) async -> [ExpressParcel] {
        var out = items
        let fallbackOrder: [ExpressPlatform] = [.taobao, .pdd]
        for idx in out.indices {
            let item = out[idx]
            guard item.status == .waitPickup, let no = item.trackingNo, !no.isEmpty else { continue }
            let needsBackfill = (item.pickupCode ?? "").isEmpty || Self.isFakePickupCode(item.pickupCode ?? "")
            guard needsBackfill else { continue }

            var candidates: [ExpressPlatform] = []
            if let savedPlat = cache.pickupChannels[no].flatMap(ExpressPlatform.init(rawValue:)),
               savedPlat != item.platform, credentials[savedPlat] != nil {
                candidates.append(savedPlat)
            }
            for p in fallbackOrder where p != item.platform && !candidates.contains(p) && credentials[p] != nil {
                candidates.append(p)
            }

            for plat in candidates {
                guard let cred = credentials[plat] else { continue }
                let found: String?
                switch plat {
                case .taobao: found = await TaobaoExpressClient.shared.fetchPickupCode(cred: cred, trackingNo: no)
                case .pdd: found = await PddExpressClient.shared.fetchPickupCode(cred: cred, trackingNo: no)
                default: found = nil
                }
                if let code = found, !code.isEmpty, !Self.isFakePickupCode(code) {
                    out[idx].pickupCode = code
                    out[idx].pickupCodeSource = plat
                    cache.pickupChannels[no] = plat.rawValue
                    break
                }
            }
        }
        return out
    }

    // MARK: - Grouping, Manual Picked Override & Detail

    func stationGroups(for tab: ExpressParcelTab, query: String = "") -> [ExpressStationGroup] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = allParcels.filter { item in
            let isManuallyPicked = cache.pickedOverrides[item.canonicalKey] != nil
            let effectiveTab: ExpressParcelTab
            if isManuallyPicked || item.status == .picked || item.status == .timeout {
                effectiveTab = .picked
            } else if item.status == .waitPickup {
                effectiveTab = .wait
            } else {
                effectiveTab = .transit
            }
            guard effectiveTab == tab else { return false }
            if q.isEmpty { return true }
            return item.station.localizedCaseInsensitiveContains(q)
                || (item.trackingNo?.localizedCaseInsensitiveContains(q) ?? false)
                || (item.pickupCode?.localizedCaseInsensitiveContains(q) ?? false)
                || (item.summary?.localizedCaseInsensitiveContains(q) ?? false)
        }

        var order: [String] = []
        var grouped: [String: [ExpressParcel]] = [:]
        for item in filtered {
            let st = item.station.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = st.isEmpty ? "未知驿站" : st
            if grouped[name] == nil { order.append(name) }
            grouped[name, default: []].append(item)
        }
        return order.map { ExpressStationGroup(stationName: $0, items: grouped[$0] ?? []) }
    }

    func count(for tab: ExpressParcelTab) -> Int {
        stationGroups(for: tab).reduce(0) { $0 + $1.items.count }
    }

    func toggleManualPicked(_ item: ExpressParcel) {
        let key = item.canonicalKey
        if cache.pickedOverrides[key] != nil {
            cache.pickedOverrides.removeValue(forKey: key)
        } else {
            cache.pickedOverrides[key] = Int64(Date().timeIntervalSince1970 * 1000)
            // Keep max 200 LRU entries
            if cache.pickedOverrides.count > 200 {
                let oldest = cache.pickedOverrides.sorted { $0.value < $1.value }.prefix(cache.pickedOverrides.count - 200)
                for (k, _) in oldest { cache.pickedOverrides.removeValue(forKey: k) }
            }
        }
        ExpressCredentialStore.saveCache(cache)
    }

    func isManuallyPicked(_ item: ExpressParcel) -> Bool {
        cache.pickedOverrides[item.canonicalKey] != nil
    }

    func fetchDetail(for item: ExpressParcel) async throws -> ExpressDetail {
        let key = item.canonicalKey
        let ttl: TimeInterval = (item.status == .picked || item.status == .timeout) ? 86400 : 60
        if let hit = detailCache[key], Date().timeIntervalSince(hit.fetchedAt) < ttl {
            return hit.detail
        }
        guard let cred = credentials[item.platform] else {
            throw ExpressError.needRelogin(item.platform)
        }
        let detail: ExpressDetail
        switch item.platform {
        case .pdd: detail = try await PddExpressClient.shared.fetchDetail(cred: cred, item: item)
        case .taobao: detail = try await TaobaoExpressClient.shared.fetchDetail(cred: cred, item: item)
        case .sf: detail = try await SfExpressClient.shared.fetchDetail(cred: cred, item: item)
        case .jd: detail = ExpressDetail(trackingNo: item.trackingNo ?? item.id, statusDesc: item.status.label)
        }
        detailCache[key] = (detail, Date())
        return detail
    }

    func suppressCainiaoActivateTip() {
        cache.hideCainiaoActivateTip = true
        ExpressCredentialStore.saveCache(cache)
    }
}
