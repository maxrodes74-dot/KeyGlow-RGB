import AppKit
import SwiftUI

extension RGB {
    var swiftUIColor: Color { Color(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255) }

    /// True when dark text reads better than white on this color.
    var isLight: Bool { (0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)) / 255 > 0.55 }

    /// Lifted for the screen: a key driven at 10% still glows visibly, but would look black as a flat color.
    var onScreen: RGB {
        func lift(_ channel: UInt8) -> UInt8 { UInt8((pow(Double(channel) / 255, 0.5) * 255).rounded()) }
        return RGB(r: lift(r), g: lift(g), b: lift(b))
    }
}

struct RzerRGBApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var model = LightingModel.shared
    private let inbox: CommandInbox?

    init() {
        if LightingModel.demo {
            inbox = nil
            LightingModel.shared.startDemo()
        } else {
            inbox = CommandInbox(model: .shared)
            LightingModel.shared.startKeepAlive()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model)
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar item: the keyboard icon, with the battery level beside it when there is one to show.
struct MenuBarLabel: View {
    @ObservedObject var model: LightingModel

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "keyboard")
            if let level = model.menuBarBattery { Text(level) }
        }
        .accessibilityLabel(model.battery.map { "KeyGlow RGB, keyboard battery \($0) percent" } ?? "KeyGlow RGB")
    }
}

/// The app has no window and no Dock icon, so opening it shows nothing by itself. This opens the
/// panel the first time, and whenever the app is opened again while it is already running.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if !LightingModel.demo {
            guard !UserDefaults.standard.bool(forKey: "welcomed") else { return }
            UserDefaults.standard.set(true, forKey: "welcomed")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Self.openPanel() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Self.openPanel()
        return false
    }

    /// Presses the app's own menu bar item, as a click would.
    static func openPanel() {
        for window in NSApp.windows where window.className.contains("StatusBarWindow") {
            let item = Selector(("statusItem"))
            guard window.responds(to: item), let status = window.perform(item)?.takeUnretainedValue() as? NSStatusItem else { continue }
            status.button?.performClick(nil)
            return
        }
    }
}

/// The panel that drops down from the menu bar icon.
///
/// It asks two things: how the keys look, and what a key press does. Each has one row of
/// choices and one color strip; anything else appears only for the choice it belongs to.
///
/// Every size here is explicit. The menu bar window sizes itself to the content's ideal
/// size, and views that take "whatever space is offered" collapse to nothing inside it.
struct PanelView: View {
    @ObservedObject var model: LightingModel
    @State private var showingSettings: Bool
    @State private var tuning: Bool

    static let width: CGFloat = 372
    private static let inset: CGFloat = 16
    private static let content = width - inset * 2
    private static let labelWidth: CGFloat = 68

    init(model: LightingModel, showingSettings: Bool = false, tuning: Bool = false) {
        self.model = model
        _showingSettings = State(initialValue: showingSettings)
        _tuning = State(initialValue: tuning)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if model.noKeyboard {
                if showingSettings { appSettings } else { noKeyboard }
            } else {
                keyboard
                if let problem = model.problem { banner("exclamationmark.triangle.fill", problem, button: "Retry") { model.refresh() } }
                if showingSettings { settings } else { lighting }
            }
        }
        .padding(Self.inset)
        .frame(width: Self.width)
        .onAppear { model.panelOpened() }
        .onDisappear { model.panelClosed() }
    }

    /// The two questions: how the keys look, and what a press does.
    private var lighting: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.needsKeyAccess {
                banner("hand.raised.fill", "Allow KeyGlow RGB to see key presses", button: "Open Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") { NSWorkspace.shared.open(url) }
                    model.retryKeyAccess()
                }
            }
            keysSection
            if model.look.base == .animation {
                Text("The keyboard runs this effect by itself, so a key press adds nothing to it.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: Self.content, alignment: .leading)
            } else {
                pressSection
            }
        }
    }

    // MARK: Header and keyboard

    private var header: some View {
        HStack(spacing: 8) {
            if !model.noKeyboard {
                Image(systemName: model.onCable ? "cable.connector" : model.transport.isEmpty ? "bolt.horizontal" : "wave.3.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .opacity(model.transport.isEmpty ? 0.5 : 1)
                    .help(model.transport.isEmpty ? "Not connected" : "Connected by \(model.transport)")
            }
            Text(model.noKeyboard ? "KeyGlow RGB" : model.deviceName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer()
            if !model.noKeyboard {
                BatteryBadge(level: model.battery, onCable: model.onCable, low: model.batteryIsLow, bluetoothOnly: model.batteryNeedsBluetooth)
            }
            Button { showingSettings.toggle() } label: {
                Image(systemName: showingSettings ? "xmark" : "gearshape.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(showingSettings ? 0.16 : 0.07)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showingSettings ? "Back to lighting" : "Keyboard settings")
            .accessibilityLabel(showingSettings ? "Back to lighting" : "Keyboard settings")
        }
    }

    /// The keyboard, live, with overall brightness directly under it.
    private var keyboard: some View {
        VStack(spacing: 10) {
            KeyboardPreview(colors: model.previewColors, width: Self.content, painting: model.keysStyle == .paint && !showingSettings) {
                model.keyTapped($0)
            }
            HStack(spacing: 8) {
                Image(systemName: "sun.min.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                Slider(value: Binding(get: { model.brightness / 100 }, set: { model.setBrightness($0 * 100) }), in: 0...1)
                    .controlSize(.small)
                    .accessibilityLabel("Brightness")
                Image(systemName: "sun.max.fill").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .help("Brightness")
        }
    }

    /// A first launch with nothing connected: say so, and what to plug in.
    private var noKeyboard: some View {
        VStack(spacing: 10) {
            Image(systemName: "keyboard")
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(.secondary)
            Text("No keyboard found").font(.system(size: 13, weight: .semibold))
            Text("Plug in a Keychron Q1 Ultra 8K by its cable or 2.4 GHz receiver, or connect a Razer Reclusa Mini.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(width: Self.content - 40)
                .fixedSize(horizontal: false, vertical: true)
            Button("Look again") { model.refresh() }.controlSize(.small).padding(.top, 2)
        }
        .frame(width: Self.content)
        .padding(.vertical, 22)
    }

    private func banner(_ symbol: String, _ text: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.orange)
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(button, action: action).controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.12)))
    }

    // MARK: Keys

    private var keysSection: some View {
        let look = model.look
        let style = model.keysStyle
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("Keys")
                Spacer()
                if let outside = model.outsideEffect {
                    Text("Keyboard is running \(Effect.name(of: outside))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
            }
            ChoiceBar(items: model.keysStyles, selected: style, title: \.title, symbol: \.symbol) { model.keysStyle = $0 }
            if style == .effects {
                HStack(spacing: 10) {
                    Picker("Effect", selection: Binding(get: { look.animation.id }, set: { id in model.updateLook { $0.ownEffect = id } })) {
                        ForEach(OwnEffect.all) { effect in Text(effect.name).tag(effect.id) }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    Text(look.animation.about)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(width: Self.content, alignment: .leading)
                slider("Speed", Binding(get: { look.animationSpeed }, set: { value in model.updateLook { $0.ownSpeed = value } }))
            }
            if style.usesColor || (style == .effects && look.animation.usesColor) {
                ColorStrip(color: Binding(get: { look.baseColor }, set: { color in model.updateLook { $0.baseColor = color } }), width: Self.content)
            }
            if style == .breathe {
                labeled("Brightness") {
                    RangeSlider(low: Binding(get: { look.breatheLow }, set: { value in model.updateLook { $0.breatheLow = value } }),
                                high: Binding(get: { look.breatheHigh }, set: { value in model.updateLook { $0.breatheHigh = value } }),
                                width: Self.content - Self.labelWidth - 10)
                }
                slider("Speed", Binding(get: { look.breatheSpeed }, set: { value in model.updateLook { $0.breatheSpeed = value } }))
            }
            if style == .rainbow {
                slider("Drift", Binding(get: { look.flow }, set: { value in model.updateLook { $0.flow = value } }))
            }
            if style == .paint {
                HStack(spacing: 8) {
                    Text("Click or drag on the keys above").font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Fill") { model.fillAllKeys() }.controlSize(.small)
                    Button("Clear") { model.clearAllKeys() }.controlSize(.small)
                }
            }
        }
    }

    // MARK: When pressed

    private var pressSection: some View {
        let look = model.look
        let reaction = look.reaction
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("When pressed")
                Spacer()
                if reaction != .none {
                    Button { tuning.toggle() } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                            .frame(width: 24, height: 18)
                            .foregroundStyle(tuning ? Color.white : Color.secondary)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(tuning ? Color.accentColor : Color.clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Fine-tune")
                    .accessibilityLabel("Fine-tune")
                }
            }
            ChoiceBar(items: StudioSettings.Reaction.choices, selected: reaction, title: \.title, symbol: \.symbol) { model.setReaction($0) }
            if reaction != .none {
                let soft = model.hasOwnEffects && look.isSoft
                // The keyboard's soft glow and cross have one color; its ring can run through the rainbow.
                let oneColor = soft && reaction != .ripple
                HStack(spacing: 8) {
                    ColorStrip(color: Binding(get: { look.reactionColor }, set: { color in model.updateLook { $0.reactionColor = color; $0.colorMode = .fixed } }),
                               width: Self.content - (oneColor ? 0 : 34), faded: look.colorMode != .fixed)
                    if !oneColor {
                    Button { model.updateLook { $0.colorMode = $0.colorMode == .fixed ? .random : .fixed } } label: {
                        Image(systemName: "dice.fill")
                            .font(.system(size: 12))
                            .frame(width: 26, height: 22)
                            .foregroundStyle(look.colorMode != .fixed ? Color.white : Color.secondary)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.colorMode != .fixed ? Color.accentColor : Color.primary.opacity(0.07)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(soft ? "Every color of the rainbow" : "A different color every press")
                    .accessibilityLabel(soft ? "Every color of the rainbow" : "A different color every press")
                    }
                }
                if model.hasOwnEffects, look.canBeSoft {
                    Toggle(isOn: Binding(get: { look.isSoft }, set: { on in
                        model.updateLook {
                            $0.soft = on
                            if on, $0.reaction != .ripple { $0.colorMode = .fixed }
                        }
                    })) {
                        Text("Soft fade").font(.system(size: 12))
                    }
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Uses the keyboard's own effect: each key fades by itself, at the one size the keyboard has. Without it the app draws the effect, and you set its size.")
                }
                if tuning {
                    // The keyboard's own glow has a duration and nothing else; its ring has a speed.
                    if !soft {
                        slider("Size", Binding(get: { look.size }, set: { value in model.updateLook { $0.size = value } }))
                    }
                    if !soft || reaction == .flash {
                        slider("Duration", Binding(get: { look.fade }, set: { value in model.updateLook { $0.fade = value } }))
                    }
                    if reaction != .flash {
                        slider("Speed", Binding(get: { look.speed }, set: { value in model.updateLook { $0.speed = value } }))
                    }
                }
            }
        }
    }

    // MARK: Keyboard settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.hasActuation {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    sectionTitle("Actuation")
                    Spacer()
                    if model.canSetActuation {
                        Text(String(format: "%.1f mm", model.actuation)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                    } else {
                        Label("Needs the cable", systemImage: "cable.connector").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    KeyTravelIcon(depth: 0.15)
                    Slider(
                        value: Binding(get: { model.actuation }, set: { model.actuation = ($0 * 10).rounded() / 10 }),
                        in: WiredKeyboard.actuationRange,
                        onEditingChanged: { editing in if !editing { model.applyActuation() } }
                    )
                    .controlSize(.small)
                    .accessibilityLabel("Actuation depth")
                    .disabled(!model.canSetActuation || model.actuationProgress != nil)
                    KeyTravelIcon(depth: 0.95)
                }
                if let progress = model.actuationProgress {
                    ProgressView(value: progress).controlSize(.small).frame(width: Self.content)
                }
            }
            .help("How far a key travels before it registers. Applies to every key when you let go of the slider.")
            }

            HStack {
                sectionTitle("Sleep when idle")
                Spacer()
                Picker("Sleep when idle", selection: Binding(get: { model.sleepMinutes }, set: { model.setSleepMinutes($0) })) {
                    ForEach(sleepChoices, id: \.self) { minutes in Text("\(minutes) min").tag(minutes) }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            Divider()
            appSettings
        }
    }

    /// Settings of the app itself, there whether or not a keyboard is.
    private var appSettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("Open at login", isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                    .toggleStyle(.checkbox)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
            HStack {
                Toggle("Battery in menu bar", isOn: $model.batteryInMenuBar)
                    .toggleStyle(.checkbox)
                Spacer()
                Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
        }
        .font(.system(size: 12))
        .controlSize(.small)
    }

    /// The standard choices, plus whatever the keyboard currently holds if it is something else.
    private var sleepChoices: [Int] {
        (LightingModel.sleepChoices + [model.sleepMinutes]).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }.sorted()
    }

    // MARK: Small parts

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(0.7)
            .foregroundStyle(.secondary)
    }

    private func labeled<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: Self.labelWidth, alignment: .leading)
            content()
        }
    }

    private func slider(_ label: String, _ value: Binding<Double>) -> some View {
        labeled(label) {
            Slider(value: value, in: 0...1).controlSize(.small).accessibilityLabel(label)
        }
    }
}

extension Effect {
    /// Plain name for an effect the keyboard runs by itself.
    static func name(of effect: Effect) -> String {
        switch effect {
        case .off: return "Off"
        case .solid: return "Solid"
        case .breathe: return "Breathe"
        case .spectrum: return "Spectrum"
        case .wave: return "Wave"
        case .reactive: return "Keypress"
        case .starlight: return "Starlight"
        case .perKey: return "a custom picture"
        }
    }
}

// MARK: - Pieces

/// The keyboard, drawn key for key in the colors it is showing. Clicking or dragging reports keys.
struct KeyboardPreview: View {
    let colors: [String: RGB]
    let width: CGFloat
    /// Shows a brush in the corner while clicks paint.
    let painting: Bool
    let onKey: (String) -> Void

    @State private var lastKey: String?

    private static let padding: CGFloat = 7

    var body: some View {
        let unit: CGFloat = (width - Self.padding * 2) / CGFloat(KeyMap.unitsWide)
        ZStack(alignment: .topLeading) {
            ForEach(KeyMap.keys) { key in
                keyCap(key, unit: unit)
            }
        }
        .frame(width: unit * CGFloat(KeyMap.unitsWide), height: unit * CGFloat(KeyMap.rows), alignment: .topLeading)
        .padding(Self.padding)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.9)))
        .overlay(alignment: .topTrailing) {
            if painting {
                Image(systemName: "paintbrush.pointed.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(Self.padding + 3)
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            let row = Int(((drag.location.y - Self.padding) / unit).rounded(.down))
            let x = Double((drag.location.x - Self.padding) / unit)
            guard let key = KeyMap.keys.first(where: { $0.row == row && x >= $0.x && x < $0.x + $0.width }), key.id != lastKey else { return }
            lastKey = key.id
            onKey(key.id)
        }.onEnded { _ in lastKey = nil })
        .help(painting ? "Click or drag to paint keys" : "Click a key to try the press effect")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Keyboard preview")
    }

    private func keyCap(_ key: KeyCap, unit: CGFloat) -> some View {
        let color = (colors[key.id] ?? .black).onScreen
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        let legend = Text(key.label)
            .font(.system(size: unit * 0.34, weight: .semibold))
            .foregroundStyle(color.isLight ? Color.black.opacity(0.7) : Color.white.opacity(0.8))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        let capWidth: CGFloat = CGFloat(key.width) * unit - 2
        let x: CGFloat = CGFloat(key.x) * unit + 1
        let y: CGFloat = CGFloat(key.row) * unit + 1
        return shape
            .fill(color.swiftUIColor)
            .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .overlay(legend)
            .frame(width: capWidth, height: unit - 2)
            .offset(x: x, y: y)
    }
}

/// The keyboard's battery, as the menu bar draws the Mac's own: a shape that fills, and the number.
/// On the cable it carries a bolt. A keyboard that tells its level only over Bluetooth shows just
/// the bolt on its cable, and nothing on its receiver.
struct BatteryBadge: View {
    let level: Int?
    let onCable: Bool
    let low: Bool
    let bluetoothOnly: Bool

    var body: some View {
        if level != nil || onCable {
            HStack(spacing: 5) {
                glyph
                if let level {
                    Text("\(level)%").font(.system(size: 12).monospacedDigit()).foregroundStyle(low ? Color.red : Color.secondary)
                }
            }
            .help(help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(level.map { "Battery \($0) percent\(onCable ? ", charging" : "")" } ?? "On the cable, battery level unknown")
        }
    }

    private var help: String {
        if let level { return onCable ? "Battery \(level)%, on the cable" : "Battery \(level)%" }
        return bluetoothOnly ? "On the cable. To see the battery level, slide the keyboard's switch to BT: it reports the level only over Bluetooth." : "On the cable"
    }

    private var glyph: some View {
        let body = CGSize(width: 21, height: 10.5)
        let inset: CGFloat = 1.75
        let fraction = CGFloat(min(max(level ?? 0, 0), 100)) / 100
        return HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.7), lineWidth: 1)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(low ? Color.red : Color.secondary)
                    .frame(width: max((body.width - inset * 2) * fraction, level == nil ? 0 : 1.5), height: body.height - inset * 2)
                    .offset(x: inset)
                if onCable {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(Color.primary)
                        .shadow(color: Color(nsColor: .windowBackgroundColor), radius: 0.6)
                        .frame(width: body.width, height: body.height)
                }
            }
            .frame(width: body.width, height: body.height)
            RoundedRectangle(cornerRadius: 0.75).fill(Color.secondary.opacity(0.7)).frame(width: 1.5, height: 4)
        }
    }
}

/// One row of mutually exclusive choices, each an icon over a short name.
struct ChoiceBar<Item: Hashable>: View {
    let items: [Item]
    let selected: Item
    let title: KeyPath<Item, String>
    let symbol: KeyPath<Item, String>
    let select: (Item) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                choice(item)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    private func choice(_ item: Item) -> some View {
        let isSelected = item == selected
        let name = item[keyPath: title]
        return Button { select(item) } label: {
            VStack(spacing: 3) {
                Image(systemName: item[keyPath: symbol]).font(.system(size: 14)).frame(height: 17)
                Text(name).font(.system(size: 10.5, weight: .medium))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isSelected ? Color.accentColor : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// One control for a color: drag along the rainbow, or tap the white end.
struct ColorStrip: View {
    @Binding var color: RGB
    let width: CGFloat
    /// Drawn faint when the color is not in use (random colors are on).
    var faded = false

    private let height: CGFloat = 22
    private let track: CGFloat = 14
    private let whiteWidth: CGFloat = 30
    private let gap: CGFloat = 6
    private let thumb: CGFloat = 20

    private static let hues: [Color] = stride(from: 0.0, through: 1.0, by: 1.0 / 12).map { RGB(hue: min($0, 0.999), saturation: 1).swiftUIColor }

    var body: some View {
        let hueWidth = width - whiteWidth - gap
        let (hue, saturation) = color.hueSaturation
        let isWhite = saturation < 0.2
        let center: CGFloat = isWhite ? hueWidth + gap + whiteWidth / 2 : CGFloat(hue) * hueWidth
        ZStack(alignment: .leading) {
            HStack(spacing: gap) {
                Capsule().fill(LinearGradient(colors: Self.hues, startPoint: .leading, endPoint: .trailing)).frame(width: hueWidth, height: track)
                Capsule().fill(Color.white).frame(width: whiteWidth, height: track)
            }
            .overlay(Capsule().strokeBorder(Color.black.opacity(0.15), lineWidth: 0.5).frame(width: hueWidth, height: track), alignment: .leading)
            Circle()
                .fill(color.swiftUIColor)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: 2.5))
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                .frame(width: thumb, height: thumb)
                .offset(x: min(max(center - thumb / 2, 0), width - thumb))
                .opacity(faded ? 0 : 1)
        }
        .frame(width: width, height: height)
        .opacity(faded ? 0.4 : 1)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            if drag.location.x > hueWidth + gap / 2 {
                color = RGB(r: 255, g: 255, b: 255)
            } else {
                color = RGB(hue: min(max(Double(drag.location.x / hueWidth), 0), 0.999), saturation: 1)
            }
        })
        .accessibilityElement()
        .accessibilityLabel("Color")
        .accessibilityValue(isWhite ? "White" : "Hue \(Int((hue * 360).rounded())) degrees")
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 0.04 : -0.04
            color = RGB(hue: min(max(hue + step, 0), 0.999), saturation: 1)
        }
    }
}

/// Two handles on one track, for a low and a high brightness.
struct RangeSlider: View {
    @Binding var low: Double    // 0...1
    @Binding var high: Double   // 0...1
    let width: CGFloat

    private let knob: CGFloat = 16

    var body: some View {
        let travel = width - knob
        ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.12)).frame(width: width, height: 4)
            Capsule()
                .fill(Color.accentColor)
                .frame(width: max(CGFloat(high - low) * travel, 0), height: 4)
                .offset(x: CGFloat(low) * travel + knob / 2)
            handle.offset(x: CGFloat(low) * travel)
            handle.offset(x: CGFloat(high) * travel)
        }
        .frame(width: width, height: knob)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            let position = min(max(Double((drag.location.x - knob / 2) / travel), 0), 1)
            // Move whichever handle is nearer; they cannot cross.
            if abs(position - low) <= abs(position - high) {
                low = min(position, high - 0.04)
            } else {
                high = max(position, low + 0.04)
            }
        })
        .accessibilityElement()
        .accessibilityLabel("Brightness range")
        .accessibilityValue("\(Int((low * 100).rounded())) to \(Int((high * 100).rounded())) percent")
    }

    private var handle: some View {
        Circle()
            .fill(Color.white)
            .overlay(Circle().strokeBorder(Color.black.opacity(0.2), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
            .frame(width: knob, height: knob)
    }
}

/// A key cap pressed a little or a lot, standing for a light or a deep actuation point.
struct KeyTravelIcon: View {
    let depth: CGFloat   // 0...1

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 2).strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1).frame(width: 16, height: 14)
            RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary).frame(width: 10, height: 4).offset(y: 2 + depth * 7)
        }
        .frame(width: 16, height: 14)
    }
}

// MARK: - Development render

/// Draws the panel to a PNG with the keyboard's real state. The panel is hosted the same way
/// the menu bar window hosts it (sized to its ideal size), so what this shows is what appears.
/// A script name poses the panel in one state first. Posing never stores anything or touches the keyboard.
@MainActor
func renderSnapshot(to path: String, script: String?) {
    let app = NSApplication.shared
    let model = LightingModel()
    let panel = PanelView(model: model, showingSettings: script == "settings" || script == "appsettings", tuning: ["tune", "soft", "softring"].contains(script ?? ""))
    let controller = NSHostingController(rootView: panel.background(Color(nsColor: .windowBackgroundColor)))
    controller.sizingOptions = [.preferredContentSize]
    let window = NSWindow(contentViewController: controller)
    window.styleMask = [.borderless]
    model.refresh()

    DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
        model.previewOnly = true
        switch script {
        case "solid":
            model.keysStyle = .solid
            model.updateLook { $0.baseColor = RGB(r: 255, g: 0, b: 0); $0.reaction = .ripple; $0.reactionColor = RGB(hue: 0.62, saturation: 1); $0.colorMode = .fixed }
        case "breathe":
            model.keysStyle = .breathe
            model.updateLook { $0.baseColor = RGB(hue: 0.75, saturation: 1); $0.reaction = .none }
        case "rainbow":
            model.keysStyle = .rainbow
            model.updateLook { $0.reaction = .flash; $0.colorMode = .random }
        case "paint":
            model.keysStyle = .paint
            model.updateLook { $0.baseColor = RGB(r: 255, g: 255, b: 255) }
            model.fillAllKeys()
            model.updateLook { $0.baseColor = RGB(r: 255, g: 0, b: 0) }
            model.paint(["w", "a", "s", "d"])
        case "tune":
            model.keysStyle = .solid
            model.updateLook { $0.reaction = .ripple; $0.colorMode = .fixed }
        case "effects":
            model.keysStyle = .effects
            model.updateLook { $0.ownEffect = 10 }
        case "swirl":
            model.keysStyle = .effects
            model.updateLook { $0.ownEffect = 3; $0.baseColor = RGB(hue: 0.5, saturation: 1) }
        case "heatmap":
            model.keysStyle = .effects
            model.updateLook { $0.ownEffect = 16 }
        case "soft":
            model.keysStyle = .off
            model.updateLook { $0.reaction = .flash; $0.colorMode = .fixed; $0.soft = true }
        case "softring":
            model.keysStyle = .off
            model.updateLook { $0.reaction = .ripple; $0.colorMode = .random; $0.soft = true }
        case "bluetooth":
            model.transport = "Bluetooth"
        case "battery":
            model.transport = "2.4 GHz"
            model.battery = 82
        case "charging":
            model.battery = 64
        case "low":
            model.transport = "Bluetooth"
            model.battery = 9
        case "nokeyboard":
            model.noKeyboard = true
        case "appsettings":
            model.noKeyboard = true
        case let name? where name.hasPrefix("model-"):
            // Another Keychron's layout, e.g. model-1620, to see how its generated keys look.
            if let id = Int(name.dropFirst(6), radix: 16), let other = KeychronModel.byProductID[id] {
                KeyMap.use(other.layout, remember: false)
                model.layoutName = other.layout.name
                model.deviceName = other.name
                model.keysStyle = .rainbow
            }
        default:
            break
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
        let view = controller.view
        let size = controller.sizeThatFits(in: NSSize(width: PanelView.width, height: 4000))
        window.setContentSize(size)
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = bitmap.representation(using: .png, properties: [:])
        try? png?.write(to: URL(fileURLWithPath: path))
        print("panel size \(Int(size.width)) x \(Int(size.height)), problem \(model.problem ?? "none")")
        exit(png == nil || model.problem != nil ? 1 : 0)
    }
    app.run()
}
