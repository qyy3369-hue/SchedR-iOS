# SchedR iOS

基于开源项目 [Alansmaolt/SchedR](https://github.com/Alansmaolt/SchedR)（MIT License）移植的原生 SwiftUI iOS 版天津工业大学（TGU）校园助手，使用 GitHub Actions 云端自动编译未签名 `.ipa`，可直接通过 **SideStore** 侧载安装到 iPhone。

## 已移植功能模块
- **天工大 URP 教务**：双 MD5 登录、远程 OCR 自动识别验证码（失败自动回落手输）、课表同步、成绩查询与绩点统计、考试安排
- **日程与课表**：今日时间轴（上课中/课间/下节倒计时）、多周网格课表、法定节假日调休标记、单双周、自定义课程、调课/停课、课表异动比对、课程笔记、上课本地通知提醒
- **学习与考研**：成绩分布图表、考试倒计时、四六级倒计时与学习笔记、课表洞察（学费消耗/健康指数/牢狱指数/空闲块）、内置考研院校/408目录/分数线数据库、择校推荐引擎与四阶段复习计划
- **宿舍电费**：慧新E校照明电费（键盘查表登录 + 四级联动绑定 + 30天消耗曲线与预计可用天数）+ 空调电费绑定查询与充值跳转
- **学习通**：AES-128-CBC 加密登录、通知中心（签到/作业/调课提取）、原生作业作答/图片上传/提交与回读验证、图书馆座位预约与原生扫码签到
- **U净校园生活**：双通道（Weex/H5）短信登录、全校洗衣房列表/程序加购/下单/小票余额与支付宝拉起/进度控制、饮水机扫码直连与10分钟会话复用、洗浴门店/用水码/定时预约、吹风机扫码与 CoreBluetooth 蓝牙直连（Cypress 20736 协议）、余额充值与账单
- **好友课表 & 工具**：`SCHEDR1:` 压缩好友码导入/导出、教务导入好友、共同空闲时间计算、快递取件码快捷入口、ZIP 整包备份恢复、明暗主题与底栏/常用工具自定义

## SideStore 软件源一键订阅（推荐）
订阅软件源后，可在 SideStore 内直接安装并接收后续每次云端构建的一键升级更新：

- **软件源地址**：`https://raw.githubusercontent.com/qyy3369-hue/SchedR-iOS/main/source.json`
- **一键订阅链接**：[在 SideStore 中打开订阅](sidestore://source?url=https://raw.githubusercontent.com/qyy3369-hue/SchedR-iOS/main/source.json)（`sidestore://source?url=https://raw.githubusercontent.com/qyy3369-hue/SchedR-iOS/main/source.json`）

也可在 iPhone 上打开 **SideStore** → **Sources（源）** → 右上角 `+` → 粘贴上方软件源地址添加。

## 手动侧载安装方式
1. 前往本仓库 **Releases** 页面下载最新的 `SchedR-iOS.ipa`
2. 在 iPhone 上打开 **SideStore** → 点击 `+` → 选择下载好的 `.ipa` 文件即可自动重签安装
