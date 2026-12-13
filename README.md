<p align="center"><img src="docs/icon.png" width="128" alt=""></p>

# RzerRGB

Keyboard lighting from the Mac menu bar, without the vendor's software.
Pick how the keys look and what a key press does; the app draws it on the keyboard, key by key.

<p align="center"><img src="docs/panel.png" width="372" alt="The RzerRGB panel: a live picture of the keyboard, brightness, a row of looks, and a row of key press effects"></p>

- **Keys:** solid, breathing, rainbow, painted key by key, or off
- **Effects:** on a Keychron, fifteen animations the keyboard runs by itself (pinwheel, spiral, typing heatmap, rain and more)
- **When pressed:** glow, ripple, sweep or cross, in one color or a new one each press
- Brightness, the idle timer, and the keyboard's battery level
- A command-line tool, `rgb`, for scripts and shortcuts
- No account, no background service, nothing sent anywhere

## Supported keyboards

| Keyboard | Cable | 2.4 GHz receiver | Bluetooth |
| --- | --- | --- | --- |
| Keychron Q1 Ultra 8K (ANSI, stock firmware) | yes | yes | no control: the keyboard shows the look stored in it |
| The rest of Keychron's Ultra 8K series (stock firmware), **untested** | expected | expected | no control |
| Razer Reclusa Mini 65% | yes | – | yes, at about 8 pictures a second |

**The Ultra 8K series.** Every keyboard in it runs the same firmware and takes the same commands as
the Q1 Ultra 8K, so the app knows them all: the J2, J9, K1, K2, K3, K4, K5, K8, K10, Q1, Q3, Q5, Q6,
Q13, V0, V1, V2, V3, V5, V6, V10 and Z2-70 Ultra 8K, in the ANSI, ISO and JIS versions the firmware has.
Where their keys and lights sit is read out of Keychron's firmware source, not measured on a keyboard.
Only the Q1 Ultra 8K (ANSI) has been used with the app. Before it draws on any of them it asks the
keyboard how many lights it has, and stops if that is not the number it expects.
If you have one, please open an issue saying how it went: the model, and whether the right keys light up.
The keys in the panel's picture are placed from the firmware's light positions, so wide keys can
look a little off; the lighting itself goes by the firmware's own table.

Other keyboards are left alone: a Keychron outside this series (the QMK-based K Pro, Q Max and so on)
gets no commands at all. See [Adding a keyboard](#adding-a-keyboard).

## Install

You need a Mac on macOS 13 or later.

**From source** (recommended: an app built on your own Mac opens without a warning)

```bash
git clone https://github.com/maxrodes74-dot/RzerRGB.git
cd RzerRGB
./install.sh
```

This builds the app, puts it in `/Applications` and opens it. It needs Apple's command line tools;
if they are missing, `xcode-select --install` installs them.

**From a release:** download `RzerRGB-x.y.z.zip`, unzip it and drag `RzerRGB.app` to Applications.
The app is not notarized by Apple, so the first time macOS refuses to open it:
go to System Settings > Privacy & Security, scroll down, and choose **Open Anyway**.

Then look for the keyboard icon in the menu bar. The panel opens by itself the first time.

### What macOS will ask

- **Input Monitoring**, when you choose a key press effect. The app has to know that a key went down
  to light it. It never looks at which text you type, and stores or sends nothing.
- **Bluetooth**, to read the battery level and to reach a Razer keyboard on Bluetooth.

## Battery

The battery level shows in the panel and, if you like, next to the menu bar icon.

A Keychron reports its level **over Bluetooth only**. That is the keyboard's firmware, not this app:
neither the cable nor the 2.4 GHz receiver carries it. So the level appears while the keyboard has
a Bluetooth link to the Mac, and not while it is on the receiver.

To have both the level and full lighting control, plug in the cable and slide the keyboard's switch
to BT: the cable carries the lighting, Bluetooth carries the battery level. With the switch elsewhere,
the panel shows a charging bolt on the cable and no number.

## The `rgb` command

```bash
ln -s /Applications/RzerRGB.app/Contents/Resources/rgb /usr/local/bin/rgb

rgb base '#00b7ff'        # keys at rest: a color, rainbow, painted or off
rgb base pinwheel 60      # a Keychron's own animation and its speed; rgb help lists them
rgb ripple red            # a key press: ripple, flash, sweep or cross; a color, random or none
rgb flash teal soft       # with the keys off: the Keychron's own glow, each key fading by itself
rgb paint red wasd        # color single keys
rgb brightness 60
rgb battery
rgb info
rgb help
```

While the menu bar app runs, `rgb` hands its commands to it.

## How it works

Both keyboards take lighting commands over a vendor channel of their own, and the app speaks it directly.

- **Keychron:** a HID channel (usage page 0xFF60) carrying the commands in Keychron's published
  firmware source ([Keychron/zmk](https://github.com/Keychron/zmk), branch `rtl8762g`). The app sends
  lighting and idle-timer requests and nothing else; `Sources/KeychronHID.swift` refuses the rest
  (key remapping, macros, factory reset, firmware update).
  The firmware gives every key its own hue but one shared brightness, so the app cannot fade one
  key next to another. A glow or ripple it draws on dark keys is therefore an evenly lit patch whose
  size you set. Tick **Soft fade** to use the keyboard's own glow or ring instead: each key fades by
  itself, at the one size the firmware has. The **Effects** animations are the keyboard's own too.
  The resting look is stored in the keyboard, so it stays with the app closed or on Bluetooth.
- **Razer:** the 90-byte feature reports of Razer's USB keyboards, and Razer's vendor service over Bluetooth.

## Build

```bash
./build.sh          # build/RzerRGB.app, for Apple silicon and Intel
./build.sh --zip    # also build/RzerRGB-<version>.zip
build/RzerRGB.app/Contents/MacOS/RzerRGB --demo    # the app with a made-up keyboard; touches no real one
```

There is no Xcode project: `build.sh` compiles `Sources/*.swift` with `swiftc`.
The icon is drawn by `tools/make-icon.swift`.

## Adding a keyboard

A keyboard is three things in `Sources/`:

1. a transport that finds it and exchanges requests (`KeychronHID.swift`, `RazerUSB.swift`, `RazerBLE.swift`),
2. a `KeyboardControl` that turns "show this picture" into requests (`KeychronKeyboard.swift`, `Keyboards.swift`),
3. a `KeyLayout`: where each key sits, for the panel and the effects (`PerKey.swift`).

The Keychron Ultra 8K models are not written by hand: `tools/make-keychron-models.py` reads each
model's lights, key matrix and key map from Keychron's firmware source and writes
`Sources/KeychronModels.swift`. When Keychron adds a model to that source, run it again:

```bash
git clone --depth 1 -b rtl8762g https://github.com/Keychron/zmk
tools/make-keychron-models.py zmk/app/boards/shields > Sources/KeychronModels.swift
```

## Uninstall

Quit RzerRGB from its panel (gear, then Quit) and delete `RzerRGB.app`. Its settings go with:

```bash
defaults delete local.rzerrgb
```

## License

MIT. See [LICENSE](LICENSE).

---

RzerRGB is an independent project. It is not made, endorsed or supported by Razer or Keychron.
It talks to your keyboard with commands the vendors do not document for this use; you use it at your own risk.
