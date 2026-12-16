import CoreBluetooth
import Foundation

struct RGBError: Error, CustomStringConvertible {
    let description: String
    /// True when simply trying again may work (macOS had not reported Bluetooth status yet).
    let retryable: Bool
    init(_ message: String, retryable: Bool = false) {
        description = message
        self.retryable = retryable
    }
}

/// Reply to one vendor request. `status` 0x02 means success.
struct Response {
    let status: UInt8
    let payload: [UInt8]
    var ok: Bool { status == 0x02 }
}

func hex(_ bytes: some Sequence<UInt8>) -> String {
    bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
}

/// Talks to a Razer keyboard over its Bluetooth LE vendor service.
///
/// Framing (shared by Razer's BLE mice and keyboards):
///   request  = [req, payloadLen, 0, 0, class, command, arg, arg] then the payload in <=20 byte writes
///   reply    = [req, payloadLen, 0, 0, 0, 0, 0, status] then the payload in following notifications
///
/// Status 0x02 is success, 0x01 busy (the previous request was still being handled), 0x03 a bad
/// payload, 0x05 unsupported, 0x07 bad arguments.
final class RazerBLE: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    static let service = CBUUID(string: "52401523-F97C-7F90-0E7F-6C6F4E36DB1C")
    static let writeUUID = CBUUID(string: "52401524-F97C-7F90-0E7F-6C6F4E36DB1C")
    static let notifyUUID = CBUUID(string: "52401525-F97C-7F90-0E7F-6C6F4E36DB1C")

    /// Receives one line per frame sent or received, when set.
    var trace: ((String) -> Void)?
    private(set) var deviceName = "keyboard"

    private let queue = DispatchQueue(label: "rzerrgb.ble")
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?

    /// Everyone waiting on the connection attempt in progress.
    private var connectWaiters: [CheckedContinuation<Void, Error>] = []
    private var connectTimeout: DispatchWorkItem?

    private var requestCont: CheckedContinuation<Response, Error>?
    private var requestTimeout: DispatchWorkItem?
    private var pendingWrites: [Data] = []
    /// False while a burst is going out: its writes are not acknowledged one by one, which is several times faster.
    private var acknowledgedWrites = true
    private var requestID: UInt8 = 0
    private var nextRequestID: UInt8 = 0x40
    private var expectedLength: Int?
    private var replyStatus: UInt8 = 0
    private var replyBuffer: [UInt8] = []
    private var backlog: [() -> Void] = []

    /// A burst in flight: several small requests written back to back, answered in any order.
    private var burstCont: CheckedContinuation<[UInt8], Error>?
    private var burstIDs: [UInt8] = []
    private var burstStatus: [UInt8: UInt8] = [:]
    private var busy: Bool { requestCont != nil || burstCont != nil }

    var isConnected: Bool { queue.sync { writeChar != nil && peripheral?.state == .connected } }

    /// Counts the times a link to the keyboard was set up. A change means the keyboard may have slept
    /// or restarted in between, and forgotten anything it only held in working memory.
    var session: Int { queue.sync { sessions } }
    private var sessions = 0

    // MARK: Connect

    /// Attaches to the keyboard. macOS sometimes takes several seconds to report Bluetooth
    /// status to a freshly installed app, so a timed-out attempt is retried with a new session.
    func connect(attempts: Int = 3, timeout: TimeInterval = 4) async throws {
        var failure: Error = RGBError("Could not reach the keyboard.")
        for _ in 0..<max(attempts, 1) {
            do {
                try await connectOnce(timeout: timeout)
                return
            } catch let error as RGBError where error.retryable {
                failure = error
            }
        }
        throw failure
    }

    private func connectOnce(timeout: TimeInterval) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                if self.writeChar != nil, self.peripheral?.state == .connected {
                    cont.resume()
                    return
                }
                self.connectWaiters.append(cont)
                guard self.connectWaiters.count == 1 else { return }   // an attempt is already under way
                let item = DispatchWorkItem { [weak self] in
                    self?.finishConnect(RGBError("Could not reach the keyboard. Check it is on and connected over Bluetooth, and that KeyGlow RGB is allowed to use Bluetooth.", retryable: true))
                }
                self.connectTimeout = item
                self.queue.asyncAfter(deadline: .now() + timeout, execute: item)
                if let central = self.central {
                    self.centralManagerDidUpdateState(central)
                } else {
                    self.central = CBCentralManager(delegate: self, queue: self.queue)
                }
            }
        }
    }

    /// Releases the keyboard when nothing is in flight. macOS delivers the keyboard's replies to
    /// only one process per app, so the menu bar panel lets go while idle and the `rgb` command can work.
    func disconnect() {
        queue.async {
            guard !self.busy, self.backlog.isEmpty, self.connectWaiters.isEmpty else { return }
            self.reset()
        }
    }

    /// Drops the Bluetooth session so the next attempt starts clean.
    private func reset() {
        if let peripheral, let central, peripheral.state != .disconnected { central.cancelPeripheralConnection(peripheral) }
        central?.delegate = nil
        central = nil
        peripheral = nil
        writeChar = nil
        notifyChar = nil
        candidates = []
    }

    private func finishConnect(_ error: Error?) {
        connectTimeout?.cancel()
        connectTimeout = nil
        let waiters = connectWaiters
        connectWaiters = []
        guard !waiters.isEmpty else { return }
        if error != nil { reset() }
        for cont in waiters {
            if let error { cont.resume(throwing: error) } else { cont.resume() }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            guard !connectWaiters.isEmpty else { return }
            let probe = [Self.service, CBUUID(string: "1812"), CBUUID(string: "180F"), CBUUID(string: "180A")]
            var seen = Set<UUID>()
            let found = central.retrieveConnectedPeripherals(withServices: probe).filter { seen.insert($0.identifier).inserted }
            // Prefer anything that looks like the Razer board; fall back to trying each device.
            let ranked = found.sorted { lhs, _ in
                let name = (lhs.name ?? "").lowercased()
                return name.contains("rec") || name.contains("razer")
            }
            guard let target = ranked.first else {
                finishConnect(RGBError("The keyboard is asleep or switched off. Press a key to wake it."))
                return
            }
            candidates = Array(ranked.dropFirst())
            attach(target)
        case .unauthorized:
            finishConnect(RGBError("Bluetooth permission was denied. Allow KeyGlow RGB under System Settings > Privacy & Security > Bluetooth."))
        case .poweredOff:
            finishConnect(RGBError("Bluetooth is turned off."))
        case .unsupported:
            finishConnect(RGBError("This Mac does not support Bluetooth LE."))
        default:
            break
        }
    }

    private var candidates: [CBPeripheral] = []

    private func attach(_ target: CBPeripheral) {
        peripheral = target
        target.delegate = self
        deviceName = target.name ?? "keyboard"
        central?.connect(target, options: nil)
    }

    private func tryNextCandidate(orFail message: String) {
        if let next = candidates.first {
            candidates.removeFirst()
            attach(next)
        } else {
            finishConnect(RGBError(message))
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        tryNextCandidate(orFail: "Could not attach to the keyboard: \(error?.localizedDescription ?? "unknown error")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        writeChar = nil
        notifyChar = nil
        finishRequest(.failure(RGBError("The keyboard disconnected.")))
        finishBurst(RGBError("The keyboard disconnected."))
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
            tryNextCandidate(orFail: "\(deviceName) does not expose Razer's lighting service over Bluetooth.")
            return
        }
        peripheral.discoverCharacteristics([Self.writeUUID, Self.notifyUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let chars = service.characteristics ?? []
        guard let write = chars.first(where: { $0.uuid == Self.writeUUID }),
              let notify = chars.first(where: { $0.uuid == Self.notifyUUID }) else {
            finishConnect(RGBError("The keyboard's lighting service is missing its control channels."))
            return
        }
        writeChar = write
        notifyChar = notify
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            finishConnect(RGBError("Could not subscribe to keyboard replies: \(error.localizedDescription)"))
        } else {
            sessions += 1
            finishConnect(nil)
        }
    }

    // MARK: Requests

    /// Sends one request and waits for its reply. `key` is [class, command, arg, arg].
    /// Requests from different callers queue up and go out one at a time.
    func request(_ key: [UInt8], payload: [UInt8] = [], timeout: TimeInterval = 2.5) async throws -> Response {
        precondition(key.count == 4)
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Response, Error>) in
            queue.async {
                let start = { self.begin(key: key, payload: payload, timeout: timeout, cont: cont) }
                if !self.busy { start() } else { self.backlog.append(start) }
            }
        }
    }

    /// The header, then the payload in pieces of at most 20 bytes; the keyboard takes no more per write.
    private static func writes(id: UInt8, key: [UInt8], payload: [UInt8]) -> [Data] {
        var frames = [Data([id, UInt8(payload.count), 0, 0] + key)]
        var offset = 0
        while offset < payload.count {
            let end = min(offset + 20, payload.count)
            frames.append(Data(payload[offset..<end]))
            offset = end
        }
        return frames
    }

    /// Sends several requests back to back, without waiting for each answer, then waits for all the
    /// answers. Much faster than one at a time, which is what makes animation possible on this link.
    /// Returns one status per request, in order (0 where no answer came in time). Only for requests
    /// whose replies carry no payload, such as lighting frames.
    func burst(_ requests: [(key: [UInt8], payload: [UInt8])], timeout: TimeInterval = 1.0) async throws -> [UInt8] {
        guard !requests.isEmpty else { return [] }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[UInt8], Error>) in
            queue.async {
                let start = { self.beginBurst(requests, timeout: timeout, cont: cont) }
                if !self.busy { start() } else { self.backlog.append(start) }
            }
        }
    }

    private func beginBurst(_ requests: [(key: [UInt8], payload: [UInt8])], timeout: TimeInterval, cont: CheckedContinuation<[UInt8], Error>) {
        guard let peripheral, writeChar != nil, peripheral.state == .connected else {
            cont.resume(throwing: RGBError("Not connected to the keyboard."))
            startNextRequest()
            return
        }
        burstCont = cont
        burstIDs = []
        burstStatus = [:]
        pendingWrites = []
        for request in requests {
            nextRequestID = nextRequestID >= 0xEF ? 0x40 : nextRequestID + 1
            burstIDs.append(nextRequestID)
            pendingWrites += Self.writes(id: nextRequestID, key: request.key, payload: request.payload)
        }
        acknowledgedWrites = false
        let item = DispatchWorkItem { [weak self] in self?.finishBurst(nil) }
        requestTimeout = item
        queue.asyncAfter(deadline: .now() + timeout, execute: item)
        writeNext()
    }

    private func finishBurst(_ error: Error?) {
        requestTimeout?.cancel()
        requestTimeout = nil
        pendingWrites = []
        guard let cont = burstCont else { return }
        burstCont = nil
        if let error { cont.resume(throwing: error) } else { cont.resume(returning: burstIDs.map { burstStatus[$0] ?? 0 }) }
        startNextRequest()
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if !acknowledgedWrites { writeNext() }
    }

    private func begin(key: [UInt8], payload: [UInt8], timeout: TimeInterval, cont: CheckedContinuation<Response, Error>) {
        guard let peripheral, writeChar != nil, peripheral.state == .connected else {
            cont.resume(throwing: RGBError("Not connected to the keyboard."))
            startNextRequest()
            return
        }
        nextRequestID = nextRequestID >= 0xEF ? 0x40 : nextRequestID + 1
        requestID = nextRequestID
        expectedLength = nil
        replyBuffer = []
        requestCont = cont

        pendingWrites = Self.writes(id: requestID, key: key, payload: payload)
        acknowledgedWrites = true

        let item = DispatchWorkItem { [weak self] in
            self?.finishRequest(.failure(RGBError("The keyboard did not answer (key \(hex(key))).")))
        }
        requestTimeout = item
        queue.asyncAfter(deadline: .now() + timeout, execute: item)
        writeNext()
    }

    private func startNextRequest() {
        guard !busy, !backlog.isEmpty else { return }
        backlog.removeFirst()()
    }

    private func writeNext() {
        guard let peripheral, let writeChar else { return }
        while !pendingWrites.isEmpty {
            let frame = pendingWrites.removeFirst()
            trace?("  tx \(hex(frame))")
            if acknowledgedWrites {
                peripheral.writeValue(frame, for: writeChar, type: .withResponse)
                return
            }
            // macOS queues only so many unacknowledged writes; it calls back when there is room again.
            guard peripheral.canSendWriteWithoutResponse else {
                pendingWrites.insert(frame, at: 0)
                return
            }
            peripheral.writeValue(frame, for: writeChar, type: .withoutResponse)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            finishRequest(.failure(RGBError("Write to the keyboard failed: \(error.localizedDescription)")))
            return
        }
        writeNext()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.notifyUUID, let data = characteristic.value else { return }
        let bytes = [UInt8](data)
        trace?("  rx \(hex(bytes))")
        if burstCont != nil {
            guard bytes.count >= 8, burstIDs.contains(bytes[0]), bytes[7] != 0 else { return }
            burstStatus[bytes[0]] = bytes[7]
            if burstStatus.count == burstIDs.count { finishBurst(nil) }
            return
        }
        guard requestCont != nil else { return }

        if let expected = expectedLength {
            replyBuffer.append(contentsOf: bytes)
            if replyBuffer.count >= expected { completeReply() }
            return
        }
        // Reply header: our request id, zero padding, then a non-zero status byte.
        guard bytes.count >= 8, bytes[0] == requestID, bytes[2...6].allSatisfy({ $0 == 0 }), bytes[7] != 0 else { return }
        replyStatus = bytes[7]
        expectedLength = Int(bytes[1])
        replyBuffer = Array(bytes.dropFirst(8))
        if replyStatus != 0x02 || replyBuffer.count >= Int(bytes[1]) { completeReply() }
    }

    private func completeReply() {
        let length = replyStatus == 0x02 ? (expectedLength ?? 0) : 0
        finishRequest(.success(Response(status: replyStatus, payload: Array(replyBuffer.prefix(length)))))
    }

    private func finishRequest(_ result: Result<Response, Error>) {
        requestTimeout?.cancel()
        requestTimeout = nil
        pendingWrites = []
        expectedLength = nil
        guard let cont = requestCont else { return }
        requestCont = nil
        cont.resume(with: result)
        startNextRequest()
    }
}
