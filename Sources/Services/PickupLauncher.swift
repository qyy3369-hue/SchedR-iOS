import Foundation
import UIKit

struct PickupTarget: Identifiable {
    let id: String
    let title: String
    let badge: String
    let appURLs: [String]
    let webURL: String
}

enum PickupLauncher {
    static let all: [PickupTarget] = [
        PickupTarget(
            id: "taobao",
            title: "淘宝取件码",
            badge: "淘",
            appURLs: [
                "taobao://m.taobao.com/tbopen/index.html?h5Url=https%3A%2F%2Fpages-fast.m.taobao.com%2Fwow%2Fz%2Funiapp%2F1011717%2Flast-mile-fe%2Fend-collect-platform%2Fidentity-code%3Fx-ssr%3Dtrue",
                "tbopen://m.taobao.com/tbopen/index.html?h5Url=https%3A%2F%2Fpages-fast.m.taobao.com%2Fwow%2Fz%2Funiapp%2F1011717%2Flast-mile-fe%2Fend-collect-platform%2Fidentity-code%3Fx-ssr%3Dtrue"
            ],
            webURL: "https://pages-fast.m.taobao.com/wow/z/uniapp/1011717/last-mile-fe/end-collect-platform/identity-code?x-ssr=true"
        ),
        PickupTarget(
            id: "taobao_pending",
            title: "淘宝待取快递",
            badge: "淘",
            appURLs: [
                "taobao://m.taobao.com/tbopen/index.html?h5Url=https%3A%2F%2Fpages-fast.m.taobao.com%2Fwow%2Fz%2Funiapp%2F1100333%2Flast-mile-fe%2Fm-end-school-tab%2Fhome",
                "tbopen://m.taobao.com/tbopen/index.html?h5Url=https%3A%2F%2Fpages-fast.m.taobao.com%2Fwow%2Fz%2Funiapp%2F1100333%2Flast-mile-fe%2Fm-end-school-tab%2Fhome"
            ],
            webURL: "https://pages-fast.m.taobao.com/wow/z/uniapp/1100333/last-mile-fe/m-end-school-tab/home"
        ),
        PickupTarget(
            id: "pinduoduo",
            title: "拼多多取件码",
            badge: "拼",
            appURLs: [
                "pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE&entry_source=11&refer_page_name=login&refer_page_sn=10169",
                "pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE&entry_source=11",
                "pinduoduo://com.xunmeng.pinduoduo/mdkd/package"
            ],
            webURL: "https://m.pinduoduo.net/mdkd/package?entry_source=18&extra_params=from_wx_jump%3D1&p_channel=0"
        ),
        PickupTarget(
            id: "pinduoduo_pending",
            title: "拼多多待取快递",
            badge: "拼",
            appURLs: ["pinduoduo://com.xunmeng.pinduoduo/mdkd/package"],
            webURL: "https://m.pinduoduo.net/mdkd/package?entry_source=18&extra_params=from_wx_jump%3D1&p_channel=0"
        ),
        PickupTarget(
            id: "cainiao",
            title: "菜鸟身份码",
            badge: "菜",
            appURLs: ["cainiao://desktop/station_code"],
            webURL: "https://market.m.taobao.com/app/cn-yz/multi-activity/authCode.html?bizEntry=ALIPAY_GUOGUO"
        ),
        PickupTarget(
            id: "jd",
            title: "京东待取快递",
            badge: "京",
            appURLs: ["openjd://virtual?params=%7B%22category%22%3A%22jump%22%2C%22des%22%3A%22orderlist%22%7D"],
            webURL: "https://order.jd.com/center/list.action"
        ),
        PickupTarget(
            id: "xhs",
            title: "小红书待取快递",
            badge: "书",
            appURLs: ["xhsdiscover://rn/lancer-order/order/list"],
            webURL: "https://www.xiaohongshu.com/"
        )
    ]

    @MainActor
    static func open(id: String) {
        guard let target = all.first(where: { $0.id == id }) else { return }
        for raw in target.appURLs {
            if let url = URL(string: raw), UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return
            }
        }
        if let web = URL(string: target.webURL) {
            UIApplication.shared.open(web)
        }
    }
}
