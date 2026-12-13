import Foundation

/// An animation the keyboard runs by itself, with every key fading on its own. The app only picks
/// it and sets its speed (and color, where it has one); it draws nothing while one is showing.
///
/// The ids are the Keychron firmware's effect numbers (`rgb_effect_funcs` in its source).
struct OwnEffect: Identifiable, Equatable {
    let id: Int
    let name: String
    /// What the panel says under the picker.
    let about: String
    /// True when the animation is drawn in the chosen color rather than its own colors.
    var usesColor = false

    /// The name on the command line: lower case, no spaces.
    var command: String { name.lowercased().replacingOccurrences(of: " ", with: "") }

    static let all: [OwnEffect] = [
        OwnEffect(id: 5, name: "Wave", about: "A rainbow rolling across the keys."),
        OwnEffect(id: 6, name: "Rise", about: "A rainbow rolling up through the rows."),
        OwnEffect(id: 4, name: "Cycle", about: "All keys one color, moving through the rainbow."),
        OwnEffect(id: 7, name: "Chevron", about: "A rainbow arrowhead moving sideways."),
        OwnEffect(id: 8, name: "Rings", about: "Rainbow rings closing in on the middle."),
        OwnEffect(id: 9, name: "Twin rings", about: "Two sets of rainbow rings, left and right."),
        OwnEffect(id: 10, name: "Pinwheel", about: "Rainbow spokes turning around the middle."),
        OwnEffect(id: 11, name: "Spiral", about: "A rainbow spiral winding into the middle."),
        OwnEffect(id: 12, name: "Beacon", about: "A band of color sweeping around the middle."),
        OwnEffect(id: 13, name: "Spin", about: "A tighter rainbow turning around the middle."),
        OwnEffect(id: 3, name: "Swirl", about: "One color, swirling between bright and dark.", usesColor: true),
        OwnEffect(id: 14, name: "Confetti", about: "Each key a random color, changing one at a time."),
        OwnEffect(id: 15, name: "Sparkle", about: "Keys light up at random and go dark again."),
        OwnEffect(id: 16, name: "Heatmap", about: "Keys warm up where you type and cool down after."),
        OwnEffect(id: 17, name: "Rain", about: "Green drops falling down the keys."),
    ]

    static func named(_ text: String) -> OwnEffect? {
        let wanted = text.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        return all.first { $0.command == wanted }
    }

    /// One moment of the animation, for the panel's little keyboard. It stands still there.
    func still(_ key: KeyCap, color: RGB) -> RGB {
        let x = (key.x + key.width / 2) / KeyMap.unitsWide            // 0...1 across
        let y = (Double(key.row) + 0.5) / Double(KeyMap.rows)        // 0...1 down
        let dx = x - 0.5, dy = (y - 0.5) * Double(KeyMap.rows) / KeyMap.unitsWide
        let distance = (dx * dx + dy * dy).squareRoot()
        let angle = atan2(dy, dx) / (2 * Double.pi) + 0.5            // 0...1 around
        // The same every time for a key, and different from its neighbours.
        let chance = Double((Int(key.x * 4) * 73 + key.row * 151 + id * 31) % 97) / 97
        func rainbow(_ hue: Double) -> RGB { RGB(hue: hue - hue.rounded(.down), saturation: 1) }
        switch id {
        case 4: return rainbow(0.55)
        case 5: return rainbow(x)
        case 6: return rainbow(y * 0.5)
        case 7: return rainbow(x + abs(y - 0.5) * 0.5)
        case 8: return rainbow(distance * 2.6)
        case 9: return rainbow(((abs(dx) - 0.25) * (abs(dx) - 0.25) + dy * dy).squareRoot() * 5)
        case 10: return rainbow(angle)
        case 11: return rainbow(distance * 1.8 - angle)
        case 12: return rainbow(0.6 + dx * 0.45 + dy)
        case 13: return rainbow(0.1 + dx * 0.9 + dy * 2)
        case 3:
            let turn = distance * 1.8 - angle
            return color.dimmed(0.25 + 0.75 * abs((turn - turn.rounded(.down)) * 2 - 1))
        case 14: return RGB(hue: chance, saturation: 0.75)
        case 15: return chance < 0.4 ? RGB(hue: chance * 2.5, saturation: 0.8) : .black
        case 16:
            // Warm around the home row, as after a little typing.
            let heat = max(0, 1 - ((x - 0.4) * (x - 0.4) * 9 + (y - 0.58) * (y - 0.58) * 14).squareRoot())
            return heat < 0.08 ? .black : RGB(hue: 0.66 * (1 - heat), saturation: 1).dimmed(0.45 + 0.55 * heat)
        case 17:
            let drop = (chance + y * 0.9).truncatingRemainder(dividingBy: 1)
            return drop > 0.62 ? RGB(r: 0, g: 255, b: 60).dimmed(drop) : .black
        default: return rainbow(x)
        }
    }
}
