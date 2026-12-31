import Foundation
@preconcurrency import CoreBluetooth
import SmokeOSCore

@MainActor
final class ClockRadio: NSObject, @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    private let service = CBUUID(string: "bfa00100-88e4-46cb-bac1-2e122a734bc9")
    private let wire = CBUUID(string: "bfa00101-88e4-46cb-bac1-2e122a734bc9")
    private let secret: Data
    private let live: Bool
    private let ready: () -> Bool
    private let status: (String) -> Void
    private let transcript: (Data) async throws -> String
    private let answer: (String, String?, String?, @escaping @MainActor @Sendable (String) -> Void) async throws -> String
    private let display: (String) -> Void
    private var central: CBCentralManager!
    private var device: CBPeripheral?
    private var channel: CBCharacteristic?
    private var crypto: ClockCipher
    private var last = ContinuousClock.now
    private var heartbeat: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var writes = [Data]()
    private var active = false
    private var turn = ""
    private var wav = Data()
    private var draft: String?
    private var notices: [SmokeNotification] = []
    private var stopped = false

    init(secret: Data, live: Bool, ready: @escaping () -> Bool,
         status: @escaping (String) -> Void, transcript: @escaping (Data) async throws -> String,
         answer: @escaping (String, String?, String?, @escaping @MainActor @Sendable (String) -> Void) async throws -> String,
         display: @escaping (String) -> Void) {
        self.secret = secret
        crypto = ClockCipher(secret)
        self.live = live
        self.ready = ready
        self.status = status
        self.transcript = transcript
        self.answer = answer
        self.display = display
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !self.stopped else { return }
                self.pulse()
            }
        }
    }

    func stop() {
        stopped = true
        heartbeat?.cancel()
        central.stopScan()
        reset()
    }

    func notice(_ item: SmokeNotification) {
        notices.append(item)
        if notices.count > 32 { notices.removeFirst() }
    }

    func clear() {
        notices.removeAll()
        if active { send("C") }
    }

    private func reset() {
        work?.cancel()
        work = nil
        active = false
        turn = ""
        draft = nil
        wav.removeAll()
        writes.removeAll()
        channel = nil
        device?.delegate = nil
        if let device, central.state == .poweredOn { central.cancelPeripheralConnection(device) }
        device = nil
        crypto = ClockCipher(secret)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state != .poweredOn { reset(); status("Enable Bluetooth and allow smokeOS access.") }
        else { pulse() }
    }

    private func pulse() {
        guard !stopped, central.state == .poweredOn else { return }
        guard ready() else {
            central.stopScan()
            if device != nil { reset() }
            status("Waiting for on-device speech or Slack access.")
            return
        }
        if device != nil && last.duration(to: .now) > .seconds(channel == nil ? 25 : 8) { reset() }
        if device == nil {
            if !central.isScanning {
                status("Looking for the paired TC002…")
                central.scanForPeripherals(withServices: [service])
            }
        } else {
            send(live ? "P1" : "P0")
            if active && !notices.isEmpty {
                let item = notices.removeFirst()
                enqueue(Data(("N" + String(item.ts.prefix(31)) + " " + Redaction.scrub(item.text)).utf8.prefix(152)))
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard device == nil, !stopped, ready() else { return }
        central.stopScan()
        last = .now
        device = peripheral
        peripheral.delegate = self
        central.connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === device else { return }
        peripheral.discoverServices([service])
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if peripheral === device { reset() }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if peripheral === device { reset() }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard device === peripheral else { return }
        guard let s = peripheral.services?.first(where: { $0.uuid == service }) else { reset(); return }
        peripheral.discoverCharacteristics([wire], for: s)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard device === peripheral else { return }
        guard let c = s.characteristics?.first(where: { $0.uuid == wire }),
              peripheral.maximumWriteValueLength(for: .withoutResponse) >= 174 else {
            status("Clock service or required packet size unavailable.")
            reset()
            return
        }
        peripheral.setNotifyValue(true, for: c)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard peripheral === device, c.uuid == wire else { return }
        guard error == nil, c.isNotifying else { reset(); return }
        channel = c
        last = .now
        write(crypto.hello)
    }

    private func write(_ data: Data) {
        guard let channel, let device, writes.count < 64 else { reset(); return }
        writes.append(data)
        if writes.count == 1 { device.writeValue(data, for: channel, type: .withResponse) }
    }
    private func enqueue(_ data: Data) {
        if let packet = crypto.seal(data) { write(packet) }
    }
    private func send(_ text: String) { enqueue(Data(text.utf8)) }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard device === peripheral, c === channel else { return }
        guard error == nil, !writes.isEmpty else { reset(); return }
        writes.removeFirst()
        if let first = writes.first { peripheral.writeValue(first, for: c, type: .withResponse) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard device === peripheral, c === channel, let packet = c.value, error == nil else { return }
        if crypto.challenge(packet) { send(live ? "P1" : "P0"); return }
        guard let data = crypto.open(packet), let first = data.first else { return }
        last = .now
        let op = Character(UnicodeScalar(first))
        if op == "Y" || op == "Z" {
            active = op == "Y"
            if work == nil { status(active ? "Clock connected to this Mac" : "Mac on standby") }
            return
        }
        guard data.count >= 17, let id = String(data: data[1..<17], encoding: .ascii),
              id.allSatisfy({ $0.isHexDigit }) else { return }
        if op == "Q", live, work == nil {
            turn = id
            draft = nil
            finish(id, nil, data.count == 17 ? nil : String(decoding: data.dropFirst(17), as: UTF8.self))
        } else if op == "G", active, live, id == turn, let question = draft {
            draft = nil
            finish(id, question, nil)
        } else if (op == "D" || op == "d"), active, work == nil, data.count > 25 {
            let start = ClockCipher.value(data[17..<21]), total = ClockCipher.value(data[21..<25])
            guard (46...ClockAudio.maxBytes).contains(total) else { return }
            if id != turn {
                guard start == 0 else { return }
                turn = id
                wav.removeAll()
                draft = nil
            }
            guard draft == nil else { return }
            if start == wav.count && start + data.count - 25 <= total { wav.append(data.dropFirst(25)) }
            if op == "d" { enqueue(Data(("A"+id).utf8) + ClockCipher.number(wav.count)) }
            if wav.count == total {
                let clip = wav
                wav.removeAll()
                guard ClockAudio.valid(clip) else { send("E"+id); return }
                status("Transcribing on this Mac…")
                work = Task {
                    defer { if !Task.isCancelled { work = nil } }
                    do {
                        let words = try await transcript(clip).trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !Task.isCancelled, turn == id else { return }
                        guard active, ready(), (1...500).contains(words.count), words == Redaction.scrub(words)
                        else { send("E"+id); return }
                        if live { draft = words; send("S"+id) }
                        else { deliver("Demo. I heard " + words, id) }
                    } catch { if !Task.isCancelled { send("E"+id) } }
                }
            }
        }
    }

    private func finish(_ id: String, _ question: String?, _ root: String?) {
        work = Task {
            defer { if !Task.isCancelled { work = nil } }
            do {
                try Task.checkCancellation()
                guard ready() else { send("E"+id); return }
                let text = try await answer(id, question, root) { ts in
                    guard !Task.isCancelled, self.turn == id else { return }
                    self.send("R"+id+ts)
                }
                try Task.checkCancellation()
                deliver(text, id)
            } catch { if !Task.isCancelled { send("E"+id) } }
        }
    }

    private func deliver(_ text: String, _ id: String) {
        guard turn == id else { return }
        display(text)
        var panel = SmokePanel()
        panel.show(.reply, text)
        let bytes = Data(panel.text.utf8)
        if bytes.isEmpty { send("E"+id); return }
        for start in stride(from: 0, to: bytes.count, by: 128) {
            let end = min(start+128, bytes.count)
            let op = end == bytes.count ? "F" : "T"
            enqueue(Data((op+id).utf8) + ClockCipher.number(start) + bytes[start..<end])
        }
    }
}
