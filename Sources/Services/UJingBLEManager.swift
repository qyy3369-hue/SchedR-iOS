import Foundation
import CoreBluetooth

/// Full iOS CoreBluetooth port of `UJingBleClient.kt` + `DryerLauncher.kt` (Cypress 20736 protocol).
/// Adapts Android MAC-based direct connection to iOS advertisement-packet MAC matching (forward & reversed).
@MainActor
final class UJingBLEManager: NSObject, ObservableObject {
    static let serviceUUID = CBUUID(string: "6569A8E8-1C4D-A184-5C4B-3D365C6DF1F3")
    static let deviceAppDataUUID = CBUUID(string: "27BF7B55-19B2-44B3-414B-4E37809D959E")
    static let appDeviceDataUUID = CBUUID(string: "195FB501-E2ED-14B0-984C-041AE69F1A39")
    static let deviceAppAckUUID = CBUUID(string: "239B91E2-66A0-18BF-8D44-05515BC685C4")
    static let appDeviceAckUUID = CBUUID(string: "6E2C0961-AB91-2481-BC4E-3D0DB126FDD7")
    static let readRandomHex = "00010100FFFFFFFF"

    @Published var logs: [String] = []
    @Published var isRunning: Bool = false

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var chDeviceData: CBCharacteristic?
    private var chAppData: CBCharacteristic?
    private var chDeviceAck: CBCharacteristic?
    private var chAppAck: CBCharacteristic?

    private var targetMac: String = ""
    private var frameCounter: UInt8 = 0
    private var receivedGroups: [UInt8: (total: Int, packets: [Int: BLECommandPacket])] = [:]
    private var notifyCount = 0

    private var stateReadyCont: CheckedContinuation<Void, Error>?
    private var scanCont: CheckedContinuation<CBPeripheral, Error>?
    private var connectCont: CheckedContinuation<Void, Error>?
    private var discoverCont: CheckedContinuation<Void, Error>?
    private var notifyCont: CheckedContinuation<Void, Error>?
    private var replyCont: CheckedContinuation<(frameNum: UInt8, total: Int, packets: [BLECommandPacket]), Error>?

    private func log(_ msg: String) {
        logs.append(msg)
    }

    func launchDryer(token: String, macAddress: String, deviceIndex: Int, orderId: String) async throws {
        isRunning = true
        logs = []
        frameCounter = 0
        receivedGroups = [:]
        notifyCount = 0
        targetMac = macAddress.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "").uppercased()
        defer {
            cleanup()
            isRunning = false
        }

        // 1. Power on BLE
        log("初始化蓝牙模块...")
        try await ensurePoweredOn()

        // 2. Scan and match peripheral by MAC in ManufacturerData / ServiceData / Name
        log("扫描附近吹风机（目标 MAC: \(targetMac)）...")
        let found = try await scanForMac(targetMac, timeout: 12)
        self.peripheral = found
        found.delegate = self

        // 3. Connect & discover service + 4 characteristics
        log("正在连接吹风机 \(found.name ?? found.identifier.uuidString.prefix(8).description)...")
        try await connect(found)
        try await discoverCharacteristics(found)

        // 4. Enable Notify on both DEVICE_APP_DATA & DEVICE_APP_ACK, sleep 200ms
        log("开启双向数据通道...")
        try await enableNotifications()
        try await Task.sleep(nanoseconds: 200_000_000)

        // 5. Handshake READ_RANDOM (up to 3 tries)
        log("蓝牙握手中（读取随机数）...")
        var handshaked = false
        for attempt in 1...3 {
            do {
                try writeHex(Self.readRandomHex, to: chAppData)
                let reply = try await waitReply(timeout: 3.0)
                try await reportThenAck(token: token, mac: targetMac, reply: reply)
                handshaked = true
                break
            } catch {
                log("握手第 \(attempt) 次超时，重试...")
            }
        }
        guard handshaked else {
            throw NSError(domain: "BLE", code: 2, userInfo: [NSLocalizedDescriptionKey: "吹风机蓝牙握手失败，请靠近设备重试"])
        }

        // 6. Sync queryOrderStatus
        log("同步订单状态到设备...")
        let orderCmds = try await UJingClient.shared.fetchBLECommands(token: token, type: "queryOrderStatus", mac: targetMac, deviceIndex: deviceIndex)
        if !orderCmds.isEmpty {
            let reply = try await sendPacketBatch(orderCmds, timeout: 6.5)
            try await reportThenAck(token: token, mac: targetMac, reply: reply)
        }

        // 7. Sync queryDeviceStatus
        log("同步设备状态...")
        let devCmds = try await UJingClient.shared.fetchBLECommands(token: token, type: "queryDeviceStatus", mac: targetMac, deviceIndex: deviceIndex)
        if !devCmds.isEmpty {
            let reply = try await sendPacketBatch(devCmds, timeout: 6.5)
            try await reportThenAck(token: token, mac: targetMac, reply: reply)
        }

        // 8. Sleep 2000ms before startWash
        try await Task.sleep(nanoseconds: 2_000_000_000)

        // 9. Fetch startWash frames (retry up to 3x if server hasn't digested dataReport yet)
        var startFrames: (orderFrames: [String], washFrames: [String]) = ([], [])
        for attempt in 1...3 {
            log("请求启动指令（第 \(attempt) 次）...")
            startFrames = try await UJingClient.shared.fetchDryerStartWashFrames(token: token, mac: targetMac, deviceIndex: deviceIndex, orderId: orderId)
            if !startFrames.orderFrames.isEmpty || !startFrames.washFrames.isEmpty { break }
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let reDev = try await UJingClient.shared.fetchBLECommands(token: token, type: "queryDeviceStatus", mac: targetMac, deviceIndex: deviceIndex)
            if !reDev.isEmpty, let rep = try? await sendPacketBatch(reDev, timeout: 6.0) {
                try? await reportThenAck(token: token, mac: targetMac, reply: rep)
            }
        }
        guard !startFrames.orderFrames.isEmpty || !startFrames.washFrames.isEmpty else {
            throw NSError(domain: "BLE", code: 3, userInfo: [NSLocalizedDescriptionKey: "服务端未下发启动指令，请确认订单已支付"])
        }

        // 10. Write orderCommand & washCommand
        if !startFrames.orderFrames.isEmpty {
            log("下发订单控制帧...")
            if let rep = try? await sendRawHexFrames(startFrames.orderFrames, timeout: 6.0) {
                try? await reportThenAck(token: token, mac: targetMac, reply: rep)
            }
        }
        if !startFrames.washFrames.isEmpty {
            log("下发启动吹风指令...")
            if let rep = try? await sendRawHexFrames(startFrames.washFrames, timeout: 6.0) {
                try? await reportThenAck(token: token, mac: targetMac, reply: rep)
            }
        }

        // 11. Keep connection open 3s
        log("启动指令已发送，保持连接确认中...")
        try await Task.sleep(nanoseconds: 3_000_000_000)
        log("吹风机启动完成！")
    }

    /// 蓝牙同步机柜真实状态到服务端（清除纯 BLE 吹风机「假使用中 / 状态残留」）。
    func syncDryerStatus(token: String, macAddress: String, deviceIndices: [Int] = [1, 2]) async throws {
        isRunning = true
        logs = []
        frameCounter = 0
        receivedGroups = [:]
        notifyCount = 0
        targetMac = macAddress.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "").uppercased()
        defer {
            cleanup()
            isRunning = false
        }

        log("初始化蓝牙，准备同步机柜状态...")
        try await ensurePoweredOn()

        log("扫描附近吹风机（MAC: \(targetMac)）...")
        let found = try await scanForMac(targetMac, timeout: 10)
        self.peripheral = found
        found.delegate = self

        log("连接机柜并发现服务...")
        try await connect(found)
        try await discoverCharacteristics(found)
        try await enableNotifications()
        try await Task.sleep(nanoseconds: 200_000_000)

        log("蓝牙握手中...")
        var handshaked = false
        for attempt in 1...3 {
            do {
                try writeHex(Self.readRandomHex, to: chAppData)
                let reply = try await waitReply(timeout: 3.0)
                try await reportThenAck(token: token, mac: targetMac, reply: reply)
                handshaked = true
                break
            } catch {
                log("握手第 \(attempt) 次超时，重试...")
            }
        }
        guard handshaked else {
            throw NSError(domain: "BLE", code: 2, userInfo: [NSLocalizedDescriptionKey: "蓝牙握手失败，请靠近机柜后重试"])
        }

        let uniqueIndices = Array(NSOrderedSet(array: deviceIndices)) as? [Int] ?? [1, 2]
        for idx in uniqueIndices {
            log("同步柜位 #\(idx) 订单与设备状态...")
            if let orderCmds = try? await UJingClient.shared.fetchBLECommands(token: token, type: "queryOrderStatus", mac: targetMac, deviceIndex: idx),
               !orderCmds.isEmpty,
               let rep = try? await sendPacketBatch(orderCmds, timeout: 5.5) {
                try? await reportThenAck(token: token, mac: targetMac, reply: rep)
            }
            if let devCmds = try? await UJingClient.shared.fetchBLECommands(token: token, type: "queryDeviceStatus", mac: targetMac, deviceIndex: idx),
               !devCmds.isEmpty,
               let rep = try? await sendPacketBatch(devCmds, timeout: 5.5) {
                try? await reportThenAck(token: token, mac: targetMac, reply: rep)
            }
        }

        log("等待服务端刷新机柜空闲状态...")
        try await Task.sleep(nanoseconds: 1_500_000_000)
        log("机柜状态同步完成")
    }

    // MARK: - Protocol Framing & ACK (exact port of UJingBleClient)

    private func sendPacketBatch(_ packets: [BLECommandPacket], timeout: TimeInterval) async throws -> (frameNum: UInt8, total: Int, packets: [BLECommandPacket]) {
        frameCounter &+= 1
        let fNum = frameCounter
        let total = packets.count
        var hexFrames: [String] = []
        for p in packets {
            let h = String(format: "%02X%02X%02X%02X", fNum, total, p.packageSerialNum & 0xFF, p.packagePayLength & 0xFF) + p.packagePayload.uppercased()
            hexFrames.append(h)
        }
        return try await sendRawHexFrames(hexFrames, timeout: timeout)
    }

    private func sendRawHexFrames(_ frames: [String], timeout: TimeInterval) async throws -> (frameNum: UInt8, total: Int, packets: [BLECommandPacket]) {
        for (idx, hex) in frames.enumerated() {
            try writeHex(hex, to: chAppData)
            if idx + 1 < frames.count {
                try await Task.sleep(nanoseconds: 120_000_000)
            }
        }
        return try await waitReply(timeout: timeout)
    }

    /// CRITICAL ORDER: POST dataReport FIRST and await completion, THEN send APP_DEVICE_ACK.
    private func reportThenAck(token: String, mac: String, reply: (frameNum: UInt8, total: Int, packets: [BLECommandPacket])) async throws {
        try await UJingClient.shared.reportBLEData(token: token, mac: mac, packets: reply.packets)
        let ackHex = Self.buildAckFrame(frameNum: reply.frameNum, total: reply.total, packets: reply.packets)
        try writeHex(ackHex, to: chAppAck)
    }

    static func buildAckFrame(frameNum: UInt8, total: Int, packets: [BLECommandPacket]) -> String {
        var xorSeq = 0
        var sumLen = 0
        for p in packets {
            if (1...7).contains(p.packageSerialNum) {
                xorSeq ^= (1 << p.packageSerialNum)
            }
            sumLen = (sumLen + p.packagePayLength) & 0xFF
        }
        let finish = packets.count >= total ? "00" : "01"
        return String(format: "%02X%02X%02X%02X%@", frameNum, total & 0xFF, xorSeq & 0xFF, sumLen, finish)
    }

    private func writeHex(_ hex: String, to ch: CBCharacteristic?) throws {
        guard let p = peripheral, let ch = ch, let data = Self.hexToData(hex) else {
            throw NSError(domain: "BLE", code: 4, userInfo: [NSLocalizedDescriptionKey: "蓝牙特征未就绪"])
        }
        p.writeValue(data, for: ch, type: .withResponse)
    }

    // MARK: - CoreBluetooth Async Bridges

    private func ensurePoweredOn() async throws {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        }
        guard let c = central else { return }
        if c.state == .poweredOn { return }
        if c.state == .unauthorized || c.state == .unsupported {
            throw NSError(domain: "BLE", code: 1, userInfo: [NSLocalizedDescriptionKey: "请在系统设置中开启蓝牙权限"])
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.stateReadyCont = cont
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                if let pending = self?.stateReadyCont {
                    self?.stateReadyCont = nil
                    pending.resume(throwing: NSError(domain: "BLE", code: 1, userInfo: [NSLocalizedDescriptionKey: "蓝牙未开启或初始化超时"]))
                }
            }
        }
    }

    private func scanForMac(_ mac: String, timeout: TimeInterval) async throws -> CBPeripheral {
        guard let c = central else { throw NSError(domain: "BLE", code: 1) }
        return try await withCheckedThrowingContinuation { cont in
            self.scanCont = cont
            // Scan without service filter so ManufacturerData carrying MAC is discovered reliably
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if let pending = self?.scanCont {
                    self?.scanCont = nil
                    self?.central?.stopScan()
                    pending.resume(throwing: NSError(domain: "BLE", code: 5, userInfo: [NSLocalizedDescriptionKey: "未扫描到目标吹风机（\(mac)），请确认站在设备旁并已打开蓝牙"]))
                }
            }
        }
    }

    private func connect(_ p: CBPeripheral) async throws {
        guard let c = central else { throw NSError(domain: "BLE", code: 1) }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.connectCont = cont
            c.connect(p, options: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                if let pending = self?.connectCont {
                    self?.connectCont = nil
                    pending.resume(throwing: NSError(domain: "BLE", code: 6, userInfo: [NSLocalizedDescriptionKey: "蓝牙连接超时"]))
                }
            }
        }
    }

    private func discoverCharacteristics(_ p: CBPeripheral) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.discoverCont = cont
            p.discoverServices([Self.serviceUUID])
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                if let pending = self?.discoverCont {
                    self?.discoverCont = nil
                    pending.resume(throwing: NSError(domain: "BLE", code: 7, userInfo: [NSLocalizedDescriptionKey: "发现蓝牙服务超时"]))
                }
            }
        }
    }

    private func enableNotifications() async throws {
        guard let p = peripheral, let dCh = chDeviceData, let aCh = chDeviceAck else {
            throw NSError(domain: "BLE", code: 8, userInfo: [NSLocalizedDescriptionKey: "缺少设备通知特征"])
        }
        notifyCount = 0
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.notifyCont = cont
            p.setNotifyValue(true, for: dCh)
            p.setNotifyValue(true, for: aCh)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if let pending = self?.notifyCont {
                    self?.notifyCont = nil
                    pending.resume()
                }
            }
        }
    }

    private func waitReply(timeout: TimeInterval) async throws -> (frameNum: UInt8, total: Int, packets: [BLECommandPacket]) {
        try await withCheckedThrowingContinuation { cont in
            self.replyCont = cont
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                if let pending = self?.replyCont {
                    self?.replyCont = nil
                    pending.resume(throwing: NSError(domain: "BLE", code: 9, userInfo: [NSLocalizedDescriptionKey: "等待设备回复超时"]))
                }
            }
        }
    }

    private func cleanup() {
        central?.stopScan()
        if let p = peripheral { central?.cancelPeripheralConnection(p) }
        peripheral = nil
        chDeviceData = nil; chAppData = nil; chDeviceAck = nil; chAppAck = nil
    }

    static func reversedMacHex(_ mac: String) -> String {
        let chars = Array(mac)
        guard chars.count == 12 else { return mac }
        var pairs: [String] = []
        for i in stride(from: 0, to: 12, by: 2) {
            pairs.append(String(chars[i...(i + 1)]))
        }
        return pairs.reversed().joined()
    }

    static func hexToData(_ hex: String) -> Data? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { return nil }
        var data = Data(capacity: clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }
}

extension UJingBLEManager: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        Task { @MainActor in
            if central.state == .poweredOn, let cont = self.stateReadyCont {
                self.stateReadyCont = nil
                cont.resume()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let mfgHex = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)?.map { String(format: "%02X", $0) }.joined() ?? ""
        let localName = ((advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? "").replacingOccurrences(of: ":", with: "").uppercased()
        let serviceDataHex = ((advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?.values.map { d in d.map { String(format: "%02X", $0) }.joined() }.joined(separator: "|")) ?? ""

        Task { @MainActor in
            guard let cont = self.scanCont else { return }
            let want = self.targetMac
            let rev = Self.reversedMacHex(want)
            let matched = mfgHex.contains(want) || mfgHex.contains(rev)
                || serviceDataHex.contains(want) || serviceDataHex.contains(rev)
                || localName.contains(want) || (want.count >= 6 && localName.contains(String(want.suffix(6))))
            if matched {
                self.scanCont = nil
                central.stopScan()
                cont.resume(returning: peripheral)
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            if let cont = self.connectCont {
                self.connectCont = nil
                cont.resume()
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        Task { @MainActor in
            if let cont = self.connectCont {
                self.connectCont = nil
                cont.resume(throwing: error ?? NSError(domain: "BLE", code: 6))
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            if let svc = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) {
                peripheral.discoverCharacteristics([Self.deviceAppDataUUID, Self.appDeviceDataUUID, Self.deviceAppAckUUID, Self.appDeviceAckUUID], for: svc)
            } else if let cont = self.discoverCont {
                self.discoverCont = nil
                cont.resume(throwing: NSError(domain: "BLE", code: 7, userInfo: [NSLocalizedDescriptionKey: "未找到 U净 吹风机蓝牙服务"]))
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        Task { @MainActor in
            for ch in service.characteristics ?? [] {
                switch ch.uuid {
                case Self.deviceAppDataUUID: self.chDeviceData = ch
                case Self.appDeviceDataUUID: self.chAppData = ch
                case Self.deviceAppAckUUID: self.chDeviceAck = ch
                case Self.appDeviceAckUUID: self.chAppAck = ch
                default: break
                }
            }
            if let cont = self.discoverCont {
                self.discoverCont = nil
                if self.chDeviceData != nil && self.chAppData != nil && self.chAppAck != nil {
                    cont.resume()
                } else {
                    cont.resume(throwing: NSError(domain: "BLE", code: 7, userInfo: [NSLocalizedDescriptionKey: "吹风机蓝牙特征不完整"]))
                }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        Task { @MainActor in
            self.notifyCount += 1
            if self.notifyCount >= 2, let cont = self.notifyCont {
                self.notifyCont = nil
                cont.resume()
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.deviceAppDataUUID, let data = characteristic.value else { return }
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return }

        Task { @MainActor in
            let frameNum = bytes[0]
            let total = Int(bytes[1])
            let seq = Int(bytes[2])
            var len = Int(bytes[3])
            // Cabinet firmware quirk: raw[3] == 0x00 while actual length is at raw[4]
            if len == 0 && bytes.count > 5 {
                let alt = Int(bytes[4])
                len = (alt >= 1 && alt <= bytes.count - 4) ? alt : (bytes.count - 4)
            }
            let payloadHex = bytes.dropFirst(4).map { String(format: "%02X", $0) }.joined()
            let pkt = BLECommandPacket(packageSerialNum: seq, packagePayLength: len, packagePayload: payloadHex)

            var group = self.receivedGroups[frameNum] ?? (total: total, packets: [:])
            group.total = max(group.total, total)
            group.packets[seq] = pkt
            self.receivedGroups[frameNum] = group

            if group.total > 0 && group.packets.count >= group.total {
                let sorted = group.packets.keys.sorted().compactMap { group.packets[$0] }
                self.receivedGroups.removeValue(forKey: frameNum)
                if let cont = self.replyCont {
                    self.replyCont = nil
                    cont.resume(returning: (frameNum, group.total, sorted))
                }
            }
        }
    }
}
