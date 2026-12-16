# KeyGlow RGB on Windows, macOS and Linux

Connect the Keychron by cable or plug in its receiver and switch to **G**. Bluetooth alone cannot change the lighting. Close other keyboard editors, including the native Mac menu bar controller, before using the same keyboard here.

## Start from source

With Node.js 22 or newer available, open the repository folder and run

```sh
cd desktop
npm ci --ignore-scripts
npm start
```

The app opens a panel at http://127.0.0.1:48731. The sliders button in the header opens **Computers and sharing**. Closing the panel leaves the controller available to your other computers until you choose **Quit KeyGlow RGB** there. The command `node main.js --serve` starts without opening the panel.

On Linux the current desktop user needs read and write access to the keyboard’s hidraw control interface. The app does not install rules, drivers or background services. If the USB permission is missing, remote control of a paired computer can still work. On a Mac that asks for USB accessory permission, approve the keyboard before connecting.

## Choose a look

- Open **Paint**, choose a color, and click or drag on the keyboard. **Fill** covers every key. **Erase** leaves a key dark until pressed. A single brightness setting applies to all keys.
- **On press** offers Tap, Glow, Cross, Rainbow ripple and Ripple. These effects run on the keyboard. They replace the background. For a combination, use Paint and choose a reaction for the dark keys.
- **Rainbow** runs the Wave animation. **Effects** lists the other 14 animations.
- **Save to keyboard** stores the current lighting. The idle timer changes when selected. The circular arrow reads the current settings again.
- Use **Key groups** in Paint to color WASD, arrows, modifiers or a row together. Choose two colors and apply a gradient. In **Zones**, select A or B, then drag over keys or assign a group. A dashed border identifies B. Set up to five timed effects for each zone and choose **Apply zones**. Changes to a zone are drafts until applied.
- **Undo** and **Redo** keep up to 40 lighting changes while the controller runs. Ctrl+Z and Ctrl+Shift+Z also work, or use Command on a Mac. Save again to make a restored look permanent.
- The preview is an illustration. Click a key in the On press preview to show where the reaction starts. The original Swift app supports Razer devices and additional software-driven reactions, including Sweep and overlays.

## Profiles and scheduling

Choose **Profiles** to store a named look on the computer holding the receiver. The library is shared with paired controllers and kept separately for each keyboard model. Saving a profile does not write to the keyboard’s permanent memory. Click a name to apply it. Export the current lighting to a file and import it on another host when moving the receiver. Profiles contain lighting and brightness only.

In **Daily schedule**, choose a profile and a start time in the host computer’s time zone. Each profile can have one daily start. Keep the app running and keyboard awake and connected during that minute. The schedule never installs an operating system task. **Clear time** turns the selected schedule off.

## Keyboard tools

The key test highlights positions only inside its window. Closing it clears the test. **Check battery** reads the local operating system’s last available Keychron Bluetooth reading. The receiver and cable cannot supply a battery percentage. A missing Bluetooth reading does not prevent lighting control.

**Typing and sleep** is available on the host with a locally attached Q1 Ultra 8K ANSI. Change how often it reports via cable and receiver, set the debounce delay for each switch transition, or choose when it sleeps. Apply one section at a time. The app reads the values back to confirm them. Profiles and remote requests never change these settings. For remapping, macros and firmware, the panel links to [Keychron Launcher](https://launcher.keychron.com/).

## Use another computer

1. Run KeyGlow RGB on the computer holding the receiver.
2. Open **Computers and sharing**. Check only the Tailscale computers you trust to change the lights. Choose **Save sharing**.
3. On a selected computer, open the address shown in that dialog. For two-way control, run the app on both computers and select each on the other. The list at the top of the panel selects the computer with the keyboard.
4. To stop sharing, clear the checks and save. No sharing is enabled by default.

You can also run `node main.js pair computer-one computer-two` with Tailscale names or IPv4 addresses to replace the list, or `node main.js pair` to clear it. Keep the Tailscale app running and its command-line tool available. The panel binds only to loopback and, when sharing, the Tailscale address. It checks the originating machine’s Tailscale identity on each remote request. Paired computers can read and change lights, profiles, daily schedules and the lights-out timer. They cannot change the pairing list, adjust typing settings, issue arbitrary USB requests, forward controls or read keystrokes. Pair only machines whose users you trust.

## Tests

`npm test` checks the model tables, commands, permissions and local HTTP handling without changing a keyboard. `node main.js status` reads the attached keyboard. With a keyboard present, `node test-device.js --live` temporarily changes its lighting, restores the starting state and checks the result. The live test does not request a permanent save.

## Portable folders

Use the official Node.js 24 archive for the target machine and verify its checksum against the release manifest. Extract it and pass that directory, including its LICENSE, to the packager. For example, from the desktop folder on Windows, run

```sh
node launch/bundle.js win-x64 /path/to/node-v24.24.0-win-x64 ../dist/win
```

The Windows launcher uses the .NET Framework C# compiler at build time. It uses an existing Node 24 or newer when available. The other targets are `linux-x64`, `darwin-arm64` and `darwin-x64`. Use an archive that preserves execute permission for the launcher and the bundled `app/node` binary. On Linux, open the KeyGlow RGB executable inside the extracted directory. On macOS open KeyGlow RGB.app. The local Mac bundle is unsigned.
