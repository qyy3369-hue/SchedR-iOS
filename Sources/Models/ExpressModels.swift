import Foundation
import SwiftUI

enum ExpressPlatform: String, Codable, CaseIterable, Identifiable {
    case pdd = "PDD"
    case taobao = "TAOBAO"
    case jd = "JD"
    case sf = "SF"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .pdd: return "拼多多"
        case .taobao: return "淘宝"
        case .jd: return "京东"
        case .sf: return "顺丰"
        }
    }

    var fullLabel: String {
        switch self {
        case .pdd: return "拼多多 / 多多驿站"
        case .taobao: return "淘宝 / 菜鸟驿站"
        case .jd: return "京东"
        case .sf: return "顺丰"
        }
    }

    var brandColor: Color {
        switch self {
        case .pdd: return Color(red: 0.878, green: 0.180, blue: 0.141)    // #E02E24
        case .taobao: return Color(red: 1.000, green: 0.314, blue: 0.000) // #FF5000
        case .jd: return Color(red: 0.882, green: 0.145, blue: 0.106)     // #E1251B
        case .sf: return Color(red: 0.129, green: 0.145, blue: 0.173)     // #21252C
        }
    }

    var systemImage: String {
        switch self {
        case .pdd: return "shippingbox.fill"
        case .taobao: return "cube.box.fill"
        case .jd: return "barcode.viewfinder"
        case .sf: return "paperplane.fill"
        }
    }

    var supportsParcelList: Bool {
        self != .jd
    }

    static var displayOrder: [ExpressPlatform] {
        [.taobao, .pdd, .jd, .sf]
    }
}

enum ExpressCodeType: String, Codable {
    case qr = "QR"
    case barcode = "BARCODE"
}

enum ExpressStatus: String, Codable {
    case waitPickup = "WAIT_PICKUP"
    case inTransit = "IN_TRANSIT"
    case picked = "PICKED"
    case timeout = "TIMEOUT"
    case unknown = "UNKNOWN"

    var label: String {
        switch self {
        case .waitPickup: return "待取件"
        case .inTransit: return "运输中"
        case .picked: return "已签收"
        case .timeout: return "已超时"
        case .unknown: return "运输中"
        }
    }
}

enum ExpressParcelTab: Int, CaseIterable, Identifiable {
    case wait = 0
    case transit = 1
    case picked = 2

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .wait: return "待取件"
        case .transit: return "运输中"
        case .picked: return "已签收"
        }
    }
}

struct ExpressCredential: Codable, Equatable {
    var platform: ExpressPlatform
    var token: String
    var extra: [String: String] = [:]
    var capturedAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
}

struct ExpressIdentityCode: Codable, Identifiable, Equatable {
    var id: String { "\(platform.rawValue)-\(content)" }
    var platform: ExpressPlatform
    var type: ExpressCodeType
    var content: String
    var expireAt: Int64?
}

struct ExpressParcel: Codable, Identifiable, Equatable {
    var id: String
    var platform: ExpressPlatform
    var station: String
    var stationAddress: String?
    var trackingNo: String?
    var pickupCode: String?
    var pickupCodeSource: ExpressPlatform?
    var summary: String?
    var imageUrl: String?
    var status: ExpressStatus
    var arrivedAt: Int64?
    var raw: String?

    var canonicalKey: String {
        if let no = trackingNo?.trimmingCharacters(in: .whitespacesAndNewlines), !no.isEmpty {
            return no
        }
        return "\(platform.rawValue):\(id)"
    }
}

struct ExpressStationGroup: Identifiable, Equatable {
    var id: String { stationName }
    var stationName: String
    var items: [ExpressParcel]
}

struct ExpressTrackPoint: Codable, Identifiable, Equatable {
    var id: String { "\(opTime ?? "")-\(opName ?? "")-\(description ?? "")" }
    var opName: String?
    var opTime: String?
    var description: String?
}

struct ExpressDetail: Codable, Equatable {
    var trackingNo: String
    var statusDesc: String?
    var courier: String?
    var goodsName: String?
    var goodsImage: String?
    var tracks: [ExpressTrackPoint] = []
    var fromTo: String?
    var sender: String?
    var receiver: String?
}

struct ExpressPlatformState: Equatable {
    var platform: ExpressPlatform
    var loggedIn: Bool = false
    var needRelogin: Bool = false
    var lastCheckAt: Int64?
    var checking: Bool = false

    var statusText: String {
        if checking { return "检查中..." }
        if loggedIn { return "已登录" }
        if needRelogin { return "需重登" }
        return "未登录"
    }
}

enum ExpressError: LocalizedError {
    case needRelogin(ExpressPlatform)
    case needActivate(ExpressPlatform, String)
    case signFailed(ExpressPlatform, String)
    case rateLimited(ExpressPlatform)
    case parseFailed(ExpressPlatform, String)
    case networkError(ExpressPlatform, String)

    var errorDescription: String? {
        switch self {
        case .needRelogin(let p): return "\(p.label)登录已失效，请重新登录"
        case .needActivate(_, let msg): return msg
        case .signFailed(let p, let msg): return "\(p.label)签名失败：\(msg)"
        case .rateLimited(let p): return "\(p.label)请求过于频繁，请稍后再试"
        case .parseFailed(let p, let msg): return "\(p.label)：\(msg)"
        case .networkError(let p, let msg): return "\(p.label)网络错误：\(msg)"
        }
    }
}

struct ExpressDiskCache: Codable {
    var parcels: [ExpressParcel] = []
    var pickedOverrides: [String: Int64] = [:]
    var pickupChannels: [String: String] = [:]
    var trackedNos: [String: String] = [:]
    var lastParcelSyncAt: Int64 = 0
    var hideCainiaoActivateTip: Bool = false
}

// MARK: - Taobao Multi-Account & Risk Check Models

struct TaobaoAccountOption: Identifiable, Equatable {
    var id: String { uniqId }
    let uniqId: String
    let nick: String
    let imageUrl: String
    let isMostFrequently: Bool
    let lastActiveTime: String
}

enum TaobaoLoginOutcome {
    case success(ExpressCredential)
    case multiAccount(accounts: [TaobaoAccountOption], returnUrl: String)
    case riskCheck(url: String, cookies: [String: String])
}

// MARK: - PDD QR & 2FA Models

struct PddQRSession {
    let secretKey: String
    let qrContent: String
}

enum PddQRTicketOutcome {
    case success(ExpressCredential)
    case need2FA(verifyAuthToken: String, ticket: String, secretKey: String)
    case failed(String)
}

struct PddQuizChallenge {
    let questionId: String
    let desc: String
    let style: Int
    let correctCount: Int
    let orderNumber: Int
    let options: [(key: String, value: String)]
}

enum Pdd2FAMode {
    case sms(salt: String)
    case quiz(salt: String, challenge: PddQuizChallenge)
    case webView(url: String)
}

// MARK: - JD Pre-Login Session

struct JdSmsSession {
    let phone: String
    let sid: String
    let salt: String
    let wxToken: String
    let guid: String
    let captchaUrl: String
}

// MARK: - SF Geetest Result

struct SfGeetestValidate: Codable {
    let lot_number: String
    let captcha_output: String
    let pass_token: String
    let gen_time: String
}
