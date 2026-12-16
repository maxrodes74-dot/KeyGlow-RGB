import Foundation

/// A Keychron Q1 Ultra 8K on Keychron's own firmware, over the cable or the 2.4 GHz receiver.
///
/// The firmware has a key-by-key mode, but every key in it shares one brightness: a key has its own
/// hue and saturation, and its own brightness byte is ignored. So a picture is shown as
///   - a hue and saturation for each key,
///   - one brightness for the whole board, which may change with every frame (a breathing base), and
///   - a set of keys that are off.
/// Off keys use the firmware's "mixed" mode, which splits the board into two regions that each run
/// their own effect. Lit keys run the key-by-key effect. Dark keys run the effect that stays dark
/// until its key is pressed, then glows and fades: the only one that is dark at rest.
///
/// All of this is live state. Only `storePicture` and `saveEffect` write to the keyboard's memory.
@MainActor
final class KeychronKeyboard: KeyboardControl {
    /// What the keyboard does by itself with keys the picture leaves dark.
    struct DarkKeys: Equatable {
        /// Whether a dark key should glow when pressed. It always does a little; this picks a long glow in `color` or the shortest one.
        var glows = false
        var color = RGB(r: 255, g: 255, b: 255)
        var seconds = 0.6
        /// The whole reaction is the keyboard's own glow, so the app lights nothing itself.
        var only = false
        /// Which of the keyboard's press effects the dark keys run: the pressed key alone, unless set otherwise.
        var effect = Mode.reactive
        /// The effect's speed byte, when it is not worked out from `seconds`.
        var speed: UInt8?
    }

    /// One of the keyboard's own animations, shown on every key in place of a picture.
    struct Animation: Equatable {
        var effect: UInt8
        /// For an animation drawn in one color.
        var color: RGB?
        var speed: UInt8
    }

    /// The keyboard's press effects that fade each key by itself.
    enum PressEffect {
        /// The pressed key and the keys around it, fading outward.
        static let softGlow: UInt8 = 19
        /// A ring that spreads from the pressed key, in every color or in one.
        static let rainbowRing: UInt8 = 21, ring: UInt8 = 22
        /// Arms running out along the pressed key's row and column.
        static let cross: UInt8 = 20
    }

    enum Mode {
        static let solid: UInt8 = 1, breathing: UInt8 = 2, cycleAll: UInt8 = 4, cycleLeftRight: UInt8 = 5
        static let raindrops: UInt8 = 14, reactive: UInt8 = 18, perKey: UInt8 = 23, mixed: UInt8 = 24
    }

    private struct Picture: Equatable {
        var colors: [[UInt8]]    // hue, saturation, value for each light
        var regions: [UInt8]     // 0 lit, 1 dark
        var level: UInt8
        var dark: DarkKeys
        var animation: Animation?
    }

    /// Which keyboard of the series this is. Changing it forgets the picture, which was for other lights.
    private(set) var model = KeychronModel.q1Ultra
    private var ledCount = KeychronModel.q1Ultra.lights
    /// The light under each position of the key matrix, as the firmware has it for this model.
    private var ledAt: [[Int?]] = KeychronModel.q1Ultra.lightAt
    /// `link.session` when the keyboard last confirmed its number of lights.
    private var checkedSession = -1

    func use(_ other: KeychronModel) {
        guard other.productID != model.productID else { return }
        model = other
        ledCount = other.lights
        ledAt = other.lightAt
        sent = nil
        stored = nil
        storedBreath = nil
        frameSession = -1
        checkedSession = -1
    }

    /// Asks the keyboard how many lights it has, once per connection, before a picture is drawn on it.
    /// On the cable a wrong count stops the app drawing. Behind the receiver, which does not say which
    /// keyboard it serves, the count and the keyboard's own light map pick the model.
    private func checkLights() async throws {
        let session = link.session
        guard checkedSession != session || session == 0 else { return }
        let reply = try await link.request([0xA8, 0x05])
        guard reply.count > 3, reply[2] == 0 else { throw RGBError("The Keychron keyboard did not say how many lights it has.") }
        let count = Int(reply[3])
        checkedSession = link.session
        guard count != ledCount || (link.isReceiver && KeychronModel.remembered == nil) else { return }
        guard link.isReceiver else {
            throw RGBError("This \(model.name) reports \(count) lights where KeyGlow RGB expects \(ledCount), so it is not drawing on it. Please report this with the keyboard's exact model.")
        }
        // Behind the receiver: the keyboard's own map of lights says which model it is.
        var candidates = KeychronModel.generated.filter { $0.lights == count }
        if candidates.count > 1 {
            var map: [[Int?]] = []
            let rows = candidates.map(\.rows).max() ?? 0
            for row in 0..<rows {
                let answer = try await link.request([0xA8, 0x06, UInt8(row), 0xFF, 0xFF, 0xFF])
                guard answer.count > 3, answer[2] == 0 else { break }
                map.append(answer.dropFirst(3).map { $0 == 0xFF ? nil : Int($0) })
            }
            let matching = candidates.filter { candidate in
                let wanted = candidate.lightAt
                return wanted.count <= map.count && wanted.indices.allSatisfy { row in
                    wanted[row].indices.allSatisfy { column in column < map[row].count && map[row][column] == wanted[row][column] }
                }
            }
            if !matching.isEmpty { candidates = matching }
        }
        // Several models can share one light map (they differ only in their case); the one already in use wins.
        guard let found = candidates.first(where: { $0.productID == model.productID }) ?? candidates.first else {
            throw RGBError("The keyboard behind the receiver has \(count) lights, which matches no Keychron this app knows. Plug in its cable once so the app can tell which model it is.")
        }
        KeychronModel.remembered = found
        guard found.productID != model.productID else { return }
        use(found)
        checkedSession = link.session
        KeyMap.use(found.layout)
        throw RGBError("Found a \(found.name) behind the receiver; drawing for it now.", retryable: true)
    }
    private static let brightnessKey = "keychronBrightness"

    private let link: KeychronHID
    /// `link.session` when the picture on the keys was set up; anything else means it is gone.
    private var frameSession = -1
    private var sent: Picture?
    private var stored: Picture?
    private var storedBreath: UInt8?
    private var breathingNatively = false
    /// The brightness the user chose, before a frame scales it.
    private var userLevel: UInt8?
    /// The part of `userLevel` the picture on the keys is using, 0...1.
    private var fraction = 1.0
    /// While the keyboard is writing the picture to its memory nothing else may be drawn, or it would store that instead.
    private var holdUntil: TimeInterval = 0

    var darkKeys = DarkKeys()
    /// Set to have the keyboard run one of its own animations on every key; frames then change nothing on the keys.
    var ownAnimation: Animation?

    init(link: KeychronHID) {
        self.link = link
        if let saved = UserDefaults.standard.object(forKey: Self.brightnessKey) as? Int { userLevel = UInt8(min(max(saved, 0), 255)) }
    }

    var name: String { link.deviceName }
    var transport: String { link.deviceName.contains("Link") ? "2.4 GHz" : "USB" }
    let supportsActuation = false
    let restWhileReacting: TimeInterval = 0.008
    let restWhileDrifting: TimeInterval = 0.02
    let sharesOneBrightness = true

    // MARK: Lighting values

    private func value(_ id: UInt8) async throws -> [UInt8] {
        Array(try await link.request([0x08, 0x03, id]).dropFirst(3))
    }

    private func level() async throws -> UInt8 {
        if let userLevel { return userLevel }
        // The keyboard rounds what it is sent down by one step, so its top is 253 or 254; read that as full.
        let read = try await value(0x01)[0]
        let now: UInt8 = read >= 250 ? 255 : read
        userLevel = now
        UserDefaults.standard.set(Int(now), forKey: Self.brightnessKey)
        return now
    }

    private static func bytes(_ color: RGB) -> [UInt8] {
        let (hue, saturation) = color.hueSaturation
        return [UInt8(Int((hue * 256).rounded()) & 0xFF), UInt8((saturation * 255).rounded()), max(color.r, color.g, color.b)]
    }

    func effect() async throws -> [UInt8] {
        let mode = try await value(0x02)[0]
        if mode == Mode.mixed, frameSession == link.session, sent != nil { return Effect.perKey.payload }
        let color = try await value(0x04)
        let rgb = RGB(hue: Double(color[0]) / 256, saturation: Double(color[1]) / 255)
        switch mode {
        case 0: return Effect.off.payload
        case Mode.solid: return Effect.solid(rgb).payload
        case Mode.breathing: return Effect.breathe([rgb]).payload
        case Mode.cycleAll: return Effect.spectrum.payload
        case 5...13: return Effect.wave(reversed: false).payload
        case 14...15: return Effect.starlight([], speed: 2).payload
        case 18...22: return Effect.reactive(rgb, speed: 2).payload
        default: return [0x40 | mode] + [UInt8](repeating: 0, count: 9)   // one this app has no name for
        }
    }

    /// The keyboard cannot be asked what it has stored; what it shows is the best answer.
    func storedEffect() async throws -> [UInt8] { try await effect() }

    func setLiveEffect(_ effect: Effect) async throws {
        guard effect != .perKey else { return }   // a per-key picture goes through showFrame
        let full = try await level()
        var requests: [[UInt8]] = []
        func show(_ mode: UInt8, color: RGB? = nil, speed: UInt8? = nil) {
            requests.append([0x07, 0x03, 0x02, mode])   // first: nothing else is accepted while the lights are off
            if let color {
                let hsv = Self.bytes(color)
                requests.append([0x07, 0x03, 0x04, hsv[0], hsv[1]])
                requests.append([0x07, 0x03, 0x01, UInt8((Double(full) * Double(hsv[2]) / 255).rounded())])
            } else {
                requests.append([0x07, 0x03, 0x01, full])
            }
            if let speed { requests.append([0x07, 0x03, 0x03, speed]) }
        }
        switch effect {
        case .off: requests.append([0x07, 0x03, 0x02, 0])
        case .solid(let color): show(Mode.solid, color: color)
        case .breathe(let colors): show(Mode.breathing, color: colors.first, speed: 90)
        case .spectrum: show(Mode.cycleAll, speed: 60)
        case .wave: show(Mode.cycleLeftRight, speed: 90)
        case .reactive(let color, let speed): show(Mode.reactive, color: color, speed: [0, 200, 110, 60, 35][Int(min(max(speed, 1), 4))])
        case .starlight: show(Mode.raindrops)
        case .perKey: break
        }
        frameSession = -1
        sent = nil
        fraction = 1
        _ = try await link.exchange(requests)
    }

    func saveEffect(_ effect: Effect) async throws {
        guard effect != .perKey else { return }
        try await setLiveEffect(effect)
        // The keyboard writes its memory about a second from now, from whatever it is showing then.
        _ = try await link.request([0x09, 0x03])
        stored = nil
    }

    // MARK: Key-by-key pictures

    private func picture(from rows: [[RGB]], full: UInt8) throws -> Picture {
        guard rows.count == ledAt.count, rows.allSatisfy({ $0.count == ledAt[0].count }) else {
            throw RGBError("A key-color frame for this keyboard must be \(ledAt.count) rows of \(ledAt[0].count) colors.")
        }
        if let ownAnimation {
            // Every key runs the animation at the brightness the user chose; the colors on record stay as they are.
            fraction = 1
            let kept = sent?.colors ?? [[UInt8]](repeating: [0, 0, 0], count: ledCount)
            return Picture(colors: kept, regions: [UInt8](repeating: 0, count: ledCount), level: full, dark: darkKeys, animation: ownAnimation)
        }
        var colors = [RGB](repeating: .black, count: ledCount)
        for (row, leds) in ledAt.enumerated() {
            for (column, led) in leds.enumerated() { if let led { colors[led] = rows[row][column] } }
        }
        let values = colors.map { Double(max($0.r, $0.g, $0.b)) / 255 }
        let faintest = 2.0 / 255
        let glowing = values.filter { $0 >= faintest }.sorted()

        // One brightness for the board, and which keys are lit at it.
        var lit = [Bool](repeating: false, count: ledCount)
        var share: Double
        if darkKeys.only || glowing.isEmpty {
            share = darkKeys.glows ? 1 : 0   // nothing for the app to light; the keyboard's own glow needs its brightness
        } else if glowing.count * 2 >= ledCount {
            // A lit base: its level sets the brightness, and whatever plays over it shows by its color.
            share = glowing[glowing.count * 3 / 10]
            lit = values.map { $0 >= max(faintest, share * 0.2) }
        } else {
            // A dark base: the brightest key sets the brightness, and the dim edge around it is cut off.
            share = glowing[glowing.count - 1]
            lit = values.map { $0 >= share * 0.45 }
        }

        var out: [[UInt8]] = []
        for index in 0..<ledCount {
            let before = sent?.colors[index] ?? [0, 0, 0]
            guard lit[index] else {
                out.append(before)   // a dark key's color is not seen; leave it alone
                continue
            }
            // A dim color has few steps to tell its hue by. Keep the hue already on the key when it
            // explains this color just as well, so a breathing base does not wobble in hue.
            let kept = RGB(hue: Double(before[0]) / 256, saturation: Double(before[1]) / 255)
            let scale = values[index]
            let same = abs(Double(kept.r) * scale - Double(colors[index].r)) <= 1.01
                && abs(Double(kept.g) * scale - Double(colors[index].g)) <= 1.01
                && abs(Double(kept.b) * scale - Double(colors[index].b)) <= 1.01
            out.append(same && sent != nil ? [before[0], before[1], Self.bytes(colors[index])[2]] : Self.bytes(colors[index]))
        }
        fraction = share
        let level = share <= 0 ? 0 : max(1, UInt8((Double(full) * share).rounded()))
        return Picture(colors: out, regions: lit.map { $0 ? 0 : 1 }, level: level, dark: darkKeys)
    }

    /// Sends what differs between the picture on the keys and `wanted`; everything when `whole`.
    private func send(_ wanted: Picture, whole: Bool) async throws {
        let before = whole ? nil : sent
        var requests: [[UInt8]] = []

        func list(region: UInt8, effect: UInt8, hue: UInt8, saturation: UInt8, speed: UInt8) {
            // Five slots per region; only the first is used. Each is effect, hue, saturation, speed, and a time in ms.
            let first: [UInt8] = [effect, hue, saturation, speed, 0x88, 0x13, 0, 0]
            requests.append([0xA8, 0x0F, region, 0, 3] + first + [UInt8](repeating: 0, count: 16))
            if whole { requests.append([0xA8, 0x0F, region, 3, 2] + [UInt8](repeating: 0, count: 16)) }
        }
        if whole { requests.append([0xA8, 0x08, 0x00]) }   // key-by-key colors hold still
        if whole || before?.animation != wanted.animation {
            if let animation = wanted.animation {
                let hsv = animation.color.map(Self.bytes) ?? [0, 255, 255]
                list(region: 0, effect: animation.effect, hue: hsv[0], saturation: hsv[1], speed: animation.speed)
            } else {
                list(region: 0, effect: Mode.perKey, hue: 0, saturation: 255, speed: 127)
            }
        }
        if before?.dark != wanted.dark {
            let hsv = Self.bytes(wanted.dark.color)
            // The glow lasts 65280 / (speed + 1) ms.
            let speed = wanted.dark.speed ?? (wanted.dark.glows ? UInt8(min(max(65.28 / max(wanted.dark.seconds, 0.26) - 1, 12), 255)) : 255)
            list(region: 1, effect: wanted.dark.effect, hue: hsv[0], saturation: hsv[1], speed: speed)
        }
        // A key that is about to light up gets its color before it joins the lit region.
        for start in stride(from: 0, to: ledCount, by: 9) {
            let end = min(start + 9, ledCount)
            if before == nil || (start..<end).contains(where: { before!.colors[$0] != wanted.colors[$0] }) {
                requests.append([0xA8, 0x0A, UInt8(start), UInt8(end - start)] + wanted.colors[start..<end].flatMap { $0 })
            }
        }
        for start in stride(from: 0, to: ledCount, by: 28) {
            let end = min(start + 28, ledCount)
            if before == nil || before!.regions[start..<end] != wanted.regions[start..<end] {
                requests.append([0xA8, 0x0D, UInt8(start), UInt8(end - start)] + wanted.regions[start..<end])
            }
        }
        if whole {
            let mode = try await value(0x02)[0]
            if mode != Mode.mixed { requests.append([0x07, 0x03, 0x02, Mode.mixed]) }
        }
        if before?.level != wanted.level { requests.append([0x07, 0x03, 0x01, wanted.level]) }
        guard !requests.isEmpty else { return }

        // Recorded before waiting, so a frame prepared meanwhile builds on this one.
        sent = wanted
        let session = link.session
        frameSession = session
        do {
            let replies = try await link.exchange(requests)
            if let refused = zip(requests, replies).first(where: { $0.0[0] == 0xA8 && $0.1.count > 2 && $0.1[2] != 0 }) {
                throw RGBError("The Keychron keyboard refused a lighting command (\(hex(refused.0.prefix(4)))).")
            }
        } catch {
            sent = nil
            frameSession = -1
            throw error
        }
        // Sending may have reopened the keyboard after it was unplugged; it has then forgotten the rest of the picture.
        if link.session != session {
            sent = nil
            frameSession = -1
            if !whole { try await send(wanted, whole: true) }
        }
    }

    private func waitForMemoryWrite() async {
        let wait = holdUntil - ProcessInfo.processInfo.systemUptime
        if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1e9)) }
        if breathingNatively {
            // It breathed by itself while it stored that; the app draws the breath from here on.
            breathingNatively = false
            _ = try? await link.request([0xA8, 0x08, 0x00])
        }
    }

    func showFrame(_ rows: [[RGB]]) async throws {
        await waitForMemoryWrite()
        try await checkLights()
        let full = try await level()
        sent = nil
        try await send(try picture(from: rows, full: full), whole: true)
    }

    func updateFrame(_ rows: [[RGB]], previous: [[RGB]]) async throws -> [[RGB]] {
        await waitForMemoryWrite()
        let full = try await level()
        let fresh = sent == nil || frameSession != link.session
        if fresh {
            sent = nil
            try await checkLights()
        }
        try await send(try picture(from: rows, full: full), whole: fresh)
        return rows
    }

    /// Stores the picture in the keyboard, so it shows the same at rest with the app closed or over Bluetooth.
    /// With a `breathePeriod` (seconds) the stored picture breathes by itself, as the keyboard does it.
    func storePicture(_ rows: [[RGB]], breathePeriod: Double?) async throws -> Bool {
        await waitForMemoryWrite()
        let full = try await level()
        let fresh = sent == nil || frameSession != link.session
        if fresh { sent = nil }
        let wanted = try picture(from: rows, full: full)
        // The keyboard's own breath runs once every 262144 / speed ms.
        let breath = breathePeriod.map { UInt8(min(max(262.144 / max($0, 0.5), 8), 255)) }
        guard stored != wanted || storedBreath != breath else { return true }
        try await send(wanted, whole: fresh)
        // The keyboard writes its memory up to a second after being asked, from whatever it shows then.
        holdUntil = ProcessInfo.processInfo.systemUptime + 1.3
        var requests: [[UInt8]] = []
        if let breath {
            requests.append([0xA8, 0x0F, 0, 0, 3] + [Mode.perKey, 0, 255, breath, 0x88, 0x13, 0, 0] + [UInt8](repeating: 0, count: 16))
            requests.append([0xA8, 0x08, 0x01])   // key-by-key colors breathe
            breathingNatively = true
        }
        _ = try await link.exchange(requests + [[0xA8, 0x02], [0x09, 0x03]])
        stored = wanted
        storedBreath = breath
        return true
    }

    /// Puts the resting picture on the keys as the app quits. Blocking, and only if a picture is there already.
    func showNow(_ rows: [[RGB]]) {
        guard frameSession == link.session, sent != nil, let full = userLevel, let wanted = try? picture(from: rows, full: full) else { return }
        var requests: [[UInt8]] = []
        for start in stride(from: 0, to: ledCount, by: 9) {
            let end = min(start + 9, ledCount)
            requests.append([0xA8, 0x0A, UInt8(start), UInt8(end - start)] + wanted.colors[start..<end].flatMap { $0 })
        }
        for start in stride(from: 0, to: ledCount, by: 28) {
            let end = min(start + 28, ledCount)
            requests.append([0xA8, 0x0D, UInt8(start), UInt8(end - start)] + wanted.regions[start..<end])
        }
        requests.append([0x07, 0x03, 0x01, wanted.level])
        _ = try? link.exchangeBlocking(requests)
    }

    /// Over the 2.4 GHz receiver the keyboard listens closely only while it is being spoken to: after
    /// about 4 ms of silence the next request waits up to 100 ms (measured: 1.5 ms each when 3 ms apart,
    /// 100 ms each when 4 ms apart). So while an animation runs, the pauses between frames are filled
    /// with a harmless question. When nothing is moving nothing is sent, and the keyboard's radio rests.
    func rest(_ seconds: TimeInterval) async {
        guard link.isReceiver else {
            try? await Task.sleep(nanoseconds: UInt64(max(seconds, 0) * 1e9))
            return
        }
        let end = ProcessInfo.processInfo.systemUptime + seconds
        repeat {
            _ = try? await link.request([0x08, 0x03, 0x02])
            try? await Task.sleep(nanoseconds: 1_000_000)
        } while ProcessInfo.processInfo.systemUptime < end
    }

    // MARK: Brightness, battery, sleep

    func brightness() async throws -> UInt8 { try await level() }

    func setBrightness(_ value: UInt8) async throws {
        userLevel = value
        UserDefaults.standard.set(Int(value), forKey: Self.brightnessKey)
        let now = fraction <= 0 ? 0 : max(1, UInt8((Double(value) * fraction).rounded()))
        sent?.level = now
        _ = try await link.request([0x07, 0x03, 0x01, now])
    }

    /// The keyboard does not report its battery over this channel.
    func batteryPercent() async throws -> Int? { nil }

    /// Two timers, both in seconds: lights off when idle, then deep sleep (two hours unless changed).
    private func timers() async throws -> (idle: Int, sleep: Int) {
        let reply = try await link.request([0xA7, 0x0B])
        guard reply.count >= 7, reply[2] == 0 else { throw RGBError("The Keychron keyboard did not report its sleep timers.") }
        return (Int(reply[3]) | Int(reply[4]) << 8, Int(reply[5]) | Int(reply[6]) << 8)
    }

    func sleepTimeout() async throws -> Int { try await timers().idle }

    func setSleepTimeout(_ seconds: Int) async throws {
        let idle = min(max(seconds, 60), 3600)
        let sleep = max(try await timers().sleep, idle)
        let reply = try await link.request([0xA7, 0x0C, UInt8(idle & 0xFF), UInt8(idle >> 8), UInt8(sleep & 0xFF), UInt8(sleep >> 8)])
        guard reply.count > 2, reply[2] == 0 else { throw RGBError("The Keychron keyboard refused the idle timer.") }
    }

    // MARK: Actuation (ordinary switches: there is none to set)

    func actuation() async throws -> Double { throw RGBError("This keyboard has no adjustable actuation.") }

    func setActuation(_ millimetres: Double, progress: @escaping (Double) -> Void) async throws -> Int {
        throw RGBError("This keyboard has no adjustable actuation.")
    }
}

/// A keyboard the app can see, or remembers, but cannot control right now: a Keychron that is only on
/// Bluetooth (its firmware accepts no commands that way), one that is unplugged, or a model it does not know.
@MainActor
final class UnreachableKeyboard: KeyboardControl {
    static let onBluetooth = UnreachableKeyboard(
        name: "Keychron keyboard", transport: "Bluetooth",
        reason: "The Keychron is on Bluetooth, where it cannot be controlled. It is showing the look stored in it. Plug in its cable or its 2.4 GHz receiver to change the lighting.")
    static let unplugged = UnreachableKeyboard(
        name: "Keychron keyboard", transport: "",
        reason: "The Keychron is not connected. Plug in its cable or its 2.4 GHz receiver.")

    static func unsupported(_ model: String) -> UnreachableKeyboard {
        UnreachableKeyboard(name: model, transport: "USB", reason: "KeyGlow RGB does not know the lights of the \(model). Of Keychron's keyboards it supports the Ultra 8K series.")
    }

    private let reason: RGBError
    let name: String
    let transport: String
    let supportsActuation = false
    let restWhileReacting: TimeInterval = 1
    let restWhileDrifting: TimeInterval = 1

    init(name: String, transport: String, reason: String) {
        self.name = name
        self.transport = transport
        self.reason = RGBError(reason)
    }

    func effect() async throws -> [UInt8] { throw reason }
    func storedEffect() async throws -> [UInt8] { throw reason }
    func setLiveEffect(_ effect: Effect) async throws { throw reason }
    func saveEffect(_ effect: Effect) async throws { throw reason }
    func showFrame(_ rows: [[RGB]]) async throws { throw reason }
    func updateFrame(_ rows: [[RGB]], previous: [[RGB]]) async throws -> [[RGB]] { throw reason }
    func brightness() async throws -> UInt8 { throw reason }
    func setBrightness(_ value: UInt8) async throws { throw reason }
    func batteryPercent() async throws -> Int? { throw reason }
    func sleepTimeout() async throws -> Int { throw reason }
    func setSleepTimeout(_ seconds: Int) async throws { throw reason }
    func actuation() async throws -> Double { throw reason }
    func setActuation(_ millimetres: Double, progress: @escaping (Double) -> Void) async throws -> Int { throw reason }
}
