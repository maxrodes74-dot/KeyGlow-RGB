import Foundation

struct RGB: Equatable, Hashable, Codable {
    var r: UInt8
    var g: UInt8
    var b: UInt8

    var bytes: [UInt8] { [r, g, b] }
    var hexString: String { String(format: "#%02x%02x%02x", r, g, b) }

    static let named: [String: RGB] = [
        "red": RGB(r: 255, g: 0, b: 0), "green": RGB(r: 0, g: 255, b: 0), "blue": RGB(r: 0, g: 0, b: 255),
        "white": RGB(r: 255, g: 255, b: 255), "yellow": RGB(r: 255, g: 255, b: 0), "cyan": RGB(r: 0, g: 255, b: 255),
        "magenta": RGB(r: 255, g: 0, b: 255), "purple": RGB(r: 128, g: 0, b: 255), "orange": RGB(r: 255, g: 96, b: 0),
        "pink": RGB(r: 255, g: 40, b: 120), "teal": RGB(r: 0, g: 200, b: 160), "amber": RGB(r: 255, g: 160, b: 0),
        "warm": RGB(r: 255, g: 170, b: 90), "ice": RGB(r: 140, g: 200, b: 255),
        "black": RGB(r: 0, g: 0, b: 0), "none": RGB(r: 0, g: 0, b: 0),
    ]

    /// Accepts a color name, `#rrggbb`, `rrggbb`, `rgb` or `r,g,b`.
    init?(_ text: String) {
        let value = text.lowercased().trimmingCharacters(in: .whitespaces)
        if let named = RGB.named[value] { self = named; return }
        let parts = value.split(separator: ",").compactMap { UInt8($0.trimmingCharacters(in: .whitespaces)) }
        if parts.count == 3, value.split(separator: ",").count == 3 { self.init(r: parts[0], g: parts[1], b: parts[2]); return }
        var digits = value.hasPrefix("#") ? String(value.dropFirst()) : value
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        guard digits.count == 6, let number = UInt32(digits, radix: 16) else { return nil }
        self.init(r: UInt8(number >> 16 & 0xFF), g: UInt8(number >> 8 & 0xFF), b: UInt8(number & 0xFF))
    }

    init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// Full-intensity color from hue and saturation (both 0...1). Dimming is the brightness setting's job.
    init(hue: Double, saturation: Double) {
        let h = (hue - hue.rounded(.down)) * 6
        let sector = Int(h) % 6
        let f = h - Double(Int(h))
        let p = 1 - saturation
        let q = 1 - saturation * f
        let t = 1 - saturation * (1 - f)
        let rgb: (Double, Double, Double)
        switch sector {
        case 0: rgb = (1, t, p)
        case 1: rgb = (q, 1, p)
        case 2: rgb = (p, 1, t)
        case 3: rgb = (p, q, 1)
        case 4: rgb = (t, p, 1)
        default: rgb = (1, p, q)
        }
        self.init(r: UInt8((rgb.0 * 255).rounded()), g: UInt8((rgb.1 * 255).rounded()), b: UInt8((rgb.2 * 255).rounded()))
    }

    static let black = RGB(r: 0, g: 0, b: 0)

    /// This color dimmed to `level` (0...1). Squared, because LEDs get bright quickly at low drive levels
    /// and an even-looking fade needs to spend most of its range near the bottom.
    func dimmed(_ level: Double) -> RGB {
        let drive = min(max(level, 0), 1) * min(max(level, 0), 1)
        return RGB(r: UInt8((Double(r) * drive).rounded()), g: UInt8((Double(g) * drive).rounded()), b: UInt8((Double(b) * drive).rounded()))
    }

    /// Hue and saturation, both 0...1.
    var hueSaturation: (hue: Double, saturation: Double) {
        let (rf, gf, bf) = (Double(r) / 255, Double(g) / 255, Double(b) / 255)
        let high = max(rf, gf, bf), low = min(rf, gf, bf), delta = high - low
        guard high > 0, delta > 0 else { return (0, 0) }
        var hue: Double
        if high == rf { hue = (gf - bf) / delta } else if high == gf { hue = 2 + (bf - rf) / delta } else { hue = 4 + (rf - gf) / delta }
        hue /= 6
        if hue < 0 { hue += 1 }
        return (hue, delta / high)
    }
}

/// One of the effects the keyboard runs by itself, with no software in the loop.
enum Effect: Equatable {
    case off
    case solid(RGB)
    case breathe([RGB])           // 0 colors = random, 1 or 2 = fixed
    case spectrum
    case wave(reversed: Bool)
    case reactive(RGB, speed: UInt8)   // lights each key as you press it; speed 1 (short) to 4 (long)
    case starlight([RGB], speed: UInt8) // 0 colors = random; speed 1 (fast) to 3 (slow)
    /// The app's own key-by-key picture. It is sent as a frame, never as one of the built-in effects above.
    case perKey

    /// Effect body as sent over USB: [effect, mode, speed, colorCount, colors...], at least four bytes.
    var body: [UInt8] {
        var body: [UInt8]
        switch self {
        case .off: body = [0x00]
        case .solid(let c): body = [0x01, 0x00, 0x00, 0x01] + c.bytes
        case .breathe(let colors):
            let list = Array(colors.prefix(2))
            body = [0x02, UInt8(list.count), 0x00, UInt8(list.count)] + list.flatMap(\.bytes)
        case .spectrum: body = [0x03]
        case .wave(let reversed): body = [0x04, reversed ? 0x02 : 0x01, 0x28]
        case .reactive(let c, let speed): body = [0x05, 0x00, min(max(speed, 1), 4), 0x01] + c.bytes
        case .starlight(let colors, let speed):
            let list = Array(colors.prefix(2))
            body = [0x07, 0x00, min(max(speed, 1), 3), UInt8(list.count)] + list.flatMap(\.bytes)
        case .perKey: body = [0x08]
        }
        return body + [UInt8](repeating: 0, count: max(0, 4 - body.count))
    }

    /// The same body padded to the fixed ten bytes Bluetooth uses.
    var payload: [UInt8] {
        let body = body
        return body + [UInt8](repeating: 0, count: max(0, 10 - body.count))
    }

    /// Reads an effect body back into an `Effect`. Nil for effects this tool does not know.
    init?(payload: [UInt8]) {
        guard let kind = payload.first else { return nil }
        let count = payload.count > 3 ? min(Int(payload[3]), 2) : 0
        let colors: [RGB] = (0..<count).compactMap { index in
            let offset = 4 + index * 3
            return payload.count >= offset + 3 ? RGB(r: payload[offset], g: payload[offset + 1], b: payload[offset + 2]) : nil
        }
        let speed = payload.count > 2 ? payload[2] : 2
        switch kind {
        case 0x00: self = .off
        case 0x01: self = .solid(colors.first ?? RGB(r: 255, g: 255, b: 255))
        case 0x02: self = .breathe(colors)
        case 0x03: self = .spectrum
        case 0x04: self = .wave(reversed: payload.count > 1 && payload[1] == 0x02)
        case 0x05: self = .reactive(colors.first ?? RGB(r: 255, g: 255, b: 255), speed: speed)
        case 0x07: self = .starlight(colors, speed: speed)
        case 0x08: self = .perKey
        default: return nil
        }
    }

    static func describe(payload: [UInt8]) -> String {
        guard let kind = payload.first else { return "unknown" }
        func color(_ offset: Int) -> String {
            payload.count >= offset + 3 ? RGB(r: payload[offset], g: payload[offset + 1], b: payload[offset + 2]).hexString : "?"
        }
        let count = payload.count > 3 ? Int(payload[3]) : 0
        let colors = (0..<min(count, 2)).map { color(4 + $0 * 3) }.joined(separator: " + ")
        switch kind {
        case 0x00: return "off"
        case 0x01: return "solid \(colors)"
        case 0x02: return count == 0 ? "breathe (random colors)" : "breathe \(colors)"
        case 0x03: return "spectrum cycle"
        case 0x04: return "wave"
        case 0x05: return "reactive \(colors) (speed \(payload.count > 2 ? payload[2] : 0))"
        case 0x07: return count == 0 ? "starlight (random colors)" : "starlight \(colors)"
        case 0x08: return "per-key colors"
        default: return "effect 0x\(String(format: "%02x", kind)) [\(hex(payload))]"
        }
    }
}
