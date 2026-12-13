import Foundation

/// One physical key: where it sits, and which lighting cells are under it.
struct KeyCap: Identifiable {
    let id: String        // name used on the command line, e.g. "w", "space", "left"
    let label: String     // short legend for the panel's little keyboard
    let row: Int
    let cells: [Int]      // lighting-grid columns in that row
    let x: Double         // left edge, in key units
    let width: Double     // in key units
}

/// One keyboard model: its keys, where they sit, and the lighting grid under them.
struct KeyLayout {
    /// One key as written down below: `gap` is empty space to its left, in key units.
    struct Spec {
        let id: String
        let label: String
        let width: Double
        let cells: [Int]
        let gap: Double

        init(_ id: String, _ label: String, _ width: Double = 1, _ cells: [Int], gap: Double = 0) {
            self.id = id
            self.label = label
            self.width = width
            self.cells = cells
            self.gap = gap
        }
    }

    /// Remembered between launches, so the panel shows the right keyboard before one is connected.
    let name: String
    let rows: Int
    let columns: Int
    /// Width of the board in key units, including the dial at the top right.
    let unitsWide: Double
    let keys: [KeyCap]
    let byID: [String: KeyCap]
    /// Names that stand for several keys on the command line.
    let groups: [String: [String]]
    /// USB keyboard usage codes that mean a different key on this board than on most.
    private let usages: [Int: String]

    init(name: String, columns: Int, unitsWide: Double, rows layout: [[Spec]], nav: [String], extraGroups: [String: [String]] = [:], usages: [Int: String]) {
        var out: [KeyCap] = []
        for (row, specs) in layout.enumerated() {
            var x = 0.0
            for spec in specs {
                x += spec.gap
                out.append(KeyCap(id: spec.id, label: spec.label, row: row, cells: spec.cells, x: x, width: spec.width))
                x += spec.width
            }
        }
        self.name = name
        self.rows = layout.count
        self.columns = columns
        self.unitsWide = unitsWide
        self.usages = usages
        keys = out
        byID = Dictionary(uniqueKeysWithValues: out.map { ($0.id, $0) })
        groups = [
            "all": out.map(\.id),
            "letters": "abcdefghijklmnopqrstuvwxyz".map { String($0) },
            "numbers": "1234567890".map { String($0) },
            "wasd": ["w", "a", "s", "d"],
            "arrows": ["up", "down", "left", "right"],
            "mods": ["tab", "caps", "lshift", "rshift", "lctrl", "rctrl", "win", "lalt", "ralt", "fn"],
            "nav": nav,
        ].merging(extraGroups) { $1 }
    }

    /// A layout whose keys are already placed (the generated Keychron models).
    init(name: String, rows: Int, columns: Int, unitsWide: Double, keys: [KeyCap], nav: [String], usages: [Int: String]) {
        self.name = name
        self.rows = rows
        self.columns = columns
        self.unitsWide = unitsWide
        self.usages = usages
        self.keys = keys
        byID = Dictionary(keys.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        groups = [
            "all": keys.map(\.id),
            "letters": "abcdefghijklmnopqrstuvwxyz".map { String($0) },
            "numbers": "1234567890".map { String($0) },
            "wasd": ["w", "a", "s", "d"],
            "arrows": ["up", "down", "left", "right"],
            "mods": ["tab", "caps", "lshift", "rshift", "lctrl", "rctrl", "win", "rwin", "lalt", "ralt", "fn"],
            "nav": nav,
            "frow": (1...12).map { "f\($0)" },
            "numpad": (0...9).map { "kp\($0)" } + ["numlock", "kpdivide", "kpmultiply", "kpminus", "kpplus", "kpenter", "kpdot"],
        ]
    }

    /// True for a Keychron Ultra 8K keyboard, whichever model.
    var isKeychron: Bool { name == KeyLayout.q1Ultra.name || name.hasPrefix("keychron-") }

    /// The layout remembered under `name`, if there is such a keyboard.
    static func named(_ name: String?) -> KeyLayout? {
        guard let name else { return nil }
        if name == KeyLayout.q1Ultra.name { return .q1Ultra }
        if name == KeyLayout.reclusa.name { return .reclusa }
        guard name.hasPrefix("keychron-"), let id = Int(name.dropFirst("keychron-".count), radix: 16) else { return nil }
        return KeychronModel.byProductID[id]?.layout
    }

    /// The key that sends a USB keyboard usage code on this board, if it has one.
    func keyID(forUsage usage: Int) -> String? {
        let id: String?
        if let special = usages[usage] {
            id = special
        } else {
            switch usage {
            case 4...29: id = String(UnicodeScalar(UInt8(ascii: "a") + UInt8(usage - 4)))
            case 30...38: id = String(usage - 29)          // 1...9
            case 39: id = "0"
            default: id = Self.commonUsages[usage]
            }
        }
        return id.flatMap { byID[$0] == nil ? nil : $0 }
    }

    private static let commonUsages: [Int: String] = [
        40: "enter", 41: "esc", 42: "backspace", 43: "tab", 44: "space", 45: "minus", 46: "equals",
        47: "lbracket", 48: "rbracket", 49: "backslash", 51: "semicolon", 52: "quote", 53: "grave",
        54: "comma", 55: "period", 56: "slash", 57: "caps", 74: "home", 75: "pgup", 76: "del", 78: "pgdn",
        79: "right", 80: "left", 81: "down", 82: "up",
        224: "lctrl", 225: "lshift", 226: "lalt", 227: "win", 228: "rctrl", 229: "rshift", 230: "ralt", 231: "win",
    ]

    private static func letters(_ text: String, from column: Int) -> [Spec] {
        text.enumerated().map { Spec(String($1), String($1).uppercased(), 1, [column + $0]) }
    }

    /// The Razer Reclusa Mini 65% and its 5 x 16 lighting grid.
    ///
    /// The cell under each key was measured on the keyboard (lighting test patterns and photos).
    /// Where a wide key sits over cells that no other key uses, it is given all of them, so its
    /// light is right whichever of those cells the LED is really wired to.
    static let reclusa = KeyLayout(
        name: "reclusa", columns: 16, unitsWide: 16,
        rows: [
            [Spec("esc", "esc", 1, [0])] + letters("1234567890", from: 1)
                + [Spec("minus", "-", 1, [11]), Spec("equals", "=", 1, [12]), Spec("backspace", "⌫", 2, [13, 14, 15])],
            [Spec("tab", "tab", 1.5, [0])] + letters("qwertyuiop", from: 1)
                + [Spec("lbracket", "[", 1, [11]), Spec("rbracket", "]", 1, [12]), Spec("backslash", "\\", 1.5, [13, 14]), Spec("del", "del", 1, [15])],
            [Spec("caps", "caps", 1.75, [0, 1])] + letters("asdfghjkl", from: 2)
                + [Spec("semicolon", ";", 1, [11]), Spec("quote", "'", 1, [12]), Spec("enter", "⏎", 2.25, [13, 14]), Spec("pgup", "pu", 1, [15])],
            [Spec("lshift", "⇧", 2.25, [0, 1])] + letters("zxcvbnm", from: 2)
                + [Spec("comma", ",", 1, [9]), Spec("period", ".", 1, [10]), Spec("slash", "/", 1, [11]), Spec("rshift", "⇧", 1.75, [12, 13]),
                   Spec("up", "↑", 1, [14]), Spec("pgdn", "pd", 1, [15])],
            [Spec("lctrl", "ctl", 1.25, [0]), Spec("win", "win", 1.25, [1]), Spec("lalt", "alt", 1.25, [2]), Spec("space", "", 6.25, [3, 4, 5, 6, 7, 8, 9]),
             Spec("ralt", "alt", 1, [10]), Spec("fn", "fn", 1, [11]), Spec("rctrl", "ctl", 1, [12]),
             Spec("left", "←", 1, [13]), Spec("down", "↓", 1, [14]), Spec("right", "→", 1, [15])],
        ],
        nav: ["del", "pgup", "pgdn"],
        usages: {
            // This board has no F row: F1...F12 are Fn + the number row, and a few keys double up.
            var map: [Int: String] = [53: "esc", 74: "pgup", 77: "pgdn", 68: "minus", 69: "equals", 67: "0"]
            for usage in 58...66 { map[usage] = String(usage - 57) }
            return map
        }()
    )

    /// The Keychron Q1 Ultra 8K (75%, ANSI, with knob): 82 lights on a 6 x 15 key matrix.
    ///
    /// Positions come from Keychron's published firmware source and were confirmed by asking the
    /// keyboard which light sits under each matrix position. Each key's cell is its matrix column.
    static let q1Ultra = KeyLayout(
        name: "q1ultra", columns: 15, unitsWide: 16,
        rows: [
            [Spec("esc", "esc", 1, [0]),
             Spec("f1", "F1", 1, [1], gap: 0.25), Spec("f2", "F2", 1, [2]), Spec("f3", "F3", 1, [3]), Spec("f4", "F4", 1, [4]),
             Spec("f5", "F5", 1, [5], gap: 0.25), Spec("f6", "F6", 1, [6]), Spec("f7", "F7", 1, [7]), Spec("f8", "F8", 1, [8]),
             Spec("f9", "F9", 1, [9], gap: 0.25), Spec("f10", "F10", 1, [10]), Spec("f11", "F11", 1, [11]), Spec("f12", "F12", 1, [12]),
             Spec("del", "del", 1, [13], gap: 0.25), Spec("knob", "◉", 1, [14])],
            [Spec("grave", "`", 1, [0])] + letters("1234567890", from: 1)
                + [Spec("minus", "-", 1, [11]), Spec("equals", "=", 1, [12]), Spec("backspace", "⌫", 2, [13]), Spec("pgup", "pu", 1, [14])],
            [Spec("tab", "tab", 1.5, [0])] + letters("qwertyuiop", from: 1)
                + [Spec("lbracket", "[", 1, [11]), Spec("rbracket", "]", 1, [12]), Spec("backslash", "\\", 1.5, [13]), Spec("pgdn", "pd", 1, [14])],
            [Spec("caps", "caps", 1.75, [0])] + letters("asdfghjkl", from: 1)
                + [Spec("semicolon", ";", 1, [10]), Spec("quote", "'", 1, [11]), Spec("enter", "⏎", 2.25, [12]), Spec("home", "hm", 1, [13])],
            [Spec("lshift", "⇧", 2.25, [0])] + letters("zxcvbnm", from: 2)
                + [Spec("comma", ",", 1, [9]), Spec("period", ".", 1, [10]), Spec("slash", "/", 1, [11]), Spec("rshift", "⇧", 1.75, [13]),
                   Spec("up", "↑", 1, [14])],
            [Spec("lctrl", "ctl", 1.25, [0]), Spec("win", "opt", 1.25, [1]), Spec("lalt", "cmd", 1.25, [2]), Spec("space", "", 6.25, [6]),
             Spec("ralt", "cmd", 1, [9]), Spec("fn", "fn", 1, [10]), Spec("rctrl", "ctl", 1, [11]),
             Spec("left", "←", 1, [12]), Spec("down", "↓", 1, [13]), Spec("right", "→", 1, [14])],
        ],
        nav: ["del", "pgup", "pgdn", "home"],
        extraGroups: ["frow": (1...12).map { "f\($0)" }],
        usages: {
            // With the keyboard's switch on Mac, the key left of the space bar is Command and the one
            // before it Option, the other way round from a Windows board.
            var map: [Int: String] = [226: "win", 227: "lalt", 230: "ralt", 231: "ralt"]
            for usage in 58...69 { map[usage] = "f\(usage - 57)" }
            return map
        }()
    )
}

/// The keyboard the app is working with right now. It follows whichever keyboard is connected.
enum KeyMap {
    private static let storageKey = "keyboardLayout"

    private(set) static var layout: KeyLayout = KeyLayout.named(UserDefaults.standard.string(forKey: storageKey)) ?? .reclusa

    /// Switches to another keyboard's layout. Returns whether anything changed.
    @discardableResult
    static func use(_ other: KeyLayout, remember: Bool = true) -> Bool {
        guard other.name != layout.name else { return false }
        layout = other
        if remember { UserDefaults.standard.set(other.name, forKey: storageKey) }
        return true
    }

    static var rows: Int { layout.rows }
    static var columns: Int { layout.columns }
    static var unitsWide: Double { layout.unitsWide }
    static var keys: [KeyCap] { layout.keys }
    static var byID: [String: KeyCap] { layout.byID }
    static var groups: [String: [String]] { layout.groups }

    /// Turns key and group names into key ids, or throws naming the one it did not recognise.
    static func resolve(_ names: [String]) throws -> [String] {
        var out: [String] = []
        for name in names.map({ $0.lowercased() }) {
            if let group = groups[name] {
                out += group.filter { byID[$0] != nil }
            } else if byID[name] != nil {
                out.append(name)
            } else {
                throw RGBError("'\(name)' is not a key I know. Use a key name (w, esc, space, left, enter…) or a group: \(groups.keys.sorted().joined(separator: ", ")).")
            }
        }
        return out
    }

    /// One color per grid cell, row by row. Keys without a color are dark.
    static func frame(_ colors: [String: RGB]) -> [[RGB]] {
        var grid = [[RGB]](repeating: [RGB](repeating: RGB(r: 0, g: 0, b: 0), count: columns), count: rows)
        for key in keys {
            guard let color = colors[key.id] else { continue }
            for cell in key.cells { grid[key.row][cell] = color }
        }
        return grid
    }
}

/// The per-key layout lives on the Mac: the keyboard holds a per-key picture only in its
/// working memory and forgets it when it sleeps or restarts, so the app sends it again.
enum PerKeyStore {
    /// Whether the app is drawing the lighting itself (Studio) or the keyboard runs a built-in effect.
    enum Mode: String {
        case none, studio
    }

    private static let colorsKey = "perKeyColors"
    private static let modeKey = "softwareLighting"
    private static let rippleColorKey = "rippleColor"

    static var colors: [String: RGB] {
        get {
            let stored = UserDefaults.standard.dictionary(forKey: colorsKey) as? [String: String] ?? [:]
            return stored.compactMapValues { RGB($0) }
        }
        set { UserDefaults.standard.set(newValue.mapValues(\.hexString), forKey: colorsKey) }
    }

    /// Which app-drawn lighting the user wants showing, if any.
    static var mode: Mode {
        get {
            let stored = UserDefaults.standard.string(forKey: modeKey) ?? ""
            // "perKey" and "ripple" are what earlier versions stored; both are Studio now.
            return stored == "studio" || stored == "perKey" || stored == "ripple" ? .studio : .none
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modeKey) }
    }

    static var rippleColor: RGB? {
        get { UserDefaults.standard.string(forKey: rippleColorKey).flatMap { RGB($0) } }
        set { UserDefaults.standard.set(newValue?.hexString, forKey: rippleColorKey) }
    }
}
