<p align="center"><img src="docs/icon.png" width="128" alt=""></p>

# KeyGlow RGB

Set per-key colors, schedule lighting profiles and choose how a Keychron Ultra 8K lights up as you type. To change the lights, connect by cable or the 2.4 GHz receiver. Bluetooth alone won’t work.

| Choose an app | Get started |
| --- | --- |
| **KeyGlow RGB** for Windows, macOS and Linux | [Run the shared panel from source](desktop/README.md#start-from-source) with Node.js 22 or newer. |
| **RzerRGB** for macOS 13 or newer | [Download the original Mac menu bar app](#download) for Keychron Ultra 8K and Razer Reclusa Mini 65%. |

Run one controller at a time on the computer holding the receiver. You can also [control KeyGlow from another computer](desktop/README.md#use-another-computer) over Tailscale.

## Give WASD a different color

Open **Zones**, select **Zone B**, choose **WASD** and click **+** (Add group). Choose **Solid** and pick a color for those four keys. The underline shows which keys belong to Zone B. Click **Apply zones** to send the preview to the keyboard.

<p align="center"><img src="docs/keyglow-zones.png" width="640" alt="KeyGlow Zones on a simulated Q1 Ultra 8K. W, A, S and D are pink in Zone B. The other 78 keys are cyan in Zone A."></p>

Click a selected key again or right-drag to remove keys from the zone. The arrows above the keyboard undo and redo one stroke at a time.

## More in the shared panel

- **Lighting** has separate **Keys** and **When pressed** controls. Try **Solid** with a blue background and **Glow** with a white press color. Set the brightness range and speed for **Breathe**, let a rainbow drift or hold still, paint individual keys, or choose one of 15 keyboard animations.
- **Profiles** lets you try presets, name and export your own looks, and [set a daily schedule](desktop/README.md#profiles-and-scheduling).
- The sidebar includes the key test, battery level and device details. On a local Q1 Ultra 8K ANSI, open **Typing & sleep** to set USB and receiver polling rates, switch debounce and deep sleep.

Keep KeyGlow running on the computer holding the receiver for custom press effects, precise breathing limits and rainbow drift. **Save base to keyboard** stores the closest effect the keyboard can play alone. Use **Profiles** for the full combination. Custom reactions use switch positions locally while selected. KeyGlow does not save or forward keypresses. The separate key tester clears its highlights when closed.

**Hardware checks** cover the Q1 Ultra 8K ANSI with the Ultra-Link receiver on Windows and the original Mac app. Other Ultra 8K models have generated layouts. Automated checks on hosted machines are separate from tests with a physical keyboard.

---

## Original Mac menu bar app

**Control your keyboard's lights from the Mac menu bar, without the vendor's software.**

RzerRGB is a small Mac app for Keychron Ultra 8K keyboards and the Razer Reclusa. It sits in the menu
bar. Click its icon, pick how the keys should look and what should happen when you press one, and the
keyboard changes straight away. There is no account, nothing runs in the background besides the app
itself, and nothing is sent anywhere.

<p align="center"><img src="docs/panel.png" width="372" alt="The RzerRGB panel: a live picture of the keyboard in rainbow colors, a brightness slider, a row of looks for the keys, and a row of key press effects"></p>

## What you can do

- **Choose how the keys look:** one color, a slow breathing pulse, a rainbow, your own color for each key, or off.
- **Run an animation:** on a Keychron, fifteen effects the keyboard plays by itself, such as a pinwheel, a spiral, rain, or a heatmap of where you type.
- **Light up key presses:** a glow, a ripple, a sweep or a cross from every key you press, in one color or a new one each time.
- **See the battery level** in the panel and next to the menu bar icon.
- **Set the brightness** and how long the keyboard waits before its lights go out.
- **Script it** with a command-line tool, `rgb`.

## Will it work with my keyboard?

| Keyboard | How it connects | Status |
| --- | --- | --- |
| Keychron Q1 Ultra 8K (ANSI) | Cable or 2.4 GHz receiver | Works. This is the keyboard the app is developed on. |
| Other Keychron Ultra 8K keyboards | Cable or 2.4 GHz receiver | Should work, but **nobody has tried yet**. See below. |
| Razer Reclusa Mini 65% | Cable or Bluetooth | Works. Over Bluetooth the lighting updates about 8 times a second. |
| Anything else | | Not supported. The app sends it nothing. |

Your keyboard needs its original (stock) firmware.

**Other Keychron Ultra 8K keyboards.** The app knows the J2, J9, K1, K2, K3, K4, K5, K8, K10, Q1, Q3,
Q5, Q6, Q13, V0, V1, V2, V3, V5, V6, V10 and Z2-70 Ultra 8K, in their ANSI, ISO and JIS versions.
They all run the same firmware as the Q1 Ultra 8K and take the same commands. Where their keys and
lights sit was read out of Keychron's published firmware source, not measured on a real keyboard,
and only the Q1 Ultra 8K (ANSI) has actually been used with the app.

Two things keep that safe and honest:

- Before the app draws on a keyboard it asks the keyboard how many lights it has, and stops if the
  number is not the one it expects.
- The little keyboard in the panel is drawn from the firmware's light positions, so on these models
  a wide key can look slightly out of place. The lighting itself does not depend on that picture.

If you have one of these keyboards, please [open an issue](https://github.com/maxrodes74-dot/KeyGlow-RGB/issues)
and say how it went: which model, and whether the right keys light up.

**Keychron keyboards on Bluetooth.** Keychron's firmware accepts lighting commands over the cable and
the 2.4 GHz receiver only. On Bluetooth the keyboard keeps showing the last look you chose, but the
app cannot change it until you plug in the cable or the receiver.

**Keychron keyboards outside the Ultra 8K series** (K Pro, Q Max and other QMK-based models) use
different firmware and are not supported.

## Get it

For KeyGlow RGB on Windows, macOS or Linux, [start the shared panel](desktop/README.md#start-from-source).

The original RzerRGB menu bar app requires macOS 13 or later. Apple silicon and Intel both work.

### Download

1. Download `RzerRGB-1.2.0.zip` from the [original Mac release](https://github.com/maxrodes74-dot/KeyGlow-RGB/releases/tag/v1.2.0).
2. Unzip it and drag `RzerRGB.app` to your Applications folder.
3. Open it. The app is not notarized by Apple, so the first time macOS refuses to open it.
   Go to **System Settings > Privacy & Security**, scroll down, and choose **Open Anyway**.
4. Look for the keyboard icon in the menu bar. The panel opens by itself the first time.

### Or build it yourself

An app built on your own Mac opens without that warning.

```bash
git clone https://github.com/maxrodes74-dot/KeyGlow-RGB.git
cd KeyGlow-RGB
./install.sh
```

This builds the app, puts it in `/Applications` and opens it. It needs Apple's command line tools;
if they are missing, `xcode-select --install` installs them.

### What macOS will ask you

- **Input Monitoring**, when you choose a key press effect. The app has to know that a key went down
  in order to light it. It never looks at what you type, and it stores and sends nothing.
- **Bluetooth**, to read the battery level and to reach a Razer keyboard on Bluetooth.

## Using it

Click the keyboard icon in the menu bar. The picture at the top shows what your keys are showing
right now, and everything you change applies at once.

<table>
<tr>
<td width="50%" valign="top">
<img src="docs/effects.png" width="372" alt="The panel with Effects chosen: a menu showing Pinwheel, a speed slider, and the keys in a rainbow pinwheel">

**Effects.** Animations the keyboard plays by itself. Pick one from the menu and set its speed.
The keyboard keeps playing it with the app closed. Keychron only.
</td>
<td width="50%" valign="top">
<img src="docs/press.png" width="372" alt="The panel with a solid blue look and Ripple chosen, with sliders for size, duration and speed">

**When pressed.** What a key press does. The slider button on the right opens size, duration and
speed. The dice gives every press a new color.
</td>
</tr>
<tr>
<td width="50%" valign="top">
<img src="docs/paint.png" width="372" alt="The panel with Paint chosen: white keys with W, A, S and D painted red">

**Paint.** Pick a color, then click or drag across the keys in the picture to color them one by one.
</td>
<td width="50%" valign="top">
<img src="docs/settings.png" width="372" alt="The settings: sleep when idle, open at login, battery in menu bar, and a Quit button">

**Settings.** The gear at the top right: when the lights go out, whether the app opens at login,
whether the battery level shows in the menu bar, and Quit.
</td>
</tr>
</table>

**Soft fade.** With the keys set to Off, Glow, Ripple and Cross have a **Soft fade** checkbox.
A Keychron can only fade keys one by one in its own built-in effects, so:

- with Soft fade off, the app draws the effect as an evenly lit patch, and you choose its size;
- with Soft fade on, the keyboard plays its own version, where every key fades by itself, at the one size it has.

## Battery

The battery level shows in the panel and, if you like, next to the menu bar icon.

A Keychron reports its level **over Bluetooth only**. That is the keyboard's firmware, not this app:
neither the cable nor the 2.4 GHz receiver carries it. So the level appears while the keyboard has
a Bluetooth link to the Mac, and not while it is on the receiver.

To have both the level and full lighting control, plug in the cable and slide the keyboard's switch
to BT: the cable carries the lighting, Bluetooth carries the battery level. With the switch elsewhere,
the panel shows a charging bolt on the cable and no number.

## If something is not right

| What you see | What to do |
| --- | --- |
| macOS says the app cannot be opened | System Settings > Privacy & Security, scroll down, **Open Anyway**. Or build it yourself. |
| Keys do not light up when pressed | Allow RzerRGB under System Settings > Privacy & Security > **Input Monitoring**, then open the panel again. |
| "The Keychron is not connected" | Plug in its cable or its 2.4 GHz receiver. Bluetooth alone cannot carry lighting commands. |
| No battery number on a Keychron | The level only arrives over Bluetooth. See [Battery](#battery). |
| The app says it does not know your Keychron | It is outside the Ultra 8K series, which runs different firmware. |
| A wrong key lights up, or the count of lights is refused | Please [open an issue](https://github.com/maxrodes74-dot/KeyGlow-RGB/issues) with your keyboard's exact model. |

## The `rgb` command

For scripts and shortcuts. While the menu bar app is running, `rgb` hands its commands to it.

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

## For developers

### How it works

Both keyboards take lighting commands over a vendor channel of their own, and the app speaks it directly.

- **Keychron:** a HID channel (usage page 0xFF60) carrying the commands in Keychron's published
  firmware source ([Keychron/zmk](https://github.com/Keychron/zmk), branch `rtl8762g`). The app sends
  lighting and idle-timer requests and nothing else; `Sources/KeychronHID.swift` refuses the rest
  (key remapping, macros, factory reset, firmware update).
  The firmware gives every key its own hue but one shared brightness, so the app cannot fade one
  key next to another. That is why a glow it draws on dark keys is an evenly lit patch, and why
  Soft fade and the Effects use the keyboard's own effects instead.
  The resting look is stored in the keyboard, so it stays with the app closed or on Bluetooth.
- **Razer:** the 90-byte feature reports of Razer's USB keyboards, and Razer's vendor service over Bluetooth.

### Build

```bash
./build.sh          # build/RzerRGB.app, for Apple silicon and Intel
./build.sh --zip    # also build/RzerRGB-<version>.zip
build/RzerRGB.app/Contents/MacOS/RzerRGB --demo    # the app with a made-up keyboard; touches no real one
```

There is no Xcode project: `build.sh` compiles `Sources/*.swift` with `swiftc`.
The icon is drawn by `tools/make-icon.swift`.

### Adding a keyboard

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
