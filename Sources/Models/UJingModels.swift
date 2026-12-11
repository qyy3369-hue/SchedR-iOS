import Foundation

struct UJingAccount: Codable, Hashable {
    var token: String = ""
    var mobile: String = ""
    var nick: String = ""
    var userId: String = ""
    var serviceSubjectId: Int = 38057
    var college: String = ""
    var loginAt: Int64 = 0
    var balanceFen: Int = -1
    var giftBalanceFen: Int = 0
    var balanceAt: Int64 = 0

    var isLoggedIn: Bool { !token.isEmpty }
    var balanceYuanText: String {
        balanceFen < 0 ? "--" : String(format: "%.2f", Double(balanceFen) / 100.0)
    }
}

struct WaterBinding: Codable, Hashable, Identifiable {
    var cd: String
    var label: String
    var id: String { cd }
}

struct UJingLocalData: Codable, Hashable {
    var account: UJingAccount = UJingAccount()
    var favoriteStoreIds: [String] = []
    var waterBindings: [WaterBinding] = []
    var selectedWaterCd: String = ""
    var showerStoreId: String = ""
    var showerSubjectId: Int = 38057
    var showerCode: String = ""
    var dryerHubId: String = ""
    var dryerMac: String = ""
    var dryerLabel: String = ""
}

// MARK: - Washer

struct WasherDeviceSummary: Codable, Hashable, Identifiable {
    var name: String
    var access: Int
    var num: Int
    var id: String { name }
}

struct WasherStore: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var distanceKm: Double
    var subjectName: String
    var summaries: [WasherDeviceSummary]
}

struct WasherDeviceTag: Codable, Hashable, Identifiable {
    var deviceTypeId: String
    var deviceTypeName: String
    var idleNum: Int
    var totalNum: Int
    var id: String { deviceTypeId }
}

struct WasherAddonOption: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var priceFen: Int
}

struct WasherAddonFeature: Codable, Hashable, Identifiable {
    var key: String
    var name: String
    var tip: String
    var options: [WasherAddonOption]
    var id: String { key }
}

struct WasherProgram: Codable, Hashable, Identifiable {
    var workModelId: Int64
    var workModelName: String
    var basePriceFen: Int
    var timeMinutes: Int
    var tags: [String]
    var description: String
    var additionParams: [String: String] // default first option id
    var addons: [WasherAddonFeature]
    var dryTimeOptions: [Int]

    var id: Int64 { workModelId }
}

struct WasherRunningOrder: Codable, Hashable, Identifiable {
    var orderId: Int64
    var status: String
    var statusRemark: String
    var remainTimeSec: Int
    var payFlag: Int
    var workModel: String
    var deviceNo: String
    var storeName: String
    var deviceTypeName: String
    var priceYuan: Double

    var id: Int64 { orderId }
    var isPaid: Bool { payFlag == 1 }
}

// MARK: - Water

struct WaterOrderDetail: Hashable {
    var orderId: String
    var orderStatus: Int
    var orderStatusName: String
    var warmWaterML: Int
    var hotWaterML: Int
    var payPriceYuan: Double

    var isTerminal: Bool { [50, 51, 53].contains(orderStatus) }
}

// MARK: - Shower

struct ShowerStore: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var free: Int
    var busy: Int
    var fault: Int
    var total: Int
}

struct ShowerUserStatus: Hashable {
    var status: Int
    var ttlSec: Int
    var minHours: Int
    var defaultHours: Int
    var maxHours: Int
    var rechargeBalanceFen: Int

    var isActive: Bool { status != 0 && status != 3 }
}

// MARK: - Dryer & BLE

struct DryerSubDevice: Codable, Hashable, Identifiable {
    var subDeviceId: String
    var index: Int // 1=左, 2=右
    var orderId: String
    var status: Int = -1 // 1=空闲, 3=忙碌, -1=未知
    var reason: String = ""

    var id: String { subDeviceId }
    var label: String { index == 1 ? "左柜 #1" : (index == 2 ? "右柜 #2" : "柜位 #\(index)") }
    var isIdle: Bool { status == 1 }
    var isBusy: Bool { status == 3 }
    /// 服务端报「使用中」但没有关联订单 — 纯 BLE 吹风机机柜常见的状态残留，需蓝牙同步上报刷新。
    var isStuckBusy: Bool { status == 3 && (orderId.isEmpty || orderId == "0") }
    var statusLabel: String {
        if status == -1 { return "状态未知" }
        if isStuckBusy { return "状态待同步" }
        if isBusy { return "使用中" }
        if isIdle { return "空闲" }
        return "不可用(\(status))"
    }
}

struct DryerModelOption: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var timeMinutes: Int
    var priceYuan: Double
    var workModelId: Int = 1
}

struct DryerRunningOrder: Hashable, Identifiable {
    var orderId: String
    var subDeviceId: String
    var deviceIndex: Int
    var storeName: String
    var workModel: String
    var status: String
    var statusRemark: String
    var payFlag: Int
    var priceYuan: Double
    var remainTimeSec: Int

    var id: String { orderId }
    var isPaid: Bool { payFlag == 1 || payFlag == 2 }
}

struct DryerHubInfo: Hashable {
    var hubId: String
    var macAddress: String // 12 uppercase hex chars
    var subDevices: [DryerSubDevice]
}

struct BLECommandPacket: Codable, Hashable {
    var packageSerialNum: Int
    var packagePayLength: Int
    var packagePayload: String
}

// MARK: - Orders & Recharge

struct UJingUnifiedOrder: Identifiable, Hashable {
    var id: String
    var category: String // "洗衣" | "饮水" | "洗浴" | "吹风" | "充值"
    var storeName: String
    var deviceNo: String
    var createdAt: String
    var amountText: String
    var statusText: String
    var detailNote: String = ""
}

struct RechargeTier: Identifiable, Hashable {
    var id: String
    var priceFen: Int
    var giftFen: Int
}

struct PaymentMethodInfo: Hashable {
    var channel: String
    var branchType: Int
    var signed: Bool
}

enum UJingPayResult: Hashable {
    case paidImmediately
    case openAlipayURL(String)
    case alipayOrderInfo(String)
    case needsPoll
    case insufficientBalance(String)
    case failed(String)
}
