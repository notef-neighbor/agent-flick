@preconcurrency import CoreBluetooth
import Combine
import Foundation

struct ProbeError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Credits: interoperates with the Manina AI (Henry Yuan) BLE application protocol.
@MainActor
final class AdvLink: NSObject, ObservableObject {
    @Published private(set) var label = "未接続"
    /// The connected board, by its advertised name and the board its status names: two boards can offer the same
    /// service (the Cardputer and the Stack-Chan), and only one of them is the iPhone's pointer.
    @Published private(set) var boardName = ""
    @Published private(set) var paired = false
    @Published private(set) var hid = false
    @Published private(set) var busy = false
    /// What the board says about an instruction of its own (see BoardLine).
    var onBoard: ((BoardLine.Message) -> Void)?
    private var central: CBCentralManager!
    private var board: CBPeripheral?
    private var cmd: CBCharacteristic?
    private var reply: CBCharacteristic?
    private var status: CBCharacteristic?
    private var net: CBCharacteristic?
    // The board answers every phone it knows; a random start keeps another session's reply from matching ours.
    private var nextID = UInt32.random(in: 1...1_000_000)
    private var current: (UInt32, CheckedContinuation<Void, Error>)?
    private var timeout: Task<Void, Never>?
    private var scanTimer: Task<Void, Never>?
    private var statusPoll: Task<Void, Never>?
    private var wantedScan = false
    private var usedConnectedLookup = false
    private static let lastBoardKey = "lastVerifiedCardputer"

    private static func uuid(_ suffix: String) -> CBUUID {
        CBUUID(string: "6E400001-A9E8-4B1B-9C39-6D6F8A3C" + suffix)
    }
    private static var service: CBUUID { uuid("0000") }
    private static var commandID: CBUUID { uuid("0001") }
    private static var replyID: CBUUID { uuid("0002") }
    private static var statusID: CBUUID { uuid("0003") }
    private static var netID: CBUUID { uuid("0005") }

    override init() {
        super.init()
    }

    func find() {
        guard board == nil else { return }
        wantedScan = true
        usedConnectedLookup = false
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)
        } else {
            scanIfReady()
        }
    }

    private static func isSupportedBoardName(_ name: String?) -> Bool {
        guard let name, !name.isEmpty else { return false }
        return name.hasPrefix("CardputerAdv")
            || name.hasPrefix("MuseGadget")
            || name.hasPrefix("StackChan")
            || name.hasPrefix("AgentFlick")
    }

    private func scanIfReady() {
        guard wantedScan, board == nil else { return }
        guard central.state == .poweredOn else {
            label = "Bluetoothをオンにしてください"
            return
        }
        if !usedConnectedLookup {
            usedConnectedLookup = true
            let last = UserDefaults.standard.string(forKey: Self.lastBoardKey)
            let known = central.retrieveConnectedPeripherals(withServices: [Self.service])
            if let target = known.first(where: {
                $0.identifier.uuidString == last || Self.isSupportedBoardName($0.name)
            }) {
                connectBoard(target, labelName: target.name ?? "Adv HID")
                return
            }
        }
        label = "BLE HID デバイスを検索中"
        central.scanForPeripherals(withServices: [Self.service])
        scanTimer?.cancel()
        scanTimer = Task {
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled, board == nil else { return }
            central.stopScan()
            label = "HID デバイスが見つかりません。電源とファームを確認"
        }
    }

    func disconnect() {
        wantedScan = false
        central?.stopScan()
        scanTimer?.cancel()
        if let board { central.cancelPeripheralConnection(board) }
        reset("未接続")
    }

    private func reset(_ message: String) {
        finish(throwing: ProbeError(message))
        statusPoll?.cancel()
        board = nil; cmd = nil; reply = nil; status = nil; net = nil
        paired = false; hid = false; label = message
    }

    func send(_ body: String) async throws {
        guard paired, hid, let board, let cmd else { throw ProbeError("AdvをiPhoneのBluetooth入力として接続してください") }
        guard current == nil else { throw ProbeError("前の入力の応答を待っています") }
        let id = nextID
        nextID = nextID == UInt32.max ? 1 : nextID + 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled { continuation.resume(throwing: CancellationError()); return }
                current = (id, continuation)
                busy = true
                timeout = Task {
                    try? await Task.sleep(for: .milliseconds(Int(Self.allowance(for: body) * 1000)))
                    guard !Task.isCancelled, current?.0 == id else { return }
                    finish(throwing: ProbeError("Advから応答なし。入力の自動再送はしません"))
                }
                board.writeValue(ProbeLogic.command(id, body), for: cmd, type: .withResponse)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                if self?.current?.0 == id { self?.finish(throwing: CancellationError()) }
            }
        }
    }

    /// How long the board may take: it answers after the stroke or the typing is done (8 ms per report, 16 ms per character).
    static func allowance(for body: String) -> Double {
        let parts = body.split(separator: " ")
        switch parts.first {
        case "move", "flick":
            let longest = parts.dropFirst().prefix(2).compactMap { Int($0) }.map(abs).max() ?? 0
            return 5 + Double(longest) / 10 * 0.012
        case "type": return 5 + 0.1 * Double(body.count)
        default: return 5
        }
    }

    private func finish(throwing error: Error? = nil) {
        guard let (_, continuation) = current else { return }
        current = nil; busy = false; timeout?.cancel(); timeout = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }

    private func updateStatus(_ value: Data) {
        guard let json = (try? JSONSerialization.jsonObject(with: value)) as? [String: Any],
              let hidState = json["hid"] as? String else { return }
        if hid && hidState != "ok" {
            // A late acknowledgement must not resume a partly executed gesture after reconnection.
            finish(throwing: ProbeError("Bluetooth 入力が切れました"))
        }
        hid = hidState == "ok"
        if let kind = json["board"] as? String, !boardName.contains(kind) { boardName += " (\(kind))" }
        if paired { label = (hid ? "接続済み" : "接続済み。iPhone側でBluetoothマウスをペアリング") + " — " + boardName }
    }
}

extension AdvLink: @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn, board != nil { reset("Bluetoothが切断されました") }
        scanIfReady()
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        // scanForPeripherals already filters by our 128-bit AdvLink service UUID; accept CardputerAdv, Stack-Chan/MuseGadget, etc.
        guard wantedScan, board == nil, Self.isSupportedBoardName(name) || name.isEmpty else { return }
        connectBoard(peripheral, labelName: name.isEmpty ? "Adv HID" : name)
    }

    private func connectBoard(_ peripheral: CBPeripheral, labelName: String) {
        central.stopScan()
        scanTimer?.cancel()
        board = peripheral; peripheral.delegate = self
        label = "\(labelName) に接続中"
        boardName = labelName
        central.connect(peripheral)
        scanTimer = Task {
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, board === peripheral, !paired else { return }
            central.cancelPeripheralConnection(peripheral)
            reset("Advへの接続が時間切れ")
            usedConnectedLookup = false; scanIfReady()
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === board else { return }
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral === board { reset("Advに接続できませんでした"); usedConnectedLookup = false; scanIfReady() }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if peripheral === board { reset("Advとの接続が切れました"); usedConnectedLookup = false; scanIfReady() }
    }

    private func fail(_ peripheral: CBPeripheral, _ message: String) {
        central.cancelPeripheralConnection(peripheral)
        reset(message)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === board else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
            fail(peripheral, "Adv用サービスが見つかりません"); return
        }
        peripheral.discoverCharacteristics([Self.commandID, Self.replyID, Self.statusID, Self.netID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === board else { return }
        if error != nil { fail(peripheral, "Advの通信設定を読み取れません"); return }
        for item in service.characteristics ?? [] {
            switch item.uuid {
            case Self.commandID: cmd = item
            case Self.replyID: reply = item
            case Self.statusID: status = item
            case Self.netID: net = item
            default: break
            }
        }
        guard cmd != nil, let reply, let status, net != nil else {
            fail(peripheral, "このAdvのファームは対象外です"); return
        }
        peripheral.setNotifyValue(true, for: reply)
        peripheral.setNotifyValue(true, for: status)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === board else { return }
        if error != nil { fail(peripheral, "Advとのペアリングをやり直してください"); return }
        if reply?.isNotifying == true, status?.isNotifying == true, let net, !paired {
            // Reading the encrypted characteristic requests normal system pairing.
            peripheral.readValue(for: net)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === board else { return }
        if let error {
            if characteristic.uuid == Self.netID {
                fail(peripheral, "ペアリングできません: \(error.localizedDescription)")
            }
            return
        }
        guard let data = characteristic.value else { return }
        switch characteristic.uuid {
        case Self.netID:
            scanTimer?.cancel()
            UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: Self.lastBoardKey)
            paired = true
            label = (hid ? "接続済み" : "Bluetoothマウスを接続してください") + " — " + boardName
            if let status { peripheral.readValue(for: status) }
            statusPoll?.cancel()
            statusPoll = Task {
                while !Task.isCancelled, paired {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, let status else { return }
                    board?.readValue(for: status)
                }
            }
        case Self.statusID:
            updateStatus(data)
        case Self.replyID:
            guard let text = String(data: data, encoding: .utf8) else { return }
            guard let parsed = ProbeLogic.parse(text) else {
                if let message = BoardLine.message(from: text) { onBoard?(message) }
                return
            }
            switch parsed {
            case .accepted(let id) where current?.0 == id: finish()
            case .rejected(let id, let why) where current?.0 == id: finish(throwing: ProbeError(why))
            default: break
            }
        default: break
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if peripheral === board, characteristic.uuid == Self.commandID, let error { finish(throwing: error) }
    }
}

extension AdvLink: PilotHands {}
