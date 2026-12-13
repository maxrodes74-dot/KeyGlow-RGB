import Foundation
import IOKit.hid

/// Reports which key was pressed on the keyboard, so effects can react to typing.
///
/// macOS only allows this with the user's Input Monitoring permission. It listens to the
/// Razer or Keychron keyboard alone, passes on the key's position, and keeps no record of what was typed.
@MainActor
final class KeyPressMonitor {
    /// Called with a `KeyMap` key id each time a key goes down.
    var onPress: ((String) -> Void)?

    private var manager: IOHIDManager?
    private var lastPress: (id: String, time: TimeInterval)?

    static var hasAccess: Bool { IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) == kIOHIDAccessTypeGranted }

    /// Starts listening. Returns false when macOS has not (yet) allowed it; the first call makes macOS ask.
    func start() -> Bool {
        if manager != nil { return true }
        guard Self.hasAccess || IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) else { return false }

        let created = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let keyboards: [[String: Any]] = [0x1532, 0x068E, KeychronHID.vendorID].map { vendor in   // Razer over USB and over Bluetooth, Keychron
            [kIOHIDVendorIDKey: vendor, kIOHIDDeviceUsagePageKey: 0x01, kIOHIDDeviceUsageKey: 0x06]
        }
        IOHIDManagerSetDeviceMatchingMultiple(created, keyboards as CFArray)
        IOHIDManagerRegisterInputValueCallback(created, { context, _, _, value in
            let element = IOHIDValueGetElement(value)
            guard let context, IOHIDElementGetUsagePage(element) == 0x07, IOHIDValueGetIntegerValue(value) != 0 else { return }
            let usage = Int(IOHIDElementGetUsage(element))
            let monitor = Unmanaged<KeyPressMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.keyDown(usage: usage) }   // delivered on the main run loop
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerScheduleWithRunLoop(created, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        guard IOHIDManagerOpen(created, IOOptionBits(kIOHIDOptionsTypeNone)) == kIOReturnSuccess else {
            IOHIDManagerUnscheduleFromRunLoop(created, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
            return false
        }
        manager = created
        return true
    }

    func stop() {
        guard let manager else { return }
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        self.manager = nil
    }

    private func keyDown(usage: Int) {
        guard let id = KeyMap.layout.keyID(forUsage: usage) else { return }
        // The keyboard can report one press on two of its interfaces; count it once.
        let now = ProcessInfo.processInfo.systemUptime
        if let lastPress, lastPress.id == id, now - lastPress.time < 0.03 { return }
        lastPress = (id, now)
        onPress?(id)
    }
}
