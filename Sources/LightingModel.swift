import AppKit
import Foundation
import ServiceManagement

/// How the keys look at rest, as the panel offers it.
enum KeysStyle: String, CaseIterable, Identifiable {
    case solid, breathe, rainbow, paint, effects, off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .solid: return "Solid"
        case .breathe: return "Breathe"
        case .rainbow: return "Rainbow"
        case .paint: return "Paint"
        case .effects: return "Effects"
        case .off: return "Off"
        }
    }

    var symbol: String {
        switch self {
        case .solid: return "circle.fill"
        case .breathe: return "wind"
        case .rainbow: return "rainbow"
        case .paint: return "paintbrush.pointed.fill"
        case .effects: return "wand.and.stars"
        case .off: return "moon.fill"
        }
    }

    var usesColor: Bool { self == .solid || self == .breathe || self == .paint }
}

extension StudioSettings.Reaction {
    var title: String {
        switch self {
        case .none: return "Nothing"
        case .flash: return "Glow"
        case .ripple: return "Ripple"
        case .sweep: return "Sweep"
        case .cross: return "Cross"
        }
    }

    var symbol: String {
        switch self {
        case .none: return "minus"
        case .flash: return "sparkle"
        case .ripple: return "dot.radiowaves.left.and.right"
        case .sweep: return "arrow.left.and.right"
        case .cross: return "plus"
        }
    }

    /// Order shown in the panel.
    static let choices: [StudioSettings.Reaction] = [.none, .flash, .ripple, .sweep, .cross]
}

/// State behind the menu bar panel: one "look" (how the keys rest, what a press does).
///
/// The app draws the look itself, key by key, over the cable and over Bluetooth alike (Bluetooth
/// carries fewer frames a second). With the app closed the keyboard shows the nearest effect it
/// can run alone, which the app keeps stored in the keyboard's memory.
@MainActor
final class LightingModel: ObservableObject {
    static let shared = LightingModel()
    /// Set by `--demo`: the app runs with a made-up keyboard, sends nothing and stores nothing.
    nonisolated(unsafe) static var demo = false
    static let sleepChoices = [1, 2, 5, 10, 15]

    @Published var look = StudioSettings.load()
    /// The painted layout, by key id.
    @Published var keyColors: [String: RGB] = PerKeyStore.colors
    /// The frame being drawn right now, while the panel is open.
    @Published var liveColors: [String: RGB]?
    /// An effect the keyboard is running that did not come from the look (set from the command line or the keyboard itself).
    @Published var outsideEffect: Effect?
    /// True when a press effect is on but macOS has not yet allowed the app to see key presses.
    @Published var needsKeyAccess = false

    @Published var brightness = 60.0
    @Published var sleepMinutes = 15
    /// Millimetres of travel before a key registers. Only readable over the cable, so the last value
    /// read is remembered and shown (greyed out) over Bluetooth.
    @Published var actuation: Double = UserDefaults.standard.object(forKey: "lastActuation") as? Double ?? 1.2 {
        didSet { if canSetActuation { UserDefaults.standard.set(actuation, forKey: "lastActuation") } }
    }
    /// False over Bluetooth, where the keyboard does not expose actuation.
    @Published var canSetActuation = false
    /// 0...1 while every key is being rewritten, nil otherwise.
    @Published var actuationProgress: Double?
    @Published var deviceName = "Keyboard"
    /// Which keyboard's keys the panel is showing.
    @Published var layoutName = KeyMap.layout.name
    /// Only the Razer's switches have an adjustable actuation point.
    var hasActuation: Bool { layoutName == KeyLayout.reclusa.name }
    /// The Keychron runs animations and press effects of its own, in which each key fades by itself.
    var hasOwnEffects: Bool { KeyLayout.named(layoutName)?.isKeychron ?? false }
    /// The choices for how the keys look, for the keyboard in use.
    var keysStyles: [KeysStyle] { KeysStyle.allCases.filter { $0 != .effects || hasOwnEffects } }
    /// "USB" or "Bluetooth" once known.
    @Published var transport = ""
    /// Percent, when the keyboard has told. A Keychron tells only over Bluetooth, so this is nil on its receiver.
    @Published var battery: Int?
    /// On its cable the keyboard runs from the Mac and charges.
    var onCable: Bool { transport == "USB" }
    /// True for a keyboard whose battery level only ever arrives over Bluetooth.
    @Published var batteryNeedsBluetooth = false
    @Published var batteryInMenuBar = UserDefaults.standard.object(forKey: "batteryInMenuBar") as? Bool ?? true {
        didSet { if !Self.demo { UserDefaults.standard.set(batteryInMenuBar, forKey: "batteryInMenuBar") } }
    }
    /// Text for the menu bar, next to the icon: the level when asked for, and always once it runs low.
    var menuBarBattery: String? {
        guard let battery, batteryInMenuBar || batteryIsLow else { return nil }
        return "\(battery)%"
    }
    var batteryIsLow: Bool { (battery ?? 100) <= 15 && !onCable }
    /// Nothing this app knows is connected, and nothing ever was: a first launch without a keyboard.
    @Published var noKeyboard = false
    @Published var connected = false
    @Published var problem: String?
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled

    private enum Job { case refresh, save, brightness, sleep, actuation, keepAlive }

    private let connection = KeyboardConnection()
    private let bluetoothBattery = BluetoothBattery(names: ["keychron"], vendorID: KeychronHID.vendorID)
    /// The level the keyboard gave through its own commands (a Razer does), and the one read over Bluetooth (a Keychron).
    private var reportedBattery: Int?
    private var bluetoothLevel: Int?
    private var ticks = 0
    private lazy var engine = StudioEngine(connection: connection, settings: look, painted: keyColors)
    /// Only the menu bar app keeps drawing; a one-off command or snapshot must not start listening to keys.
    private var runsEffects = false
    /// Set for layout renders: changes show in the panel but are neither stored nor sent to the keyboard.
    var previewOnly = false
    private var pending: Set<Job> = []
    private var running = false
    private var saveTimer: Task<Void, Never>?
    private var idleTimer: Task<Void, Never>?
    private var panelVisible = false
    private var commandsInFlight = 0

    /// The app is the one drawing the keys, rather than the keyboard running an effect chosen elsewhere.
    private var drawing: Bool { PerKeyStore.mode == .studio }

    /// What the little keyboard in the panel should show.
    var previewColors: [String: RGB] {
        if drawing, outsideEffect == nil {
            return liveColors ?? StudioRenderer.baseColors(look, painted: keyColors)
        }
        return BuiltInPreview.colors(for: outsideEffect ?? look.fallbackEffect(painted: keyColors))
    }

    // MARK: The look

    var keysStyle: KeysStyle {
        get {
            switch look.base {
            case .off: return .off
            case .rainbow: return .rainbow
            case .painted: return .paint
            case .animation: return .effects
            case .solid: return look.breathe ? .breathe : .solid
            }
        }
        set {
            updateLook { look in
                look.breathe = newValue == .breathe
                switch newValue {
                case .solid, .breathe: look.base = .solid
                case .rainbow: look.base = .rainbow
                case .paint: look.base = .painted
                case .effects: look.base = .animation
                case .off: look.base = .off
                }
            }
            if newValue == .paint, keyColors.isEmpty { fillAllKeys() }
        }
    }

    func setReaction(_ reaction: StudioSettings.Reaction) {
        updateLook { $0.reaction = reaction }
    }

    /// Changes the look, remembers it, and shows it at once.
    func updateLook(_ change: (inout StudioSettings) -> Void) {
        change(&look)
        look.baseLevel = 1
        guard !previewOnly else { return }
        look.save()
        outsideEffect = nil
        PerKeyStore.mode = .studio
        apply()
    }

    /// A key was clicked on the panel's keyboard: paint it, or play the press effect from it.
    func keyTapped(_ id: String) {
        if look.base == .painted {
            paint([id])
        } else if runsEffects {
            if PerKeyStore.mode != .studio || outsideEffect != nil { updateLook { _ in } }
            engine.press(id)
        }
    }

    func paint(_ ids: [String]) {
        guard ids.contains(where: { keyColors[$0] != look.baseColor }) else { return }
        for id in ids { keyColors[id] = look.baseColor }
        if !previewOnly { PerKeyStore.colors = keyColors }
        updateLook { _ in }
    }

    func fillAllKeys() {
        paint(KeyMap.keys.map(\.id))
    }

    func clearAllKeys() {
        keyColors = [:]
        if !previewOnly { PerKeyStore.colors = keyColors }
        updateLook { _ in }
    }

    /// Shows the look, and a moment later stores the nearest built-in effect on the keyboard for
    /// when the app is not running.
    private func apply() {
        syncEngine()
        scheduleSave()
    }

    private func scheduleSave() {
        saveTimer?.cancel()
        saveTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_200_000_000)   // not on every tick of a slider
            guard !Task.isCancelled else { return }
            self?.submit(.save)
        }
    }

    private func syncEngine() {
        guard runsEffects, drawing else { return }
        engine.onFrame = { [weak self] colors in
            guard let self, self.panelVisible else { return }
            self.liveColors = colors
        }
        // A Keychron lights its dark keys by itself when they are pressed; tell it how that should look.
        // Its own glow lights the pressed key alone, in one color. So it is the whole reaction only for
        // the smallest glow in a fixed color; a wider glow, or a color per press, the app draws as a
        // patch of keys, and the keyboard's glow just covers the moment before the first frame lands.
        let patch = look.glowsOnDark
        let keyboardAlone = patch && look.colorMode == .fixed && look.patchIsOneKey
        let drawn = patch && !keyboardAlone
        let life = 0.35 + look.fade * 2.9
        var dark = KeychronKeyboard.DarkKeys(
            glows: look.reactsToPresses && (!drawn || look.colorMode == .fixed),
            color: look.colorMode == .fixed ? look.reactionColor : RGB(r: 255, g: 255, b: 255),
            seconds: drawn ? life * StudioSettings.patchShare * 0.9 : life,   // over just before the patch is
            only: keyboardAlone
        )
        if look.isSoft {
            // The keyboard's own glow or ring: every key fades by itself, at the one size the keyboard has.
            dark.glows = true
            dark.only = true
            if look.reaction == .flash {
                dark.effect = KeychronKeyboard.PressEffect.softGlow
            } else {
                dark.effect = look.reaction == .cross ? KeychronKeyboard.PressEffect.cross
                    : look.colorMode == .fixed ? KeychronKeyboard.PressEffect.ring : KeychronKeyboard.PressEffect.rainbowRing
                // The ring moves (speed + 1) / 256 of the keyboard's units a millisecond; a key is about 15 units wide.
                dark.speed = UInt8(min(max((4 + look.speed * 22) * 3.8 - 1, 8), 255))
            }
        }
        connection.keychronKeyboard.darkKeys = dark
        connection.keychronKeyboard.ownAnimation = look.base == .animation
            ? KeychronKeyboard.Animation(effect: UInt8(look.animation.id), color: look.animation.usesColor ? look.baseColor : nil,
                                         speed: UInt8((16 + look.animationSpeed * 239).rounded()))
            : nil
        engine.settings = look
        engine.painted = keyColors
        if !engine.isRunning { engine.start() }
        // The keyboard's own press effects need nothing from macOS.
        needsKeyAccess = look.reactsToPresses && !look.isSoft && !engine.isListening
    }

    /// Asks macOS again for key presses, after the user has allowed it in System Settings.
    func retryKeyAccess() {
        guard runsEffects, drawing else { return }
        engine.stop()
        syncEngine()
    }

    private func stopEngine() {
        needsKeyAccess = false
        liveColors = nil
        if runsEffects, engine.isRunning { engine.stop() }
    }

    /// Keeps the look on the keys: checks every few seconds that it is still showing and sends it
    /// again if the keyboard dropped it (after it slept, or the cable went in or out).
    func startKeepAlive() {
        runsEffects = true
        bluetoothBattery.onChange = { [weak self] level in
            MainActor.assumeIsolated {
                self?.bluetoothLevel = level
                self?.publishBattery()
            }
        }
        // The login item belongs to the copy of the app that registered it; after a move, register this one.
        if UserDefaults.standard.bool(forKey: "openAtLogin"), SMAppService.mainApp.status != .enabled {
            try? SMAppService.mainApp.register()
            openAtLogin = SMAppService.mainApp.status == .enabled
        }
        submit(.keepAlive)   // bring the look back right away at launch
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, PerKeyStore.mode == .studio else { return }
                // Nothing will be drawing once the app is gone.
                let rest = self.engine.restFrame
                self.engine.stop()
                self.connection.restoreSavedEffectNow(self.look.fallbackEffect(painted: self.keyColors), rest: rest)
            }
        }
        Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.submit(.keepAlive)
                self.ticks += 1
                if self.ticks % 3 == 0 { self.checkBattery() }
            }
        }
    }

    /// A Keychron on its receiver at 82%, for `--demo`.
    func startDemo() {
        previewOnly = true
        KeyMap.use(.q1Ultra, remember: false)
        layoutName = KeyMap.layout.name
        deviceName = "Keychron Q1 Ultra 8K"
        transport = "2.4 GHz"
        batteryNeedsBluetooth = true
        battery = 82
        connected = true
    }

    // MARK: Battery

    private func publishBattery() {
        let level = batteryNeedsBluetooth ? bluetoothLevel : reportedBattery
        if battery != level { battery = level }
    }

    /// Asks again for a level that arrives over Bluetooth. The menu bar app only: a one-off command
    /// run from a terminal has no Bluetooth permission of its own.
    private func checkBattery() {
        guard runsEffects, batteryNeedsBluetooth else { return }
        bluetoothBattery.check()
    }

    /// Follows the keyboard in use: which way its battery level comes, and whether there is a keyboard at all.
    private func noteKeyboard(_ keyboard: KeyboardControl) {
        let viaBluetooth = keyboard is KeychronKeyboard || keyboard is UnreachableKeyboard
        guard viaBluetooth != batteryNeedsBluetooth else { return }
        batteryNeedsBluetooth = viaBluetooth
        publishBattery()
        checkBattery()
    }

    // MARK: Keyboard settings

    func setBrightness(_ value: Double) {
        brightness = value
        submit(.brightness)
        // A keyboard that keeps the picture in its memory keeps the brightness with it.
        if drawing, !previewOnly, hasOwnEffects { scheduleSave() }
    }

    func setSleepMinutes(_ value: Int) {
        sleepMinutes = value
        submit(.sleep)
    }

    /// Writes the chosen depth to every key. Takes a few seconds, so the panel calls this
    /// when the slider is released rather than while it moves.
    func applyActuation() {
        guard canSetActuation else { return }
        submit(.actuation)
    }

    func refresh() { submit(.refresh) }

    func setOpenAtLogin(_ enabled: Bool) {
        guard !Self.demo else { return }
        UserDefaults.standard.set(enabled, forKey: "openAtLogin")
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "Could not change the login setting: \(error.localizedDescription)"
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    // MARK: Commands handed over by the `rgb` tool

    /// Runs an `rgb` command on this app's own connection. The command-line tool hands its
    /// work here while the menu bar app is running, because macOS delivers the keyboard's
    /// Bluetooth replies to only one running copy of the app.
    func runCommand(_ arguments: [String]) async -> (out: String, err: String, code: Int32) {
        if let first = arguments.first, ["ripple", "flash", "sweep", "cross", "base"].contains(first) {
            return await lookCommand(first, Array(arguments.dropFirst()))
        }
        if arguments.first == "status" {
            // What the app is doing right now, for checking that drawing and key presses work.
            let before = engine.framesSent
            let sentBefore = connection.keychron.counters
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let keyboard = connection.current
            let sentNow = connection.keychron.counters
            let traffic = keyboard is KeychronKeyboard
                ? String(format: "keychron requests in the last 2 s: %d taking %.0f ms in all; %d repeated since launch\n", sentNow.requests - sentBefore.requests, (sentNow.seconds - sentBefore.seconds) * 1000, sentNow.repeated)
                : ""
            // `rgb status keys` also asks the keyboard what it is showing, without redrawing anything.
            var onKeys = ""
            if arguments.contains("keys") {
                let showing = try? await keyboard.effect().first
                onKeys = "keys show: \(showing == 0x08 ? "the app's picture" : showing == nil ? "unknown (no answer)" : "the keyboard's own effect")\n"
            }
            let recent = engine.pressDelays.suffix(arguments.contains("last6") ? 6 : 200).sorted()
            let delays = recent.isEmpty ? "press to light: nothing measured yet"
                : String(format: "press to light: median %.0f ms, slowest %.0f ms over %d presses; looking for the cable took %.1f ms", recent[recent.count / 2], recent[recent.count - 1], recent.count, engine.lastCableCheck)
            return ("\(keyboard.transport): \(drawing ? "the app is drawing the keys" : "the keyboard is running its own effect"), "
                + "engine \(engine.isRunning ? "running" : "stopped"), key presses \(engine.isListening ? "heard: \(engine.pressesHeard)" : engine.isRunning ? "not allowed by macOS" : "not listened for"), "
                + "\(engine.framesSent - before) frames in the last 2 s, \(engine.framesFailed) failed since launch"
                + "\(engine.lastFailure.map { " (last: \($0))" } ?? "")\(problem.map { ", problem: \($0)" } ?? "")\n"
                + delays + "\n" + traffic + onKeys, "", 0)
        }
        if arguments.first == "battery", batteryNeedsBluetooth {
            // Asked afresh, with the reason when there is no level to give.
            let report = await bluetoothBattery.read()
            return report.level == nil ? ("", "rgb: no battery level: \(report.state).\n", 1) : ("battery: \(report.state)\n", "", 0)
        }
        idleTimer?.cancel()
        commandsInFlight += 1
        var out = "", err = ""
        let code = await runCLI(arguments, connection: connection, out: { out += $0 + "\n" }, err: { err += $0 + "\n" })
        commandsInFlight -= 1
        if arguments.first == "info", code == 0, batteryNeedsBluetooth, let battery { out += "battery: \(battery)% (read over Bluetooth)\n" }
        // The command may have painted keys or chosen one of the keyboard's own effects; follow what it stored.
        look = StudioSettings.load()
        keyColors = PerKeyStore.colors
        if drawing { syncEngine() } else { stopEngine() }
        refresh()
        return (out, err, code)
    }

    /// `rgb ripple|flash|sweep [color|random|none] [demo]`, `rgb base <color|rainbow|painted|off>`,
    /// `rgb base breathe <low%> <high%>` and `rgb base steady`.
    private func lookCommand(_ command: String, _ arguments: [String]) async -> (out: String, err: String, code: Int32) {
        let demo = arguments.contains("demo")
        let words = ["demo", "soft", "sharp"]
        let choice = arguments.first { !words.contains($0.lowercased()) }?.lowercased()
        let edge = arguments.map { $0.lowercased() }.last { $0 == "soft" || $0 == "sharp" }
        var failure: String?
        updateLook { look in
            if command == "base" {
                switch choice {
                case "rainbow": look.base = .rainbow; look.breathe = false
                case "painted": look.base = .painted; look.breathe = false
                case "off", "none": look.base = .off
                case "steady": look.breathe = false
                case let text? where OwnEffect.named(text) != nil:
                    guard hasOwnEffects else { failure = "This keyboard has no animations of its own."; return }
                    look.base = .animation
                    look.breathe = false
                    look.ownEffect = OwnEffect.named(text)?.id
                    if let speed = arguments.dropFirst().compactMap({ Double($0) }).first {
                        guard (0...100).contains(speed) else { failure = "The speed is a number from 0 to 100."; return }
                        look.ownSpeed = speed / 100
                    }
                case "breathe":
                    let levels = arguments.dropFirst().compactMap { Double($0) }
                    guard levels.count == 2, levels.allSatisfy({ (0...100).contains($0) }) else {
                        failure = "breathe needs a low and a high brightness, for example: rgb base breathe 10 90"
                        return
                    }
                    look.base = look.base == .off || look.base == .animation ? .solid : look.base
                    look.breathe = true
                    look.breatheLow = min(levels[0], levels[1]) / 100
                    look.breatheHigh = max(levels[0], levels[1]) / 100
                case let text?:
                    guard let color = RGB(text) else { failure = "'\(text)' is not a color I recognise."; return }
                    look.base = .solid
                    look.baseColor = color
                case nil: failure = "Which base? A color, rainbow, painted, off, breathe <low> <high> or steady."
                }
            } else {
                switch choice {
                case "none", "off":   // "none" is also a name for black; here it means no press effect
                    look.reaction = .none
                    return
                case "random": look.colorMode = .random
                case let text?:
                    guard let color = RGB(text) else { failure = "'\(text)' is not a color I recognise. Use a color, random or none."; return }
                    look.colorMode = .fixed
                    look.reactionColor = color
                case nil: break
                }
                look.reaction = StudioSettings.Reaction(rawValue: command) ?? .ripple
                if let edge {
                    guard edge == "sharp" || (hasOwnEffects && look.canBeSoft) else {
                        failure = "soft is the keyboard's own glow or ripple: it needs a keyboard that has one, and the keys off at rest (rgb base off)."
                        return
                    }
                    look.soft = edge == "soft"
                }
            }
        }
        if let failure { return ("", "rgb: \(failure)\n", 1) }

        let keys = look.base == .animation ? "\(look.animation.name.lowercased()) (the keyboard's own, speed \(Int((look.animationSpeed * 100).rounded())))"
            : "\(keysStyle.title.lowercased())\(keysStyle.usesColor ? " " + look.baseColor.hexString : "")"
        let pressed = !look.reactsToPresses ? "nothing"
            : "\(look.reaction.title.lowercased()) (\(look.colorMode == .fixed ? look.reactionColor.hexString : "random colors")\(look.isSoft ? ", soft" : ""))"
        var out = "keys: \(keys), when pressed: \(pressed)\n"
        if needsKeyAccess { out += "macOS has not allowed KeyGlow RGB to see key presses yet: System Settings > Privacy & Security > Input Monitoring.\n" }
        if look.baseIsMoving {
            let before = engine.framesSent
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            out += "moving base: \(engine.framesSent - before) frames in 2 s\n"
        }
        if demo, look.reactsToPresses {
            let before = engine.framesSent
            let started = ProcessInfo.processInfo.systemUptime
            for key in ["f", "j", "space", "esc", "right", "g"] {
                engine.press(key)
                try? await Task.sleep(nanoseconds: 450_000_000)
            }
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            out += String(format: "demo: 6 presses, %d frames in %.1f s\n", engine.framesSent - before, ProcessInfo.processInfo.systemUptime - started)
        }
        return (out, "", 0)
    }

    func panelOpened() {
        panelVisible = true
        refresh()
        checkBattery()
    }

    func panelClosed() {
        panelVisible = false
        liveColors = nil
        releaseWhenIdle()
    }

    // MARK: Talking to the keyboard, one job at a time

    private func submit(_ job: Job) {
        guard !Self.demo else { return }
        idleTimer?.cancel()
        pending.insert(job)
        guard !running else { return }
        running = true
        Task { await run() }
    }

    /// Lets go of the Bluetooth link when the app has no use for it: at once when the panel is
    /// closed, after a short pause while it is open (so slider drags stay responsive). While the
    /// app is drawing the keys it keeps the link, so a key press lights up without a reconnect.
    private func releaseWhenIdle() {
        idleTimer?.cancel()
        guard !running, commandsInFlight == 0, !(runsEffects && drawing) else { return }
        if !panelVisible {
            connection.ble.disconnect()
            return
        }
        idleTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled, let self, !self.running, self.commandsInFlight == 0, !(self.runsEffects && self.drawing) else { return }
            self.connection.ble.disconnect()
        }
    }

    private func run() async {
        defer {
            running = false
            releaseWhenIdle()
        }
        while !pending.isEmpty {
            // Chosen per job, so plugging or unplugging the cable is picked up straight away.
            let keyboard = connection.current
            noteKeyboard(keyboard)
            do {
                if layoutName != KeyMap.layout.name {
                    // A different keyboard than last time: its keys, and a fresh picture for them.
                    layoutName = KeyMap.layout.name
                    liveColors = nil
                    if runsEffects, engine.isRunning { engine.redraw() }
                }
                let fallback = look.fallbackEffect(painted: keyColors)

                if pending.remove(.save) != nil {
                    guard drawing else { continue }
                    if try await keyboard.storePicture(engine.restFrame, breathePeriod: look.breathe && look.base != .off ? look.breathePeriod : nil) {
                        // The keyboard holds the resting picture itself; nothing else to store.
                    } else {
                        try await keyboard.saveEffect(fallback)
                        // Storing an effect must not knock the drawn picture off the keys; put it back if it did.
                        if runsEffects, engine.isRunning, try await keyboard.effect().first != 0x08 { engine.redraw() }
                    }
                } else if pending.remove(.brightness) != nil {
                    try await keyboard.setBrightness(UInt8((brightness * 2.55).rounded()))
                } else if pending.remove(.sleep) != nil {
                    try await keyboard.setSleepTimeout(sleepMinutes * 60)
                } else if pending.remove(.actuation) != nil {
                    actuationProgress = 0
                    defer { actuationProgress = nil }
                    _ = try await keyboard.setActuation(actuation) { [weak self] fraction in self?.actuationProgress = fraction }
                    actuation = try await keyboard.actuation()
                } else if pending.remove(.keepAlive) != nil {
                    guard drawing else {
                        if runsEffects, engine.isRunning { stopEngine() }   // a command chose one of the keyboard's own effects
                        continue
                    }
                    // Started even when the keyboard is asleep, so the key press that wakes it is heard.
                    let wasRunning = engine.isRunning
                    if !wasRunning { syncEngine() }
                    let onKeys = try await keyboard.effect().first
                    if wasRunning, onKeys != 0x08 || engine.pictureIsStale {
                        engine.redraw()   // the keyboard dropped the picture (it slept, or the cable went in or out)
                    }
                } else if pending.remove(.refresh) != nil {
                    let shown = Effect(payload: try await keyboard.effect())
                    if drawing {
                        outsideEffect = nil
                        syncEngine()
                        if runsEffects, shown != .perKey { engine.redraw() }
                    } else {
                        stopEngine()
                        // The keyboard is running one of its own effects, chosen from the command line.
                        outsideEffect = shown == .perKey ? nil : shown
                    }
                    let level = try await keyboard.brightness()
                    let sleep = try await keyboard.sleepTimeout()
                    reportedBattery = try await keyboard.batteryPercent()
                    publishBattery()
                    if !pending.contains(.brightness) { brightness = (Double(level) / 2.55).rounded() }
                    if !pending.contains(.sleep) { sleepMinutes = max(1, Int((Double(sleep) / 60).rounded())) }
                    canSetActuation = keyboard.supportsActuation
                    if keyboard.supportsActuation, !pending.contains(.actuation) { actuation = try await keyboard.actuation() }
                }
                deviceName = keyboard.name
                transport = keyboard.transport
                connected = true
                problem = nil
                noKeyboard = false
                UserDefaults.standard.set(true, forKey: KeyboardConnection.seenKey)
            } catch {
                pending.removeAll()
                connected = false
                problem = "\(error)"
                if keyboard is UnreachableKeyboard {
                    // Seen but out of reach: still say which keyboard, and how it is connected.
                    deviceName = keyboard.name
                    transport = keyboard.transport
                }
                noKeyboard = !UserDefaults.standard.bool(forKey: KeyboardConnection.seenKey) && connection.nothingAttached
                if runsEffects, engine.isRunning { engine.pictureLost() }
            }
        }
    }
}

/// A still picture standing in for an effect the keyboard runs by itself.
enum BuiltInPreview {
    static func colors(for effect: Effect) -> [String: RGB] {
        var out: [String: RGB] = [:]
        for (index, key) in KeyMap.keys.enumerated() {
            let position = (key.x + key.width / 2) / KeyMap.unitsWide
            switch effect {
            case .off, .perKey: out[key.id] = .black
            case .solid(let color): out[key.id] = color
            case .breathe(let colors): out[key.id] = (colors.first ?? RGB(r: 255, g: 255, b: 255)).dimmed(0.75)
            case .reactive(let color, _): out[key.id] = ["f", "j", "space"].contains(key.id) ? color : .black
            case .starlight(let colors, _):
                let color = colors.first ?? RGB(r: 255, g: 255, b: 255)
                out[key.id] = (index * 7 + key.row * 3) % 5 == 0 ? color : .black
            case .spectrum: out[key.id] = RGB(hue: 0.55 + position * 0.12, saturation: 0.9)
            case .wave: out[key.id] = RGB(hue: position, saturation: 1)
            }
        }
        return out
    }
}
