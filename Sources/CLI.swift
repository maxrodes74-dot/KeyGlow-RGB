import Foundation

let usage = """
rgb - control the keyboard (Keychron Q1 Ultra 8K or Razer Reclusa), no vendor software needed

  rgb solid <color>                 one fixed color              rgb solid blue
  rgb reactive <color> [speed 1-4]  keys light up as you type    rgb reactive red 2
  rgb breathe [color] [color]       slow pulse (no color = random)
  rgb starlight [color] [color]     random twinkling keys
  rgb spectrum                      slowly runs through all colors
  rgb wave [reverse]                rainbow wave
  rgb off                           lights off

The look: layered lighting drawn by the menu bar app, which must be running (USB or Bluetooth)
  rgb base <color|rainbow|painted|off>         what the keys show at rest
  rgb base breathe <low%> <high%> | steady     make the base swell between two brightness levels, or hold still
  rgb base <effect> [speed 0-100]              one of the Keychron's own animations:
                                    wave, rise, cycle, chevron, rings, twinrings, pinwheel, spiral, beacon, spin, swirl, confetti, sparkle, heatmap, rain
  rgb ripple|flash|sweep|cross [color|random|none]   what a key press does (flash is the panel's Glow); add demo to play a few
  rgb ripple|flash|cross ... soft|sharp   soft: the Keychron's own effect, each key fading by itself (needs rgb base off)
  rgb paint <color> <keys...>       color individual keys for the painted base   rgb paint red wasd
                                    keys: w, esc, space, enter, left…  groups: all, letters, numbers, wasd, arrows, mods, nav
  rgb status                        what the menu bar app is doing: drawing, key presses heard, frames sent

  rgb brightness <0-100>            overall brightness
  rgb sleep <1-15>                  minutes idle before the keyboard sleeps (Keychron: before its lights go out)
  rgb actuation <0.1-4.0>           mm a key travels before it registers (Razer on its USB cable only)
  rgb info                          show current state
  rgb battery                       battery level (a Keychron reports it only while it also has a Bluetooth link to this Mac)

Colors: a name (red, green, blue, white, yellow, cyan, magenta, purple, orange,
pink, teal, amber, warm, ice), a hex value (#1e90ff) or r,g,b (30,144,255).

A Keychron takes commands over its cable or 2.4 GHz receiver, not over Bluetooth; there it shows the look stored in it.

Advanced (add -v to see the bytes). Keychron, lighting and sleep-timer requests only:
  rgb kc <hex bytes> [more requests...]      rgb kc 080302   (which effect is showing)
Razer over Bluetooth:
  rgb raw <8 hex digits key> [hex payload]
  rgb scan <class hex> [2 arg bytes hex]     read-only list of the settings the keyboard answers
"""

private func parseHex(_ text: String) -> [UInt8]? {
    let digits = text.replacingOccurrences(of: " ", with: "")
    guard digits.count % 2 == 0 else { return nil }
    var out: [UInt8] = []
    var index = digits.startIndex
    while index < digits.endIndex {
        let next = digits.index(index, offsetBy: 2)
        guard let byte = UInt8(digits[index..<next], radix: 16) else { return nil }
        out.append(byte)
        index = next
    }
    return out
}

private func colors(_ args: ArraySlice<String>) throws -> [RGB] {
    try args.map { text in
        guard let color = RGB(text) else { throw RGBError("'\(text)' is not a color I recognise. Try a name like blue or a hex value like #1e90ff.") }
        return color
    }
}

private func percent(_ level: UInt8) -> Int { Int((Double(level) / 2.55).rounded()) }

/// Runs one command and returns its exit code. A standalone run makes its own connection
/// and prints; the menu bar app passes its connection and collects the text to send back.
@MainActor
func runCLI(
    _ arguments: [String],
    connection shared: KeyboardConnection? = nil,
    out print: @escaping (String) -> Void = { Swift.print($0) },
    err: @escaping (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
) async -> Int32 {
    var args = arguments
    let verbose = args.contains("-v")
    args.removeAll { $0 == "-v" }
    guard let command = args.first, command != "help", command != "--help", command != "-h" else {
        print(usage)
        return 0
    }
    let rest = args.dropFirst()

    do {
        // Validate the command before touching the keyboard.
        var effect: Effect?
        var brightness: UInt8?
        var sleepSeconds: Int?
        var actuation: Double?
        var paint: (color: RGB, keys: [String])?
        switch command {
        case "off": effect = .off
        case "solid", "static", "color", "colour":
            guard let color = try colors(rest.prefix(1)).first else { throw RGBError("Which color? For example: rgb solid blue") }
            effect = .solid(color)
        case "reactive", "keypress":
            let speedArg = rest.dropFirst().first.flatMap { UInt8($0) }
            guard let color = try colors(rest.prefix(1)).first else { throw RGBError("Which color? For example: rgb reactive red") }
            effect = .reactive(color, speed: speedArg ?? 2)
        case "breathe", "breathing": effect = .breathe(try colors(rest.prefix(2)))
        case "starlight": effect = .starlight(try colors(rest.prefix(2)), speed: 2)
        case "spectrum", "cycle": effect = .spectrum
        case "wave": effect = .wave(reversed: rest.first == "reverse")
        case "brightness":
            guard let text = rest.first, let value = Int(text), (0...100).contains(value) else { throw RGBError("Brightness is a number from 0 to 100.") }
            brightness = UInt8((Double(value) * 2.55).rounded())
        case "sleep":
            guard let text = rest.first, let minutes = Int(text), (1...15).contains(minutes) else { throw RGBError("Sleep is a number of minutes from 1 to 15.") }
            sleepSeconds = minutes * 60
        case "actuation":
            guard let text = rest.first, let value = Double(text), WiredKeyboard.actuationRange.contains(value) else {
                throw RGBError("Actuation is a depth in mm from 0.1 to 4.0, for example: rgb actuation 3.2")
            }
            actuation = (value * 10).rounded() / 10
        case "paint":
            guard let color = try colors(rest.prefix(1)).first else { throw RGBError("Which color? For example: rgb paint red wasd") }
            let keys = try KeyMap.resolve(Array(rest.dropFirst()))
            guard !keys.isEmpty else { throw RGBError("Which keys? For example: rgb paint red wasd, or rgb paint blue all") }
            paint = (color, keys)
        case "ripple", "flash", "sweep", "cross", "base", "status":
            // Reaches here only when the menu bar app is not running; it handles these commands itself.
            throw RGBError("The look is drawn by the menu bar app, which is not running. Open RzerRGB.app, then run this again.")
        case "info", "battery", "raw", "scan", "kc": break
        default: throw RGBError("Unknown command '\(command)'.\n\n\(usage)")
        }

        let connection = shared ?? KeyboardConnection()

        if command == "kc" {
            // One request to a Keychron keyboard, e.g. `rgb kc 080302` (which effect is showing). Several run back to back.
            // `rgb kc @8 <request> <times>` sends one request repeatedly with that many ms between, and times each.
            if let gapText = rest.first, gapText.hasPrefix("@"), let gap = Double(gapText.dropFirst()),
               let bytes = rest.dropFirst().first.flatMap(parseHex), let times = rest.dropFirst(2).first.flatMap({ Int($0) }) {
                var taken: [Double] = []
                for _ in 0..<times {
                    let began = ProcessInfo.processInfo.systemUptime
                    _ = try await connection.keychron.exchange([bytes])
                    taken.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
                    try? await Task.sleep(nanoseconds: UInt64(gap * 1e6))
                }
                taken.sort()
                print(String(format: "%d requests %g ms apart: fastest %.1f, median %.1f, slowest %.1f ms", times, gap, taken[0], taken[times / 2], taken[times - 1]))
                return 0
            }
            let requests = try rest.map { text -> [UInt8] in
                guard let bytes = parseHex(text), !bytes.isEmpty else { throw RGBError("kc needs hex bytes, e.g. rgb kc 080302") }
                return bytes
            }
            guard !requests.isEmpty else { throw RGBError("kc needs hex bytes, e.g. rgb kc 080302") }
            let started = ProcessInfo.processInfo.systemUptime
            let replies = try await connection.keychron.exchange(requests)
            let took = (ProcessInfo.processInfo.systemUptime - started) * 1000
            for reply in replies { print(hex(reply)) }
            if verbose { print(String(format: "%d requests in %.1f ms", requests.count, took)) }
            return 0
        }

        if command == "raw" || command == "scan" {
            let link = connection.ble
            link.trace = verbose ? err : nil
            defer { link.trace = nil }
            try await link.connect()

            if command == "raw" {
                guard let keyText = rest.first, let key = parseHex(keyText), key.count == 4 else { throw RGBError("raw needs a 4-byte key, e.g. rgb raw 10800001") }
                let payload = try rest.dropFirst().first.map { text -> [UInt8] in
                    guard let bytes = parseHex(text) else { throw RGBError("The payload must be hex bytes.") }
                    return bytes
                } ?? []
                if let times = rest.dropFirst(2).first.flatMap({ Int($0) }), times > 0 {
                    // Timing: the same request `times` times over, each waiting for its answer.
                    var statuses: [UInt8: Int] = [:]
                    let started = ProcessInfo.processInfo.systemUptime
                    for _ in 0..<times { statuses[try await link.burst([(key: key, payload: payload)]).first ?? 0, default: 0] += 1 }
                    let each = (ProcessInfo.processInfo.systemUptime - started) * 1000 / Double(times)
                    print(String(format: "%d requests of %d payload bytes: %.1f ms each, statuses ", times, payload.count, each)
                        + statuses.sorted { $0.key < $1.key }.map { String(format: "0x%02x x%d", $0.key, $0.value) }.joined(separator: ", "))
                    return 0
                }
                let response = try await link.request(key, payload: payload)
                print("status=0x\(String(format: "%02x", response.status)) payload[\(response.payload.count)]: \(hex(response.payload))")
                return response.ok ? 0 : 1
            }

            // Read-only discovery: asks every "get" command (0x80...0xBF) in one class and lists the ones that answer.
            guard let classText = rest.first, let cls = UInt8(classText, radix: 16) else { throw RGBError("scan needs a class byte in hex, e.g. rgb scan 08 0100") }
            let scanArgs = rest.dropFirst().first.flatMap(parseHex) ?? [0, 0]
            guard scanArgs.count == 2 else { throw RGBError("scan arguments are two hex bytes, e.g. 0100") }
            var refused: [UInt8: Int] = [:]
            var silent = 0
            for cmd in UInt8(0x80)...UInt8(0xBF) {
                do {
                    let response = try await link.request([cls, cmd] + scanArgs, timeout: 0.6)
                    if response.ok {
                        print(String(format: "%02x %02x %02x %02x -> [%d] ", cls, cmd, scanArgs[0], scanArgs[1], response.payload.count) + hex(response.payload))
                    } else {
                        refused[response.status, default: 0] += 1
                    }
                } catch {
                    silent += 1
                }
            }
            let summary = refused.sorted { $0.key < $1.key }.map { String(format: "status 0x%02x x%d", $0.key, $0.value) }.joined(separator: ", ")
            print(String(format: "class %02x: refused (%@), no reply x%d", cls, summary, silent))
            return 0
        }

        let keyboard = connection.current
        if verbose, keyboard.transport == "Bluetooth" { connection.ble.trace = err }
        defer { connection.ble.trace = nil }

        if let sleepSeconds {
            try await keyboard.setSleepTimeout(sleepSeconds)
            print("\(keyboard.name): sleeps after \(try await keyboard.sleepTimeout() / 60) min idle")
            return 0
        }

        if let actuation {
            let count = try await keyboard.setActuation(actuation) { _ in }
            let now = try await keyboard.actuation()
            print("\(keyboard.name): actuation \(String(format: "%.1f", now)) mm (\(count) keys checked)")
            return 0
        }

        if let paint {
            var layout = PerKeyStore.colors
            for key in paint.keys { layout[key] = paint.color }
            PerKeyStore.colors = layout
            var settings = StudioSettings.load()
            settings.base = .painted
            settings.save()
            PerKeyStore.mode = .studio
            try await keyboard.showFrame(KeyMap.frame(StudioRenderer.baseColors(settings, painted: layout)))
            let count = Set(paint.keys).count
            print("\(keyboard.name): \(count) \(count == 1 ? "key" : "keys") painted \(paint.color.hexString)")
            return 0
        }

        if command == "battery" {
            if let battery = try? await keyboard.batteryPercent() {
                print("battery: \(battery)%")
                return 0
            }
            // A Keychron tells its level over Bluetooth only, whatever else it is connected by.
            guard keyboard is KeychronKeyboard || keyboard is UnreachableKeyboard else { throw RGBError("The keyboard did not report its battery.") }
            let report = await BluetoothBattery(names: ["keychron"], vendorID: KeychronHID.vendorID).read()
            guard report.level != nil else { throw RGBError("no battery level: \(report.state).") }
            print("battery: \(report.state)")
            return 0
        }

        if command == "info" {
            let state = try await keyboard.effect()
            let level = try await keyboard.brightness()
            print("\(keyboard.name) (\(keyboard.transport))")
            if let battery = try await keyboard.batteryPercent() { print("battery: \(battery)%") }
            print("sleeps after: \(try await keyboard.sleepTimeout() / 60) min idle")
            let settings = StudioSettings.load()
            let inStudio = state.first == 0x08 && PerKeyStore.mode == .studio
            let lighting = inStudio ? "studio (base \(settings.base.rawValue)\(settings.breathe ? ", breathing" : ""), on keypress \(settings.reaction.rawValue))" : Effect.describe(payload: state)
            print("lighting: \(lighting), brightness \(percent(level))%")
            if keyboard.supportsActuation {
                print("actuation: \(String(format: "%.1f", try await keyboard.actuation())) mm")
            } else if KeyMap.layout.name == KeyLayout.reclusa.name {
                print("actuation: only readable over the USB cable")
            }
            return 0
        }

        if let effect {
            PerKeyStore.mode = .none   // a built-in effect replaces the per-key layout
            try await keyboard.setLiveEffect(effect)
            try await keyboard.saveEffect(effect)
        }
        if let brightness { try await keyboard.setBrightness(brightness) }
        // Read back so the user sees what the keyboard actually accepted.
        let state = try await keyboard.effect()
        let stored = try await keyboard.storedEffect()
        let level = try await keyboard.brightness()
        print("\(keyboard.name): \(Effect.describe(payload: state)), brightness \(percent(level))%")
        if stored.prefix(1) != state.prefix(1) {
            print("note: the keyboard's memory still holds '\(Effect.describe(payload: stored))', so it may revert after sleep.")
        }
        return 0
    } catch {
        err("rgb: \(error)")
        return 1
    }
}
