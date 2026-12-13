import Foundation
import IOKit.hid

/// Talks to a Keychron keyboard that runs Keychron's own firmware (the Ultra 8K series), over its
/// cable or its 2.4 GHz receiver.
///
/// Both present a vendor HID collection (usage page 0xFF60, usage 0x61) that carries 32-byte reports.
/// The keyboard answers each request by sending the same report back with the result filled in.
/// Over Bluetooth the keyboard has no such collection: it types, but cannot be controlled.
///
/// Only lighting and sleep-timer requests are let through. The same channel also carries key
/// remapping, macro, factory-reset and firmware-update commands, which this app has no business sending.
final class KeychronHID: @unchecked Sendable {
    static let vendorID = 0x3434
    /// The models whose lights this app knows (the Ultra 8K series, see `KeychronModel`), and the receiver they share.
    static let supportedProducts: Set<Int> = Set(KeychronModel.byProductID.keys).union([KeychronModel.receiverID])
    static let reportLength = 32
    /// Over the cable the keyboard queues sixteen requests; more sent without waiting would be dropped.
    static let cableBurst = 12
    /// The 2.4 GHz receiver passes on two at a time (600 of 600 answered); three sent together always lose one.
    static var receiverBurst: Int { max(1, min(UserDefaults.standard.object(forKey: "keychronReceiverBurst") as? Int ?? 2, 12)) }
    /// True when the open connection is the 2.4 GHz receiver rather than the cable.
    var isReceiver: Bool { queue.sync { productName.contains("Link") } }

    private let queue = DispatchQueue(label: "rzerrgb.keychron")
    private let inboxQueue = DispatchQueue(label: "rzerrgb.keychron.inbox")
    private let inboxLock = NSLock()
    private let arrived = DispatchSemaphore(value: 0)
    private var inbox: [[UInt8]] = []

    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var buffer: UnsafeMutablePointer<UInt8>?
    private var productName = "Keychron keyboard"
    private var foundProduct: Int?
    /// The USB product id of the control interface `isPresent` last found.
    var productID: Int? { queue.sync { foundProduct } }
    /// Counts connections, so a caller can tell the keyboard was unplugged and plugged back in.
    private var opened = 0
    /// Running totals since launch, for `rgb status`: requests sent, seconds spent waiting on them, and requests repeated.
    private var counted = (requests: 0, seconds: 0.0, repeated: 0)
    var counters: (requests: Int, seconds: Double, repeated: Int) { queue.sync { counted } }

    /// True when a Keychron control interface (cable or receiver) is plugged in right now.
    var isPresent: Bool {
        queue.sync {
            guard let (_, found) = scan() else {
                close()
                foundProduct = nil
                return false
            }
            if let device, Self.registryID(device) != Self.registryID(found) { close() }
            foundProduct = IOHIDDeviceGetProperty(found, kIOHIDProductIDKey as CFString) as? Int
            return true
        }
    }

    /// True when a Keychron keyboard is paired over Bluetooth, where it cannot be controlled.
    static var isOnBluetooth: Bool {
        let scanner = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let match: [String: Any] = [kIOHIDVendorIDKey: vendorID, kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x06]
        IOHIDManagerSetDeviceMatching(scanner, match as CFDictionary)
        let devices = (IOHIDManagerCopyDevices(scanner) as? Set<IOHIDDevice>) ?? []
        return devices.contains { (IOHIDDeviceGetProperty($0, kIOHIDTransportKey as CFString) as? String ?? "").hasPrefix("Bluetooth") }
    }

    var deviceName: String { queue.sync { productName } }
    /// Changes each time the keyboard is opened afresh.
    var session: Int { queue.sync { opened } }

    /// Sends requests back to back and returns the keyboard's answers in the same order.
    func exchange(_ requests: [[UInt8]]) async throws -> [[UInt8]] {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[[UInt8]], Error>) in
            queue.async { cont.resume(with: Result { try self.exchangeNow(requests) }) }
        }
    }

    func request(_ bytes: [UInt8]) async throws -> [UInt8] {
        try await exchange([bytes])[0]
    }

    /// The same, but blocking. Only for app shutdown, when there is no time left to await.
    func exchangeBlocking(_ requests: [[UInt8]]) throws -> [[UInt8]] {
        try queue.sync { try exchangeNow(requests) }
    }

    // MARK: Device

    /// Every plugged-in Keychron control interface, whatever the model.
    private static func controlInterfaces() -> (IOHIDManager, [IOHIDDevice]) {
        let scanner = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // Matched as one of the device's collections, not only its first: the receiver carries several.
        let match: [String: Any] = [kIOHIDVendorIDKey: vendorID, kIOHIDDeviceUsagePageKey: 0xFF60, kIOHIDDeviceUsageKey: 0x61]
        IOHIDManagerSetDeviceMatching(scanner, match as CFDictionary)
        return (scanner, Array((IOHIDManagerCopyDevices(scanner) as? Set<IOHIDDevice>) ?? []))
    }

    /// Keychron keyboards outside the Ultra 8K series answer on the same channel but run other firmware; they are left alone.
    /// (`defaults write local.rzerrgb keychronAnyModel -bool true` treats any of them as a Q1 Ultra 8K, for trying one out.)
    private static func isSupported(_ device: IOHIDDevice) -> Bool {
        UserDefaults.standard.bool(forKey: "keychronAnyModel")
            || supportedProducts.contains(IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0)
    }

    /// The name of a plugged-in Keychron whose lights this app does not know, when no supported one is there.
    static var unsupportedModel: String? {
        let (_, devices) = controlInterfaces()
        guard !devices.contains(where: isSupported), let other = devices.first else { return nil }
        return IOHIDDeviceGetProperty(other, kIOHIDProductKey as CFString) as? String ?? "Keychron keyboard"
    }

    private func scan() -> (IOHIDManager, IOHIDDevice)? {
        let (scanner, devices) = Self.controlInterfaces()
        return devices.first(where: Self.isSupported).map { (scanner, $0) }
    }

    private static func registryID(_ device: IOHIDDevice) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &id)
        return id
    }

    private func open() throws -> IOHIDDevice {
        if let device { return device }
        guard let (owner, found) = scan() else { throw RGBError("The Keychron keyboard is not connected by its cable or 2.4 GHz receiver.") }
        let status = IOHIDDeviceOpen(found, IOOptionBits(kIOHIDOptionsTypeNone))
        guard status == kIOReturnSuccess else {
            throw RGBError("Could not open the Keychron keyboard (error \(String(format: "0x%08x", status))).")
        }
        let space = UnsafeMutablePointer<UInt8>.allocate(capacity: 64)
        IOHIDDeviceRegisterInputReportCallback(found, space, 64, { context, _, _, _, _, report, length in
            guard let context else { return }
            let link = Unmanaged<KeychronHID>.fromOpaque(context).takeUnretainedValue()
            link.received(Array(UnsafeBufferPointer(start: report, count: length)))
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceSetDispatchQueue(found, inboxQueue)
        IOHIDDeviceSetCancelHandler(found) {
            IOHIDDeviceClose(found, IOOptionBits(kIOHIDOptionsTypeNone))
            space.deallocate()
            _ = owner   // the manager outlives the device it handed out
        }
        IOHIDDeviceActivate(found)
        productName = IOHIDDeviceGetProperty(found, kIOHIDProductKey as CFString) as? String ?? "Keychron keyboard"
        manager = owner
        device = found
        buffer = space
        opened += 1
        return found
    }

    private func close() {
        if let device { IOHIDDeviceCancel(device) }   // its cancel handler closes it and frees the buffer
        device = nil
        manager = nil
        buffer = nil
    }

    private func received(_ report: [UInt8]) {
        inboxLock.lock()
        inbox.append(report)
        inboxLock.unlock()
        arrived.signal()
    }

    private func nextReply(within seconds: Double) -> [UInt8]? {
        guard arrived.wait(timeout: .now() + seconds) == .success else { return nil }
        inboxLock.lock()
        defer { inboxLock.unlock() }
        return inbox.isEmpty ? nil : inbox.removeFirst()
    }

    // MARK: Exchange

    /// Lighting values, the lighting extension and the sleep timers; nothing else.
    private static func isAllowed(_ bytes: [UInt8]) -> Bool {
        guard !bytes.isEmpty else { return false }
        let request = bytes + [0]
        switch request[0] {
        case 0x01, 0xA0, 0xA1, 0xA2: return true                    // protocol and firmware versions, feature list
        case 0x07, 0x08, 0x09: return request[1] == 0x03            // lighting values: set, get, store
        case 0xA7: return [0x01, 0x0B, 0x0C].contains(request[1])   // version, read and set the sleep timers
        case 0xA8: return (0x01...0x0F).contains(request[1])        // key-by-key colors and regions
        default: return false
        }
    }

    private func exchangeNow(_ requests: [[UInt8]]) throws -> [[UInt8]] {
        for request in requests {
            guard request.count <= Self.reportLength, Self.isAllowed(request) else {
                throw RGBError("Refusing to send the Keychron keyboard a command this app does not use (\(hex(Array(request.prefix(2))))).")
            }
        }
        let device = try open()
        let limit = productName.contains("Link") ? Self.receiverBurst : Self.cableBurst
        let began = ProcessInfo.processInfo.systemUptime
        defer {
            counted.requests += requests.count
            counted.seconds += ProcessInfo.processInfo.systemUptime - began
        }
        var replies: [[UInt8]] = []
        var start = 0
        while start < requests.count {
            let batch = Array(requests[start..<min(start + limit, requests.count)])
            start += batch.count
            var answers = try attempt(batch, on: device)
            if answers.contains(where: { $0 == nil }) {
                // Something got lost on the way. Every request this app sends can safely be repeated,
                // so send this lot again one at a time.
                counted.repeated += batch.count
                for (index, request) in batch.enumerated() {
                    answers[index] = try attempt([request], on: device)[0] ?? attempt([request], on: device)[0]
                }
            }
            for (request, answer) in zip(batch, answers) {
                guard let answer else {
                    close()
                    throw RGBError("The Keychron keyboard did not answer (command \(hex(Array(request.prefix(2))))).")
                }
                guard answer[0] != 0xFF else {
                    throw RGBError("The Keychron keyboard does not know command \(hex(Array(request.prefix(2)))).")
                }
                replies.append(answer)
            }
        }
        return replies
    }

    /// Sends requests back to back and collects one answer for each, nil where none came.
    private func attempt(_ batch: [[UInt8]], on device: IOHIDDevice) throws -> [[UInt8]?] {
        // Anything still waiting is an answer to someone else's request.
        inboxLock.lock()
        inbox.removeAll()
        inboxLock.unlock()
        while arrived.wait(timeout: .now()) == .success {}

        for request in batch {
            let report = request + [UInt8](repeating: 0, count: Self.reportLength - request.count)
            guard IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, report, Self.reportLength) == kIOReturnSuccess else {
                close()
                throw RGBError("Lost the connection to the Keychron keyboard.")
            }
        }
        var answers: [[UInt8]?] = []
        let deadline = ProcessInfo.processInfo.systemUptime + 0.25
        for request in batch {
            var answer: [UInt8]?
            while answer == nil, ProcessInfo.processInfo.systemUptime < deadline {
                guard let reply = nextReply(within: max(0.005, deadline - ProcessInfo.processInfo.systemUptime)) else { break }
                // The answer repeats the command; 0xFF in its place means the keyboard does not know it.
                if reply.count >= 2, reply[0] == request[0] || reply[0] == 0xFF, request.count < 2 || reply[1] == request[1] { answer = reply }
            }
            answers.append(answer)
        }
        return answers
    }
}
