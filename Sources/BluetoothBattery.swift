import CoreBluetooth
import Foundation
import IOKit.hid

/// A keyboard's battery level, read from the standard Bluetooth Battery Service that every
/// Bluetooth LE device with a battery carries.
///
/// This is the only way a Keychron on its own firmware tells its level: the firmware hands it to
/// Bluetooth and nowhere else (Keychron/zmk, `app/src/battery.c`: `bt_bas_set_battery_level`).
/// Neither the cable nor the 2.4 GHz receiver carries it, and the keyboard's second vendor channel
/// (reports 0xB1/0xB2) is its firmware updater, not a status channel. So the level is known whenever
/// the keyboard has a Bluetooth link to this Mac, which includes sitting on its cable with its
/// switch on BT, and unknown on the receiver.
final class BluetoothBattery: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, @unchecked Sendable {
    private static let service = CBUUID(string: "180F")
    private static let levelUUID = CBUUID(string: "2A19")

    /// Called on the main queue whenever the level changes; nil when it is no longer known.
    var onChange: ((Int?) -> Void)?

    private let names: [String]
    private let vendorID: Int
    private let queue = DispatchQueue(label: "rzerrgb.battery")
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var level: Int?
    private var state = "not looked for yet"

    /// - Parameters:
    ///   - names: lowercase fragments of the Bluetooth names to accept, for example "keychron".
    ///   - vendorID: the same keyboards' USB vendor id, for the level macOS itself may hold.
    init(names: [String], vendorID: Int) {
        self.names = names
        self.vendorID = vendorID
    }

    /// The last level read, and one line on where it came from or why there is none.
    var report: (level: Int?, state: String) { queue.sync { (level, state) } }

    /// Looks for the keyboard, or reads its level again when it is already attached. Cheap, and safe to call often.
    func check() {
        queue.async {
            if let central = self.central {
                self.look(central)
            } else {
                // The first use asks macOS for Bluetooth permission.
                self.central = CBCentralManager(delegate: self, queue: self.queue)
            }
        }
    }

    /// Looks, gives the keyboard a moment to answer, and returns what came of it.
    func read() async -> (level: Int?, state: String) {
        check()
        for _ in 0..<12 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if report.level != nil { break }
        }
        return report
    }

    private func publish(_ value: Int?, _ note: String) {
        state = note
        guard value != level else { return }
        level = value
        let handler = onChange
        DispatchQueue.main.async { handler?(value) }
    }

    /// Without a level over the app's own link, whatever macOS shows in its Bluetooth menu.
    private func fallBack(_ note: String) {
        if let level = Self.systemLevel(vendorID: vendorID) {
            publish(level, "\(level)% as macOS reports it (\(note))")
        } else {
            publish(nil, note)
        }
    }

    private func look(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: break
        case .unauthorized: return fallBack("KeyGlow RGB is not allowed to use Bluetooth: System Settings > Privacy & Security > Bluetooth")
        case .poweredOff: return fallBack("Bluetooth is turned off")
        case .unsupported: return fallBack("this Mac has no Bluetooth LE")
        default: return   // still starting up; macOS calls back
        }
        if let peripheral, peripheral.state == .connected, let characteristic {
            peripheral.readValue(for: characteristic)
            return
        }
        if let peripheral, peripheral.state == .connecting { return }
        let found = central.retrieveConnectedPeripherals(withServices: [Self.service]).first { candidate in
            let name = (candidate.name ?? "").lowercased()
            return names.contains { name.contains($0) }
        }
        guard let found else {
            peripheral = nil
            characteristic = nil
            fallBack("the keyboard has no Bluetooth link to this Mac, and reports its battery only over Bluetooth")
            return
        }
        peripheral = found
        characteristic = nil
        found.delegate = self
        central.connect(found, options: nil)
    }

    private func lost(_ note: String) {
        peripheral = nil
        characteristic = nil
        fallBack(note)
    }

    // MARK: CoreBluetooth

    func centralManagerDidUpdateState(_ central: CBCentralManager) { look(central) }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        lost("could not attach to the keyboard over Bluetooth")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        lost("the keyboard's Bluetooth link went away")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.service }) else {
            return lost("the keyboard offers no battery service over Bluetooth")
        }
        peripheral.discoverCharacteristics([Self.levelUUID], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let found = service.characteristics?.first(where: { $0.uuid == Self.levelUUID }) else {
            return lost("the keyboard's battery service has no level")
        }
        characteristic = found
        peripheral.readValue(for: found)
        if found.properties.contains(.notify) { peripheral.setNotifyValue(true, for: found) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.levelUUID, let raw = characteristic.value?.first, raw <= 100 else { return }
        publish(Int(raw), "\(raw)% from \(peripheral.name ?? "the keyboard") over Bluetooth")
    }

    // MARK: What macOS knows

    /// The level macOS has read for a Bluetooth keyboard of this vendor, if it publishes one.
    private static func systemLevel(vendorID: Int) -> Int? {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        IOHIDManagerSetDeviceMatching(manager, [kIOHIDVendorIDKey: vendorID] as CFDictionary)
        for device in (IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? [] {
            guard (IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String ?? "").hasPrefix("Bluetooth") else { continue }
            let service = IOHIDDeviceGetService(device)
            // On the device itself, something it drives, or something it hangs from.
            for options in [kIORegistryIterateRecursively, kIORegistryIterateRecursively | kIORegistryIterateParents] {
                let found = IORegistryEntrySearchCFProperty(service, kIOServicePlane, "BatteryPercent" as CFString, kCFAllocatorDefault, IOOptionBits(options))
                if let value = found as? Int, (0...100).contains(value) { return value }
            }
        }
        return nil
    }
}
