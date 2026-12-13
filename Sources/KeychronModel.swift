import Foundation

/// One keyboard of Keychron's Ultra 8K series: which light is under which key, and where the keys sit.
///
/// They all run the same firmware and take the same commands, so supporting one is a matter of
/// knowing its lights. `KeychronModels.swift` holds that for every model, generated from Keychron's
/// firmware source by `tools/make-keychron-models.py`. Only the Q1 Ultra 8K (ANSI) has been used
/// with this app on a real keyboard; its layout is the hand-checked `KeyLayout.q1Ultra`.
struct KeychronModel {
    let productID: Int
    let name: String
    /// "ANSI", "ISO" or "JIS".
    let variant: String
    let lights: Int
    /// The size of the key matrix the lights are addressed through.
    let rows: Int
    let columns: Int
    let unitsWide: Double
    /// One entry per lit key: id:legend:row:column:light:usage:left:width (left and width in hundredths of a key).
    let keys: String

    static let q1UltraID = 0x1210
    /// The 2.4 GHz receiver the series shares. It does not say which keyboard is behind it.
    static let receiverID = 0xD028
    private static let rememberedKey = "keychronModel"

    static let byProductID: [Int: KeychronModel] = Dictionary(generated.map { ($0.productID, $0) }, uniquingKeysWith: { first, _ in first })
    static var q1Ultra: KeychronModel { byProductID[q1UltraID]! }

    /// The model last seen on its cable, which is the best guess for what is behind the receiver.
    static var remembered: KeychronModel? {
        get { byProductID[UserDefaults.standard.integer(forKey: rememberedKey)] }
        set { if let newValue { UserDefaults.standard.set(newValue.productID, forKey: rememberedKey) } }
    }

    private struct Entry {
        let id: String, legend: String
        let row: Int, column: Int, light: Int, usage: Int
        let left: Double, width: Double
    }

    private var entries: [Entry] {
        keys.split(separator: " ").compactMap { text in
            let part = text.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard part.count == 8, let row = Int(part[2]), let column = Int(part[3]), let light = Int(part[4]),
                  let usage = Int(part[5]), let left = Double(part[6]), let width = Double(part[7]) else { return nil }
            return Entry(id: part[0], legend: part[1], row: row, column: column, light: light, usage: usage, left: left / 100, width: width / 100)
        }
    }

    /// The light under each position of the key matrix.
    var lightAt: [[Int?]] {
        var grid = [[Int?]](repeating: [Int?](repeating: nil, count: columns), count: rows)
        for entry in entries where entry.row < rows && entry.column < columns { grid[entry.row][entry.column] = entry.light }
        return grid
    }

    /// The name the layout is remembered by between launches.
    var layoutName: String { productID == Self.q1UltraID ? KeyLayout.q1Ultra.name : String(format: "keychron-%04x", productID) }

    private static var layouts: [Int: KeyLayout] = [:]

    var layout: KeyLayout {
        if productID == Self.q1UltraID { return .q1Ultra }
        if let made = Self.layouts[productID] { return made }
        var usages: [Int: String] = [:]
        let caps = entries.map { entry -> KeyCap in
            if entry.usage >= 0 { usages[entry.usage] = entry.id }
            return KeyCap(id: entry.id, label: Self.label(entry.id, legend: entry.legend), row: entry.row, cells: [entry.column], x: entry.left, width: entry.width)
        }
        let made = KeyLayout(name: layoutName, rows: rows, columns: columns, unitsWide: unitsWide, keys: caps,
                             nav: ["ins", "del", "home", "end", "pgup", "pgdn"], usages: usages)
        Self.layouts[productID] = made
        return made
    }

    /// What the panel prints on a key.
    private static func label(_ id: String, legend: String) -> String {
        if !legend.isEmpty { return legend }
        let base = String(id.split(separator: "_").first ?? "")
        if let known = labels[base] { return known }
        if base.count == 1 { return base.uppercased() }
        if base.hasPrefix("kp"), base.count == 3 { return String(base.dropFirst(2)) }
        if base.hasPrefix("f"), Int(base.dropFirst()) != nil { return base.uppercased() }
        if base.hasPrefix("fn") { return "fn" }
        if base.hasPrefix("key") { return "" }
        return String(base.prefix(4))
    }

    private static let labels: [String: String] = [
        "esc": "esc", "grave": "`", "minus": "-", "equals": "=", "backspace": "⌫", "tab": "tab",
        "lbracket": "[", "rbracket": "]", "backslash": "\\", "caps": "caps", "semicolon": ";", "quote": "'", "enter": "⏎",
        "lshift": "⇧", "rshift": "⇧", "comma": ",", "period": ".", "slash": "/",
        "lctrl": "ctl", "rctrl": "ctl", "win": "win", "rwin": "win", "lalt": "alt", "ralt": "alt", "menu": "≡", "space": "",
        "up": "↑", "down": "↓", "left": "←", "right": "→",
        "del": "del", "ins": "ins", "home": "hm", "end": "end", "pgup": "pu", "pgdn": "pd",
        "prtsc": "prt", "scroll": "scr", "pause": "pau", "knob": "◉", "iso": "\\", "hash": "#",
        "numlock": "num", "kpdivide": "/", "kpmultiply": "*", "kpminus": "-", "kpplus": "+", "kpenter": "⏎", "kpdot": ".", "kpequals": "=",
        "yen": "¥", "ro": "ro", "kana": "kana", "henkan": "hen", "muhenkan": "mu", "lang1": "kana", "lang2": "eisu",
    ]
}
