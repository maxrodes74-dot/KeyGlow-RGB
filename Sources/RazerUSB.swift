import Foundation
import IOKit.hid

/// Talks to a Razer keyboard over its USB cable, using the 90-byte feature report on the
/// keyboard's vendor control interface.
///
///   report = [status, 0x1F, 0, 0, 0, size, class, command, 80 argument bytes, checksum, 0]
///   The reply has the same shape; status 0x02 means success and the data sits in the argument bytes.
final class RazerUSB: @unchecked Sendable {
    private static let razerVendorID = 0x1532
    private static let reportLength = 90
    private static let transactionID: UInt8 = 0x1F

    private let queue = DispatchQueue(label: "rzerrgb.usb")
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var productName = "keyboard"

    /// True when a Razer keyboard's control interface is plugged in right now.
    var isPresent: Bool {
        queue.sync {
            guard let (_, found) = scan() else {
                close()
                return false
            }
            // A different device than the one held open means it was unplugged and plugged back in.
            if let device, Self.registryID(device) != Self.registryID(found) { close() }
            return true
        }
    }

    var deviceName: String { queue.sync { productName } }

    /// Sends one request and returns the reply's data bytes. `size` is the data-size field;
    /// it defaults to the number of arguments.
    func request(_ commandClass: UInt8, _ command: UInt8, _ arguments: [UInt8] = [], size: UInt8? = nil) async throws -> [UInt8] {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<[UInt8], Error>) in
            queue.async {
                cont.resume(with: Result { try self.exchange(commandClass, command, arguments, size: size ?? UInt8(min(arguments.count, 80))) })
            }
        }
    }

    /// The same exchange, but blocking. Only for app shutdown, when there is no time left to await.
    func requestNow(_ commandClass: UInt8, _ command: UInt8, _ arguments: [UInt8] = [], size: UInt8? = nil) throws -> [UInt8] {
        try queue.sync { try exchange(commandClass, command, arguments, size: size ?? UInt8(min(arguments.count, 80))) }
    }

    // MARK: Device

    /// A fresh scan each time, so unplugging and replugging is noticed. The scan uses its own
    /// short-lived manager and never touches the connection that is already open.
    private func scan() -> (IOHIDManager, IOHIDDevice)? {
        let scanner = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        // The control interface presents as a consumer-control device with a 90-byte feature report.
        let match: [String: Any] = [kIOHIDVendorIDKey: Self.razerVendorID, kIOHIDPrimaryUsagePageKey: 0x0C, kIOHIDPrimaryUsageKey: 1]
        IOHIDManagerSetDeviceMatching(scanner, match as CFDictionary)
        let found = (IOHIDManagerCopyDevices(scanner) as? Set<IOHIDDevice>)?.first { candidate in
            (IOHIDDeviceGetProperty(candidate, kIOHIDMaxFeatureReportSizeKey as CFString) as? Int ?? 0) >= Self.reportLength
        }
        return found.map { (scanner, $0) }
    }

    private static func registryID(_ device: IOHIDDevice) -> UInt64 {
        var id: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &id)
        return id
    }

    private func open() throws -> IOHIDDevice {
        if let device { return device }
        guard let (owner, found) = scan() else { throw RGBError("The keyboard is not connected by USB.") }
        let status = IOHIDDeviceOpen(found, IOOptionBits(kIOHIDOptionsTypeNone))
        guard status == kIOReturnSuccess else {
            throw RGBError("Could not open the keyboard over USB (error \(String(format: "0x%08x", status))).")
        }
        productName = IOHIDDeviceGetProperty(found, kIOHIDProductKey as CFString) as? String ?? "keyboard"
        manager = owner     // keeps the device alive for as long as it is open
        device = found
        return found
    }

    private func close() {
        if let device { IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone)) }
        device = nil
        manager = nil
    }

    // MARK: Exchange

    private func exchange(_ commandClass: UInt8, _ command: UInt8, _ arguments: [UInt8], size: UInt8) throws -> [UInt8] {
        let device = try open()
        var report = [UInt8](repeating: 0, count: Self.reportLength)
        report[1] = Self.transactionID
        report[5] = size
        report[6] = commandClass
        report[7] = command
        for (index, byte) in arguments.prefix(80).enumerated() { report[8 + index] = byte }
        report[88] = report[2..<88].reduce(0, ^)

        // Another program may be talking to the same interface; if the reply we read is not
        // ours, send the request again.
        for _ in 0..<3 {
            guard IOHIDDeviceSetReport(device, kIOHIDReportTypeFeature, 0, report, Self.reportLength) == kIOReturnSuccess else {
                close()
                throw RGBError("Lost the USB connection to the keyboard.")
            }
            var reply = [UInt8](repeating: 0, count: Self.reportLength)
            for _ in 0..<200 {
                usleep(1500)
                var length = Self.reportLength
                guard IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 0, &reply, &length) == kIOReturnSuccess else {
                    close()
                    throw RGBError("Lost the USB connection to the keyboard.")
                }
                if reply[0] != 0x00 && reply[0] != 0x01 { break }   // 0 = not started, 1 = busy
            }
            guard reply[1] == Self.transactionID, reply[6] == commandClass, reply[7] == command else { continue }
            switch reply[0] {
            case 0x02:
                return Array(reply[8..<(8 + min(Int(reply[5]), 80))])
            case 0x05:
                throw RGBError("The keyboard does not support this over USB (command \(String(format: "%02x:%02x", commandClass, command))).")
            default:
                throw RGBError("The keyboard refused the request (command \(String(format: "%02x:%02x", commandClass, command)), status \(String(format: "0x%02x", reply[0]))).")
            }
        }
        throw RGBError("Another program kept interrupting the USB conversation with the keyboard.")
    }
}
