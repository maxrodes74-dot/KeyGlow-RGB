import Foundation

/// What the app can do with the keyboard, whichever way it is connected.
@MainActor
protocol KeyboardControl: AnyObject {
    var name: String { get }
    /// "USB" or "Bluetooth".
    var transport: String { get }
    /// Actuation is only reachable over the cable; the keyboard does not expose it over Bluetooth.
    var supportsActuation: Bool { get }
    /// Seconds to rest between frames: while a key press is playing out, and while only the base is
    /// moving by itself (a breath, a drifting rainbow).
    var restWhileReacting: TimeInterval { get }
    var restWhileDrifting: TimeInterval { get }
    /// True when every key shows the same brightness and only its color is its own. A glow on dark
    /// keys is then drawn as a patch of keys that shrinks, because no key can be dimmer than the next.
    var sharesOneBrightness: Bool { get }

    /// Ten-byte effect body the keys are showing now.
    func effect() async throws -> [UInt8]
    /// Ten-byte effect body the keyboard will restore after sleep or a power cycle.
    func storedEffect() async throws -> [UInt8]
    /// Changes what the keys show right now, without touching the keyboard's memory.
    func setLiveEffect(_ effect: Effect) async throws
    /// Stores the effect in the keyboard's memory.
    func saveEffect(_ effect: Effect) async throws
    /// Shows a key-by-key picture: `KeyMap.rows` rows of `KeyMap.columns` colors. The keyboard keeps it only until it sleeps.
    func showFrame(_ rows: [[RGB]]) async throws
    /// Next frame of an animation that is already showing, where `previous` is what the keys show now.
    /// Returns what the keys show afterwards.
    func updateFrame(_ rows: [[RGB]], previous: [[RGB]]) async throws -> [[RGB]]
    /// 0...255
    func brightness() async throws -> UInt8
    func setBrightness(_ value: UInt8) async throws
    func batteryPercent() async throws -> Int?
    /// Seconds of inactivity before the keyboard sleeps on battery.
    func sleepTimeout() async throws -> Int
    func setSleepTimeout(_ seconds: Int) async throws
    /// Millimetres a key travels before it registers.
    func actuation() async throws -> Double
    /// Sets every key's actuation point; returns how many keys were updated. `progress` runs 0...1.
    func setActuation(_ millimetres: Double, progress: @escaping (Double) -> Void) async throws -> Int
    /// Stores the resting picture in the keyboard, for when the app is not drawing; with a
    /// `breathePeriod` it should breathe that slowly by itself. False when the keyboard cannot
    /// hold a picture, and the nearest built-in effect should be stored instead.
    func storePicture(_ rows: [[RGB]], breathePeriod: Double?) async throws -> Bool
    /// Waits between two frames of an animation.
    func rest(_ seconds: TimeInterval) async
}

extension KeyboardControl {
    var sharesOneBrightness: Bool { false }

    /// The Razer keeps a picture only until it sleeps.
    func storePicture(_ rows: [[RGB]], breathePeriod: Double?) async throws -> Bool { false }

    func rest(_ seconds: TimeInterval) async {
        try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1e9))
    }
}

/// Picks the keyboard to talk to: a Keychron on its cable or receiver, else the Razer on its cable
/// (it can do everything there), else the Razer over Bluetooth.
@MainActor
final class KeyboardConnection {
    let ble = RazerBLE()
    let keychron = KeychronHID()
    private let usb = RazerUSB()
    private lazy var wireless = BluetoothKeyboard(link: ble)
    private lazy var wired = WiredKeyboard(usb: usb)
    private(set) lazy var keychronKeyboard = KeychronKeyboard(link: keychron)

    /// True when no keyboard this app knows is plugged in or, as far as it can tell without asking, connected.
    var nothingAttached: Bool {
        !keychron.isPresent && !usb.isPresent && !KeychronHID.isOnBluetooth && KeychronHID.unsupportedModel == nil && !ble.isConnected
    }

    /// Set once a keyboard has answered, so a first launch with nothing plugged in can say so plainly.
    static let seenKey = "keyboardSeen"

    /// Also switches the key layout to the keyboard it finds.
    var current: KeyboardControl {
        if keychron.isPresent {
            // The cable says which model it is. The receiver does not: the model last seen on a cable is
            // assumed, and the keyboard's own count of lights corrects that before anything is drawn.
            if let id = keychron.productID, let model = KeychronModel.byProductID[id] {
                keychronKeyboard.use(model)
                KeychronModel.remembered = model
            } else if let model = KeychronModel.remembered {
                keychronKeyboard.use(model)
            }
            KeyMap.use(keychronKeyboard.model.layout)
            return keychronKeyboard
        }
        if usb.isPresent {
            KeyMap.use(.reclusa)
            return wired
        }
        if KeychronHID.isOnBluetooth {
            if !KeyMap.layout.isKeychron { KeyMap.use((KeychronModel.remembered ?? .q1Ultra).layout) }
            return UnreachableKeyboard.onBluetooth
        }
        if let model = KeychronHID.unsupportedModel {
            return UnreachableKeyboard.unsupported(model)
        }
        if UserDefaults.standard.bool(forKey: Self.seenKey), KeyMap.layout.isKeychron {
            // The keyboard this Mac last used is a Keychron and it is gone; a Razer is not what is missing.
            return UnreachableKeyboard.unplugged
        }
        KeyMap.use(.reclusa)
        return wireless
    }

    /// Puts the keyboard's saved built-in effect back on the keys, replacing an app-drawn picture.
    /// Blocking: used as the app quits, so the keys are not left on a frozen frame. `saved` is the
    /// effect the app last stored, used over Bluetooth to save asking the keyboard for it.
    func restoreSavedEffectNow(_ saved: Effect, rest: [[RGB]]) {
        if keychron.isPresent {
            keychronKeyboard.showNow(rest)   // its memory already holds the resting picture; just end on it
            return
        }
        if KeychronHID.isOnBluetooth { return }
        if usb.isPresent {
            guard let stored = try? usb.requestNow(0x0F, 0x82, [1, 0x05], size: 0x0C), stored.count >= 6, stored[2] != 0x08 else { return }
            _ = try? usb.requestNow(0x0F, 0x02, [0, 0x05] + Array(stored.dropFirst(2)))
            return
        }
        guard saved != .perKey, ble.isConnected else { return }   // never opens a link just to say goodbye
        let link = ble
        let zones = wireless.knownZones
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            for zone in zones { _ = try? await link.request([0x10, 0x03, 0x00, zone], payload: saved.payload, timeout: 0.8) }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1.5)
    }
}

// MARK: - Bluetooth (vendor GATT service; lighting is class 0x10, power is class 0x05)
//
// Key-by-key colors are much like the cable's: 10 04 [live, zone] with
// [0, row, 0, first column, last column] + one RGB triplet per cell, then effect 0x08 to show them.
// The row sits one byte earlier than over USB; with the USB layout every row lands on the top one.
// The keyboard answers "busy" to a request that arrives while it is still on the previous one.
// Two ways of sending follow from that:
//   - a whole picture: all its rows back to back, about 0.11 s for five. Whole rows (four writes each)
//     happen to arrive just far enough apart; shorter requests sent this way get refused far more often.
//   - one stretch of one row, then wait for the answer: about 0.03 s each and never refused. Used while
//     key presses animate, so each row is drawn fresh at the moment it goes out.

@MainActor
final class BluetoothKeyboard: KeyboardControl {
    private let link: RazerBLE
    private var zones: [UInt8] = []
    private var profile: UInt8 = 1
    /// The link session a whole picture was last shown on. The keyboard forgets the picture when it sleeps.
    private var frameSession: Int?

    init(link: RazerBLE) { self.link = link }

    var name: String { link.deviceName }
    let transport = "Bluetooth"
    let supportsActuation = false
    let restWhileReacting: TimeInterval = 0.010
    let restWhileDrifting: TimeInterval = 0.02
    /// The lighting zones, or the keyboard's usual one before it has been asked.
    var knownZones: [UInt8] { zones.isEmpty ? [0x05] : zones }

    private func send(_ key: [UInt8], payload: [UInt8] = [], to what: String) async throws -> [UInt8] {
        try await link.connect()
        let response = try await link.request(key, payload: payload)
        guard response.ok else {
            throw RGBError("The keyboard refused to \(what) (status 0x\(String(format: "%02x", response.status))).")
        }
        return response.payload
    }

    /// Lighting zones and the active onboard profile, asked once per connection.
    private func prepare() async throws {
        guard zones.isEmpty else { return }
        var seen = Set<UInt8>()
        let listed = try await send([0x10, 0x80, 0x00, 0x01], to: "list its lighting zones").filter { $0 != 0 && seen.insert($0).inserted }
        guard !listed.isEmpty else { throw RGBError("The keyboard reported no lighting zones.") }
        let active = try await send([0x03, 0x82, 0x00, 0x00], to: "report its profile").first ?? 1
        profile = (1...5).contains(active) ? active : 1
        zones = listed
    }

    func effect() async throws -> [UInt8] {
        try await prepare()
        return try await send([0x10, 0x83, 0x00, zones[0]], to: "report its effect")
    }

    func storedEffect() async throws -> [UInt8] {
        try await prepare()
        return try await send([0x10, 0x83, profile, zones[0]], to: "report its saved effect")
    }

    func setLiveEffect(_ effect: Effect) async throws {
        guard effect != .perKey else { return }   // a per-key picture goes through showFrame
        try await prepare()
        for zone in zones { _ = try await send([0x10, 0x03, 0x00, zone], payload: effect.payload, to: "change its effect") }
    }

    func saveEffect(_ effect: Effect) async throws {
        guard effect != .perKey else { return }
        try await prepare()
        for zone in zones { _ = try await send([0x10, 0x03, profile, zone], payload: effect.payload, to: "save the effect to its memory") }
    }

    func brightness() async throws -> UInt8 {
        try await prepare()
        return try await send([0x10, 0x85, 0x01, zones[0]], to: "report its brightness").first ?? 0
    }

    func setBrightness(_ value: UInt8) async throws {
        try await prepare()
        for zone in zones { _ = try await send([0x10, 0x05, 0x01, zone], payload: [value], to: "change its brightness") }
    }

    func batteryPercent() async throws -> Int? {
        guard let raw = try? await send([0x05, 0x81, 0x00, 0x01], to: "report its battery").first else { return nil }
        return Int((Double(raw) / 255.0 * 100).rounded())
    }

    func sleepTimeout() async throws -> Int {
        let payload = try await send([0x05, 0x84, 0x00, 0x00], to: "report its sleep timer")
        guard payload.count >= 2 else { throw RGBError("The keyboard sent an incomplete sleep timer.") }
        return Int(payload[0]) | Int(payload[1]) << 8
    }

    func setSleepTimeout(_ seconds: Int) async throws {
        let value = min(max(seconds, 60), 900)
        _ = try await send([0x05, 0x04, 0x00, 0x00], payload: [UInt8(value & 0xFF), UInt8(value >> 8)], to: "change its sleep timer")
    }

    /// Every row, then the effect that displays them. Live state only, like the cable.
    func showFrame(_ rows: [[RGB]]) async throws {
        guard rows.count == KeyMap.rows, rows.allSatisfy({ $0.count == KeyMap.columns }) else {
            throw RGBError("A key-color frame must be \(KeyMap.rows) rows of \(KeyMap.columns) colors.")
        }
        try await link.connect()   // before reading the session: the keyboard may have slept since the last frame
        try await prepare()
        let session = link.session
        try await sendRows(Array(rows.indices), of: rows)
        _ = try await send([0x10, 0x03, 0x00, zones[0]], payload: Effect.perKey.payload, to: "show the key colors")
        frameSession = session
    }

    /// Next frame of a picture that is already showing. After the keyboard slept or the link was set
    /// up again the whole picture goes out; otherwise every changed row, together.
    func updateFrame(_ rows: [[RGB]], previous: [[RGB]]) async throws -> [[RGB]] {
        try await link.connect()
        try await prepare()
        guard frameSession == link.session, rows.count == KeyMap.rows, previous.count == KeyMap.rows,
              (rows + previous).allSatisfy({ $0.count == KeyMap.columns }) else {
            try await showFrame(rows)
            return rows
        }
        func change(_ index: Int) -> Int {
            var sum = 0
            for (current, old) in zip(rows[index], previous[index]) {
                sum += abs(Int(current.r) - Int(old.r))
                sum += abs(Int(current.g) - Int(old.g))
                sum += abs(Int(current.b) - Int(old.b))
            }
            return sum
        }
        // Every changed row goes out together, the most changed first, so the picture moves as one.
        // (Sending one row at a time and redrawing in between was tried: the user found it laggier.)
        let changed = rows.indices.map { (index: $0, amount: change($0)) }.filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }
        if !changed.isEmpty { try await sendRows(changed.map(\.index), of: rows) }
        return rows
    }

    /// The given rows, back to back; any the keyboard was too busy to take are sent again.
    private func sendRows(_ indices: [Int], of rows: [[RGB]]) async throws {
        let key: [UInt8] = [0x10, 0x04, 0x00, zones[0]]
        var waiting = indices.map { [0, UInt8($0), 0, 0, UInt8(KeyMap.columns - 1)] + rows[$0].flatMap(\.bytes) }
        var refused: UInt8 = 0
        for _ in 0..<5 where !waiting.isEmpty {
            let statuses = try await link.burst(waiting.map { (key: key, payload: $0) })
            guard statuses.contains(where: { $0 != 0 }) else { throw RGBError("The keyboard did not answer.") }
            // Rows sent back to back now and then run into each other: the keyboard answers busy (0x01)
            // or, more rarely, rejects one (0x03). Either way only that row needs to go again.
            refused = statuses.first { $0 > 0x02 } ?? refused
            waiting = zip(waiting, statuses).filter { $0.1 != 0x02 }.map(\.0)
        }
        guard waiting.isEmpty else {
            throw RGBError(refused > 0x02 ? "The keyboard refused the key colors (status 0x\(String(format: "%02x", refused)))."
                           : "The keyboard is not keeping up with the key colors.")
        }
    }

    func actuation() async throws -> Double { throw Self.cableNeeded }

    func setActuation(_ millimetres: Double, progress: @escaping (Double) -> Void) async throws -> Int { throw Self.cableNeeded }

    private static let cableNeeded = RGBError("Actuation can only be changed over the USB cable. Plug the keyboard in and switch it to wired mode.")
}

// MARK: - USB (lighting is class 0x0F, power is class 0x07, keys are class 0x02)

@MainActor
final class WiredKeyboard: KeyboardControl {
    private static let backlight: UInt8 = 0x05
    private static let live: UInt8 = 0
    /// One actuation unit is 256/16380 mm, so the byte range 0...255 spans about 4.0 mm.
    private static let unitsPerMillimetre = 16380.0 / 256.0
    static let actuationRange = 0.1...4.0
    /// Razer's default: the release point sits six units (about 0.1 mm) above the actuation point.
    private static let releaseGap = 6
    private static let minimumThreshold = 7

    private let usb: RazerUSB
    private var keys: [UInt8] = []

    init(usb: RazerUSB) { self.usb = usb }

    var name: String { usb.deviceName }
    let transport = "USB"
    let supportsActuation = true
    let restWhileReacting: TimeInterval = 0.010
    let restWhileDrifting: TimeInterval = 0.045

    // MARK: Lighting and power

    private func effectBody(store: UInt8) async throws -> [UInt8] {
        let data = try await usb.request(0x0F, 0x82, [store, Self.backlight], size: 0x0C)
        let body = Array(data.dropFirst(2).prefix(10))
        return body + [UInt8](repeating: 0, count: 10 - body.count)
    }

    func effect() async throws -> [UInt8] { try await effectBody(store: Self.live) }

    func storedEffect() async throws -> [UInt8] { try await effectBody(store: 1) }

    func setLiveEffect(_ effect: Effect) async throws {
        guard effect != .perKey else { return }   // a per-key picture goes through showFrame
        _ = try await usb.request(0x0F, 0x02, [Self.live, Self.backlight] + effect.body)
    }

    func saveEffect(_ effect: Effect) async throws {
        guard effect != .perKey else { return }   // the keyboard cannot store a picture
        _ = try await usb.request(0x0F, 0x02, [1, Self.backlight] + effect.body)
    }

    /// One packet per row of colors, then the command that displays the frame. Live state only.
    func showFrame(_ rows: [[RGB]]) async throws {
        guard rows.count == KeyMap.rows, rows.allSatisfy({ $0.count == KeyMap.columns }) else {
            throw RGBError("A key-color frame must be \(KeyMap.rows) rows of \(KeyMap.columns) colors.")
        }
        for (index, row) in rows.enumerated() { try await sendRow(index, row) }
        _ = try await usb.request(0x0F, 0x02, [Self.live, 0, 0x08], size: 0x0C)
    }

    func updateFrame(_ rows: [[RGB]], previous: [[RGB]]) async throws -> [[RGB]] {
        guard rows.count == KeyMap.rows, previous.count == KeyMap.rows, rows.allSatisfy({ $0.count == KeyMap.columns }) else {
            try await showFrame(rows)
            return rows
        }
        for (index, row) in rows.enumerated() where row != previous[index] { try await sendRow(index, row) }
        return rows
    }

    private func sendRow(_ index: Int, _ row: [RGB]) async throws {
        _ = try await usb.request(0x0F, 0x03, [0, 0, UInt8(index), 0, UInt8(KeyMap.columns - 1)] + row.flatMap(\.bytes), size: 0x47)
    }

    func brightness() async throws -> UInt8 {
        let data = try await usb.request(0x0F, 0x84, [Self.live, Self.backlight], size: 3)
        guard data.count >= 3 else { throw RGBError("The keyboard sent an incomplete brightness reply.") }
        return data[2]
    }

    func setBrightness(_ value: UInt8) async throws {
        for store: UInt8 in [Self.live, 1] { _ = try await usb.request(0x0F, 0x04, [store, Self.backlight, value]) }
    }

    func batteryPercent() async throws -> Int? {
        guard let data = try? await usb.request(0x07, 0x80, size: 2), data.count >= 2 else { return nil }
        return Int((Double(data[1]) / 255.0 * 100).rounded())
    }

    func sleepTimeout() async throws -> Int {
        let data = try await usb.request(0x07, 0x83, size: 2)
        guard data.count >= 2 else { throw RGBError("The keyboard sent an incomplete sleep timer.") }
        return Int(data[0]) << 8 | Int(data[1])
    }

    func setSleepTimeout(_ seconds: Int) async throws {
        let value = min(max(seconds, 60), 900)
        _ = try await usb.request(0x07, 0x03, [UInt8(value >> 8), UInt8(value & 0xFF)])
    }

    // MARK: Actuation

    /// The onboard profile slot the keyboard loads on power-up.
    private func savedProfile() async throws -> UInt8 {
        guard let profile = try await usb.request(0x05, 0x84, size: 1).first, (1...6).contains(profile) else {
            throw RGBError("The keyboard reported an unexpected active profile.")
        }
        return profile
    }

    /// One key's record: [profile, key, layer, actuation, release, function class, function size, function data...].
    /// Returns nil unless the reply is exactly that shape, so a malformed record is never written back.
    private func readKey(profile: UInt8, key: UInt8, layer: UInt8) async -> [UInt8]? {
        guard let data = try? await usb.request(0x02, 0x92, [profile, key, layer], size: 0x50),
              data.count >= 7, data[0] == profile, data[1] == key, data[2] == layer,
              data[6] <= 32, data.count == 7 + Int(data[6]) else { return nil }
        return data
    }

    private func knownKeys(profile: UInt8) async -> [UInt8] {
        if keys.isEmpty {
            for id in UInt8(1)...UInt8(254) {
                if await readKey(profile: profile, key: id, layer: 0) != nil { keys.append(id) }
            }
        }
        return keys
    }

    private static func threshold(for millimetres: Double) -> UInt8 {
        UInt8(min(max(Int((millimetres * unitsPerMillimetre).rounded()), minimumThreshold), 255))
    }

    func actuation() async throws -> Double {
        // The A key, then space, then anything that answers.
        for key: UInt8 in [0x1F, 0x3D, 0x01] {
            if let record = await readKey(profile: Self.live, key: key, layer: 0) {
                return (Double(record[3]) / Self.unitsPerMillimetre * 10).rounded() / 10
            }
        }
        throw RGBError("The keyboard did not report its actuation point.")
    }

    func setActuation(_ millimetres: Double, progress: @escaping (Double) -> Void) async throws -> Int {
        guard Self.actuationRange.contains(millimetres) else { throw RGBError("Actuation must be between 0.1 and 4.0 mm.") }
        let press = Self.threshold(for: millimetres)
        let release = UInt8(max(Int(press) - Self.releaseGap, 1))
        let saved = try await savedProfile()
        let ids = await knownKeys(profile: saved)
        guard !ids.isEmpty else { throw RGBError("The keyboard did not list any keys.") }

        var updated = 0
        var failed: [UInt8] = []
        for (index, key) in ids.enumerated() {
            var keyOK = true
            // Memory first, then the live copy, so the saved profile is never behind what the keys do.
            for (profile, layer) in [(saved, UInt8(0)), (saved, UInt8(1)), (Self.live, UInt8(0)), (Self.live, UInt8(1))] {
                // Read, change only the two depth bytes, write the rest back exactly as it was, then check.
                guard var record = await readKey(profile: profile, key: key, layer: layer) else { continue }
                guard record[3] != press || record[4] != release else { continue }
                record[3] = press
                record[4] = release
                _ = try await usb.request(0x02, 0x12, record, size: 0x50)
                if await readKey(profile: profile, key: key, layer: layer) != record { keyOK = false }
            }
            if keyOK { updated += 1 } else { failed.append(key) }
            progress(Double(index + 1) / Double(ids.count))
        }
        guard failed.isEmpty else {
            throw RGBError("\(failed.count) keys did not keep the new actuation point (first: key 0x\(String(format: "%02x", failed[0]))).")
        }
        return updated
    }
}
