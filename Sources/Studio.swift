import Foundation

/// App-drawn lighting: a base layer under a reaction to each key press.
struct StudioSettings: Codable, Equatable {
    enum Base: String, Codable, CaseIterable {
        case off, solid, rainbow, painted
        /// One of the keyboard's own animations (`ownEffect`). Only a keyboard that has them offers it.
        case animation
    }

    enum Reaction: String, Codable, CaseIterable {
        case none, ripple, flash, sweep, cross
    }

    /// Where each press gets its color from.
    enum ColorMode: String, Codable, CaseIterable {
        case fixed, random, cycle
    }

    var base = Base.solid
    var baseColor = RGB(r: 255, g: 0, b: 0)
    /// Brightness of the base layer, 0...1. Overall brightness is the keyboard's own setting.
    var baseLevel = 1.0
    /// How fast a rainbow base drifts sideways: 0 is still, 1 is fast.
    var flow = 0.0
    /// When on, the base swells between `breatheLow` and `breatheHigh` instead of holding `baseLevel`.
    var breathe = false
    var breatheLow = 0.12
    var breatheHigh = 0.9
    /// 0...1, slow to fast.
    var breatheSpeed = 0.4

    /// Seconds for one full breath.
    var breathePeriod: Double { 9 - breatheSpeed * 7.5 }

    /// Rainbow position at a moment in time, as a hue offset 0...1.
    func rainbowShift(at time: TimeInterval) -> Double {
        guard base == .rainbow, flow > 0.02 else { return 0 }
        return (time * (0.04 + flow * 0.5)).truncatingRemainder(dividingBy: 1)
    }

    /// True when the base changes over time by itself, so frames must keep flowing with no key pressed.
    var baseIsMoving: Bool { base != .animation && ((breathe && base != .off) || (base == .rainbow && flow > 0.02)) }

    /// The closest thing the keyboard can do by itself. It is what shows over Bluetooth, and what the
    /// keyboard falls back to when this app is not running.
    func fallbackEffect(painted: [String: RGB]) -> Effect {
        switch base {
        case .solid: return breathe ? .breathe([baseColor]) : .solid(baseColor.dimmed(baseLevel))
        case .rainbow, .animation: return .wave(reversed: false)
        case .painted:
            // The color most keys are painted with.
            let counts = Dictionary(grouping: painted.values.filter { $0 != .black }, by: { $0 }).mapValues(\.count)
            return .solid(counts.max { $0.value < $1.value }?.key ?? baseColor)
        case .off:
            if reaction == .none { return .off }
            return .reactive(colorMode == .fixed ? reactionColor : RGB(r: 255, g: 255, b: 255), speed: 2)
        }
    }

    /// This look changed to match an effect the keyboard is running by itself, as nearly as it can.
    func approximating(_ effect: Effect) -> StudioSettings {
        var look = self
        switch effect {
        case .off: look.base = .off; look.reaction = .none
        case .solid(let color): look.base = .solid; look.baseColor = color; look.breathe = false
        case .breathe(let colors): look.base = .solid; look.breathe = true; if let color = colors.first { look.baseColor = color }
        case .spectrum, .wave: look.base = .rainbow; look.flow = 0.4; look.breathe = false
        case .reactive(let color, _): look.base = .off; look.reaction = .flash; look.reactionColor = color; look.colorMode = .fixed
        case .starlight(let colors, _): look.base = .off; look.reaction = .flash; if let color = colors.first { look.reactionColor = color; look.colorMode = .fixed }
        case .perKey: break
        }
        return look
    }

    /// Base brightness at a moment in time.
    func level(at time: TimeInterval) -> Double {
        guard breathe, base != .off, base != .animation else { return baseLevel }
        let low = min(breatheLow, breatheHigh), high = max(breatheLow, breatheHigh)
        let phase = 0.5 - 0.5 * cos(2 * Double.pi * time / breathePeriod)
        return low + (high - low) * phase
    }

    var reaction = Reaction.ripple
    var reactionColor = RGB(r: 0, g: 90, b: 255)
    var colorMode = ColorMode.fixed
    /// All 0...1; `StudioEngine` maps them to real units.
    var speed = 0.45
    var size = 0.35
    var fade = 0.45
    var strength = 1.0

    // Added after the first release. Optional, so a look stored by an older version still loads.
    /// Which of the keyboard's own animations the base is, when `base` is `.animation`: an `OwnEffect` id.
    var ownEffect: Int?
    /// 0...1, slow to fast.
    var ownSpeed: Double?
    /// When set, a glow or ripple on dark keys is the keyboard's own effect, with each key fading by itself.
    var soft: Bool?

    var animation: OwnEffect { OwnEffect.all.first { $0.id == ownEffect } ?? OwnEffect.all[0] }
    var animationSpeed: Double { ownSpeed ?? 0.5 }
    /// A press does something the app or the keyboard shows. The keyboard's own animations take no press effect.
    var reactsToPresses: Bool { reaction != .none && base != .animation }
    /// True when the look allows the keyboard's own press effect: dark keys, and a glow, a ripple or a cross.
    var canBeSoft: Bool { base == .off && (reaction == .flash || reaction == .ripple || reaction == .cross) }
    /// True when the press effect is the keyboard's own. Only on a keyboard that has one.
    var isSoft: Bool { canBeSoft && (soft ?? false) }

    /// A glow on dark keys, for a keyboard with one brightness for all keys, is a patch of lit keys
    /// around the pressed one. It dims as one and shrinks from its edge; below `patchCut` of its
    /// first brightness it is gone.
    static let patchCut = 0.06
    /// The part of the glow's duration the patch is on the keys for.
    static var patchShare: Double { 1 - patchCut.squareRoot() }
    /// How far the patch reaches when the key goes down, in key widths from the pressed key's edge.
    var patchReach: Double { 0.5 + size * 3.3 }
    /// True when the patch is the pressed key alone (the next key is one width away).
    var patchIsOneKey: Bool { patchReach < 1 }
    /// True when the press reaction is a glow over keys that are otherwise dark.
    var glowsOnDark: Bool { base == .off && reaction == .flash && !isSoft }

    private static let storageKey = "studioSettings"

    static func load() -> StudioSettings {
        if let data = UserDefaults.standard.data(forKey: storageKey), let saved = try? JSONDecoder().decode(StudioSettings.self, from: data) {
            return saved
        }
        // First run of this version: carry over what the earlier Per key and Ripple modes were set to.
        var settings = StudioSettings()
        let legacy = UserDefaults.standard.string(forKey: "softwareLighting")
        if legacy == "perKey" {
            settings.base = .painted
            settings.baseLevel = 1
            settings.reaction = .none
        } else if legacy == "ripple", let color = PerKeyStore.rippleColor {
            settings.baseColor = color
            settings.baseLevel = 0.25
            settings.reactionColor = color
        }
        return settings
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.storageKey) }
    }
}

enum StudioRenderer {
    /// The base layer alone: what the keys show when nothing is being pressed.
    static func baseColors(_ settings: StudioSettings, painted: [String: RGB], level: Double? = nil, shift: Double = 0) -> [String: RGB] {
        let level = level ?? (settings.breathe ? max(settings.breatheLow, settings.breatheHigh) : settings.baseLevel)
        var colors: [String: RGB] = [:]
        for key in KeyMap.keys {
            let color: RGB
            switch settings.base {
            case .off: color = .black
            case .solid: color = settings.baseColor
            case .rainbow: color = RGB(hue: (key.x + key.width / 2) / KeyMap.unitsWide - shift + 1, saturation: 1)
            case .painted: color = painted[key.id] ?? .black
            case .animation: color = settings.animation.still(key, color: settings.baseColor)
            }
            colors[key.id] = color.dimmed(level)
        }
        return colors
    }
}

extension StudioRenderer {
    /// One key press as a patch sees it: where the key is, and how long ago it went down.
    struct Press {
        let x: Double
        let y: Double
        /// Half of what the pressed key is wider than an ordinary one.
        let spare: Double
        let age: TimeInterval
        let color: RGB
    }

    /// A glow on dark keys for a keyboard with one brightness: every lit key is as bright as the
    /// newest press, and each press lights the keys within its reach, which shrinks as it ages.
    static func patches(_ settings: StudioSettings, presses: [Press], lifetime: Double) -> [String: RGB] {
        var colors = baseColors(settings, painted: [:])
        let cut = StudioSettings.patchCut
        let reach = settings.patchReach
        let live: [(press: Press, bright: Double, reach: Double)] = presses.compactMap { press in
            let fade = max(0, 1 - press.age / lifetime)
            let bright = fade * fade
            guard bright > cut else { return nil }
            return (press, bright, reach * (log(bright / cut) / log(1 / cut)).squareRoot())
        }
        guard let brightest = live.map(\.bright).max() else { return colors }
        let level = brightest * settings.strength
        for key in KeyMap.keys {
            let x = key.x + key.width / 2
            let y = Double(key.row) + 0.5
            var total = 0.0
            var red = 0.0, green = 0.0, blue = 0.0
            for (press, bright, reach) in live {
                // Measured between the nearest edges of the two keys, so a wide key is not further away than a narrow one.
                let dx = max(0, abs(x - press.x) - max(0, key.width - 1) / 2 - press.spare)
                let dy = y - press.y
                guard dx * dx + dy * dy <= reach * reach else { continue }
                total += bright
                red += bright * Double(press.color.r)
                green += bright * Double(press.color.g)
                blue += bright * Double(press.color.b)
            }
            guard total > 0 else { continue }
            // Where patches overlap their colors blend; the blend is shown at full strength like any other lit key.
            let blend = RGB(r: UInt8((red / total).rounded()), g: UInt8((green / total).rounded()), b: UInt8((blue / total).rounded()))
            let (hue, saturation) = blend.hueSaturation
            let full = RGB(hue: hue, saturation: saturation)
            // `level` is already a drive level (the fade is squared above), so it scales the color directly.
            func drive(_ channel: UInt8) -> UInt8 { UInt8((Double(channel) * min(level, 1)).rounded()) }
            colors[key.id] = RGB(r: drive(full.r), g: drive(full.g), b: drive(full.b))
        }
        return colors
    }
}

/// Renders Studio lighting as a stream of per-key frames. Frames are only sent while
/// something is moving; a resting keyboard costs nothing.
@MainActor
final class StudioEngine {
    private struct Event {
        let x: Double
        let y: Double
        let start: TimeInterval
        let color: RGB
        /// Half of what the pressed key is wider than an ordinary one, so a patch starts at its edge.
        let spare: Double
    }

    // Allow the full 3.25 s fade to finish even during fast typing.
    private static let maxEvents = 96

    var settings: StudioSettings {
        didSet { if settings != oldValue { changed() } }   // the next frame sends whatever now differs
    }
    /// The painted layout, used when the base is `.painted`.
    var painted: [String: RGB] {
        didSet { if painted != oldValue { changed() } }
    }
    /// Receives every frame as key colors, for the panel's preview.
    var onFrame: (([String: RGB]) -> Void)?

    private(set) var isRunning = false
    private(set) var isListening = false
    private(set) var framesSent = 0
    private(set) var framesFailed = 0
    private(set) var lastFailure: String?
    /// True when a frame failed to go out and nothing has replaced it yet, so the keys may show something old.
    var pictureIsStale: Bool { isRunning && shown == nil && loop == nil }
    /// Key presses heard from the keyboard since the app started (clicks on the panel are not counted).
    private(set) var pressesHeard = 0
    /// Milliseconds from a press to the keyboard confirming the first changed colors, most recent last.
    private(set) var pressDelays: [Double] = []
    private var pressWaiting: TimeInterval?
    /// Milliseconds the last look for the cable took.
    private(set) var lastCableCheck = 0.0

    private let connection: KeyboardConnection
    private let monitor = KeyPressMonitor()
    private var events: [Event] = []
    private var loop: Task<Void, Never>?
    private var shown: [[RGB]]?
    private var wantsWholePicture = false
    /// Counts changes to what should be drawn, so a run of frames never ends on a picture that is already out of date.
    private var revision = 0
    /// "USB" or "Bluetooth": where `shown` was sent. A picture shown one way is not on the keys the other way.
    private var shownOver = ""
    private var cycleHue = 0.0
    /// Whether the keyboard being drawn on gives all its keys one brightness. Looked up once per run of frames.
    private var oneBrightness = false
    /// True when a glow is drawn as a patch of keys instead of a soft falloff.
    private var drawsPatches: Bool { oneBrightness && settings.glowsOnDark }
    /// Seconds a press stays in the picture.
    private var eventLife: Double { drawsPatches ? lifetime * StudioSettings.patchShare : lifetime }

    init(connection: KeyboardConnection, settings: StudioSettings, painted: [String: RGB]) {
        self.connection = connection
        self.settings = settings
        self.painted = painted
    }

    // Slider positions (0...1) to real units.
    private var travelSpeed: Double { 4 + settings.speed * 22 }              // key widths per second
    private var ringThickness: Double { 0.35 + settings.size * 1.9 }          // key widths
    private var glowRadius: Double { settings.isSoft ? 1.0 : 0.28 + settings.size * 2.6 }   // key widths; the keyboard's own glow has one size
    private var lifetime: Double { 0.35 + settings.fade * 2.9 }               // seconds

    /// Starts drawing. Returns whether key presses are being heard; false means macOS has not
    /// allowed it yet (the base layer still shows, and calling this again later completes it).
    @discardableResult
    func start() -> Bool {
        isRunning = true
        monitor.onPress = { [weak self] id in
            guard let self else { return }
            self.pressesHeard += 1
            if self.shown == nil { self.animateIfNeeded() }   // the key that woke the keyboard brings the picture back
            self.press(id)
        }
        isListening = monitor.start()
        redraw()
        return isListening
    }

    func stop() {
        isRunning = false
        isListening = false
        monitor.stop()
        loop?.cancel()
        loop = nil
        events = []
        shown = nil
    }

    /// Starts a reaction at a key. Called for real presses, the preview, and the demo.
    func press(_ id: String) {
        guard isRunning, settings.reactsToPresses, let key = KeyMap.byID[id] else { return }
        let color: RGB
        switch settings.colorMode {
        case .fixed: color = settings.reactionColor
        case .random: color = RGB(hue: Double.random(in: 0..<1), saturation: 1)
        case .cycle:
            color = RGB(hue: cycleHue, saturation: 1)
            cycleHue = (cycleHue + 0.11).truncatingRemainder(dividingBy: 1)
        }
        events.append(Event(x: key.x + key.width / 2, y: Double(key.row) + 0.5, start: ProcessInfo.processInfo.systemUptime, color: color, spare: max(0, key.width - 1) / 2))
        if events.count > Self.maxEvents { events.removeFirst(events.count - Self.maxEvents) }
        if pressWaiting == nil { pressWaiting = ProcessInfo.processInfo.systemUptime }
        animateIfNeeded()
    }

    /// Sends the whole picture again, for when the keyboard dropped it.
    func redraw() {
        shown = nil
        wantsWholePicture = true   // a frame may be on its way out right now and would otherwise count as shown
        changed()
    }

    private func changed() {
        revision += 1
        animateIfNeeded()
    }

    /// The keyboard stopped answering (asleep, switched off, out of range): what was on the keys is gone,
    /// and the next key press heard from it should bring the picture back.
    func pictureLost() {
        shown = nil
    }

    /// The resting picture, for when something else needs to put it back.
    var restFrame: [[RGB]] { KeyMap.frame(StudioRenderer.baseColors(settings, painted: painted)) }

    private func animateIfNeeded() {
        guard isRunning, loop == nil else { return }
        loop = Task { await animate() }
    }

    private func animate() async {
        // A menu bar app is a background app, and macOS slows its timers down; ask for normal timing
        // while something is moving. This does not keep the Mac awake.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Animating keyboard lighting")
        defer {
            ProcessInfo.processInfo.endActivity(activity)
            loop = nil
        }
        // Looking for the cable costs a device scan, so it is done once per run of frames. When the
        // cable goes in or out mid-run the frames fail, and the model's periodic check restarts the run.
        let looking = ProcessInfo.processInfo.systemUptime
        let keyboard = connection.current
        lastCableCheck = (ProcessInfo.processInfo.systemUptime - looking) * 1000
        if keyboard.transport != shownOver {
            shown = nil
            shownOver = keyboard.transport
        }
        oneBrightness = keyboard.sharesOneBrightness
        var failures = 0
        while isRunning, !Task.isCancelled {
            if wantsWholePicture {
                wantsWholePicture = false
                shown = nil
            }
            let drawing = revision
            let now = ProcessInfo.processInfo.systemUptime
            let life = eventLife
            events.removeAll { now - $0.start > life }
            let colors = render(at: now)
            let rows = KeyMap.frame(colors)
            onFrame?(colors)
            let before = shown
            do {
                if let shown {
                    self.shown = try await keyboard.updateFrame(rows, previous: shown)
                } else {
                    try await keyboard.showFrame(rows)
                    shown = rows
                }
                if shown != before {   // a pass that found nothing to send is not a frame
                    framesSent += 1
                    if let pressed = pressWaiting {
                        pressDelays.append((ProcessInfo.processInfo.systemUptime - pressed) * 1000)
                        if pressDelays.count > 200 { pressDelays.removeFirst(pressDelays.count - 200) }
                        pressWaiting = nil
                    }
                }
                failures = 0
            } catch {
                shown = nil
                pressWaiting = nil   // that press never lit anything; it must not count as a slow one later
                framesFailed += 1
                lastFailure = "\(error)"
                failures += 1
                // Twice more in case it was a hiccup; then it is unplugged or asleep, and the model's
                // periodic check brings the picture back.
                if failures >= 3 { return }
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            let settled = shown == rows
            if settled, events.isEmpty, !settings.baseIsMoving, revision == drawing { return }
            // Key reactions want every frame they can get; a slow breath looks the same at a gentler pace.
            let rest = events.isEmpty ? keyboard.restWhileDrifting : keyboard.restWhileReacting
            await keyboard.rest(rest)
        }
    }

    /// How strongly one event lights a key at `distance` (dx, dy in key widths), 0...1.
    /// `half` is half the width of the key being lit.
    private func weight(of event: Event, dx: Double, dy: Double, half: Double, now: TimeInterval) -> Double {
        let age = now - event.start
        let fade = max(0, 1 - age / lifetime)
        let thickness = ringThickness
        let shape: Double
        switch settings.reaction {
        case .none:
            return 0
        case .ripple:      // a ring travelling outward
            let offset = (dx * dx + dy * dy).squareRoot() - travelSpeed * age
            shape = exp(-(offset * offset) / (2 * thickness * thickness))
        case .flash:       // the key and its neighbours light up and fade back
            shape = exp(-(dx * dx + dy * dy) / (2 * glowRadius * glowRadius))
        case .sweep:       // two vertical bars racing left and right
            let offset = abs(dx) - travelSpeed * age
            shape = exp(-(offset * offset) / (2 * thickness * thickness))
        case .cross:       // four arms running out along the pressed key's row and column
            let along: Double
            if abs(dy) < 0.5 {
                along = abs(dx)
            } else if abs(dx) <= half + event.spare + 0.1 {   // rows are staggered: any key over or under the pressed one
                along = abs(dy)
            } else {
                return 0
            }
            let offset = along - travelSpeed * age
            shape = exp(-(offset * offset) / (2 * thickness * thickness))
        }
        return shape * fade * fade * settings.strength
    }

    private func render(at now: TimeInterval) -> [String: RGB] {
        if drawsPatches {
            return StudioRenderer.patches(settings, presses: events.map { StudioRenderer.Press(x: $0.x, y: $0.y, spare: $0.spare, age: now - $0.start, color: $0.color) }, lifetime: lifetime)
        }
        var colors = StudioRenderer.baseColors(settings, painted: painted, level: settings.level(at: now), shift: settings.rainbowShift(at: now))
        guard !events.isEmpty else { return colors }
        for key in KeyMap.keys {
            let x = key.x + key.width / 2
            let y = Double(key.row) + 0.5
            var total = 0.0
            var red = 0.0, green = 0.0, blue = 0.0
            for event in events {
                let w = weight(of: event, dx: x - event.x, dy: y - event.y, half: key.width / 2, now: now)
                guard w > 0.002 else { continue }
                total += w
                red += w * Double(event.color.r)
                green += w * Double(event.color.g)
                blue += w * Double(event.color.b)
            }
            guard total > 0 else { continue }
            // Overlapping reactions blend into each other, then sit on top of the base by their combined strength.
            let cover = min(total, 1)
            let base = colors[key.id] ?? .black
            func mix(_ baseChannel: UInt8, _ sum: Double) -> UInt8 {
                UInt8(min(255, (Double(baseChannel) * (1 - cover) + (sum / total) * cover).rounded()))
            }
            colors[key.id] = RGB(r: mix(base.r, red), g: mix(base.g, green), b: mix(base.b, blue))
        }
        return colors
    }
}
