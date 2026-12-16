# KeyGlow RGB on Windows, macOS and Linux

Connect the Keychron by cable or plug in its receiver and switch to **G**. Bluetooth alone cannot change the lighting. Close other keyboard editors, including the native Mac menu bar controller, before using the same keyboard here.

## Start from source

With Node.js 22 or newer available, open the repository folder and run

```sh
cd desktop
npm ci --ignore-scripts
npm start
```

The app opens a panel at http://127.0.0.1:48731. Choose **Computers** in the sidebar for sharing settings. Closing the panel leaves the controller available to your other computers until you choose **Quit KeyGlow RGB** there. The command `node main.js --serve` starts without opening the panel.

On Linux the current desktop user needs read and write access to the keyboard’s hidraw control interface. The app does not install rules, drivers or background services. If the USB permission is missing, remote control of a paired computer can still work. On a Mac that asks for USB accessory permission, approve the keyboard before connecting.

## Choose a look

- Choose a background under **Keys**. For a steady color with a flash of light as you type, choose **Solid** and set the color. Under **When pressed**, select **Glow** and choose a different press color. Click a preview key to test it. You can also choose **Solid + Glow** in **Profiles**.
- **When pressed** also offers Tap, Ripple, Sweep and Cross. Pick one color, cycle through colors or randomize them. Use **Fine-tune** to adjust the size, duration or travel speed where applicable. **Nothing** leaves just the background. With **Off**, a reaction can still light dark keys. **Soft fade** uses a built-in reaction with fewer adjustments.
- Under **Breathe**, drag the two ends of **Brightness range** to set the minimum and maximum as percentages of the main brightness. **Speed** shows seconds for one full cycle. A shorter time means faster breathing.
- **Rainbow** can stay still or drift. **Effects** lists all 15 built-in animations. These and **Zones** run independently on the keyboard and do not support a second layer of custom reactions.
- Open **Paint**, choose a color, and click or drag on the keyboard. **Fill** covers every key. **Clear** removes all paint. **Erase** leaves a key dark until pressed. The keyboard uses one overall brightness for all keys.
- **Save to keyboard** stores a built-in look. **Save base to keyboard** stores the closest effect the keyboard can play on its own. Keep KeyGlow running on the computer holding the receiver for precise breathing limits, drift and layered reactions. Quitting switches to a built-in look. **Profiles** keeps all your settings together. The idle timer changes when selected.
- Use **Key groups** in Paint to color WASD, arrows, modifiers or a row together. Choose two colors and apply a gradient. Right-drag to erase a stroke.
- In **Zones**, choose A or B. Click to add a key, then click it again to move it back. Start dragging on a key outside your zone to add keys, or start inside the zone to remove them. Right-drag and the eraser always remove keys from the selected zone. Each key belongs to either A or B. A small underline marks B, and hovering over a swatch highlights its keys.
- Use **+** or **−** beside a key group to add or remove it. The trash button clears the selected zone. Undo reverses one stroke or change at a time. Use Ctrl+Z on Windows and Linux or Command+Z on Mac. Escape cancels a stroke. Use the arrow keys to move between keys, Space to toggle and Delete to remove.
- Each zone can play up to five timed effects. **Apply zones** sends the draft to the keyboard. **Save to keyboard** keeps the applied lighting after power off. Saving a profile in the zone editor captures the current draft without changing the lights. Switching to Lighting and back keeps the draft in this window.
- **Undo** and **Redo** keep up to 40 lighting changes while the controller runs. Ctrl+Z and Ctrl+Shift+Z also work, or use Command on a Mac. Save again to make a restored look permanent.

For custom press effects the controller reads the keyboard’s switch positions directly, only while the effect is active. It uses them locally to light the keys. It does not record typed text, put keypresses into profiles, or send switch positions to other computers. The panel shows an illustration. Clicking a key outside Paint or Zones tests the reaction. A keyboard-controlled soft fade can only be simulated in the panel. Custom effects keep the receiver active for smoother fades and can use more battery than built-in effects.

On Windows, click the KeyGlow tray icon to open the controls. Right-click for **Quit KeyGlow RGB**, **Show battery in tray** or **Open at login**. The last option asks before adding or removing a shortcut in your own Startup folder. It starts the controller in the tray. Battery readings require Bluetooth information from the operating system.

## Profiles and scheduling

Choose **Profiles** to store a named look on the computer holding the receiver. The library is shared with paired controllers and kept separately for each keyboard model. Saving a profile does not write to the keyboard’s permanent memory. Click a name to apply it. Export the current lighting to a file and import it on another host when moving the receiver. Profiles contain lighting and brightness only.

In **Daily schedule**, choose a profile and a start time in the host computer’s time zone. Each profile can have one daily start. Keep the app running and keyboard awake and connected during that minute. The schedule never installs an operating system task. **Clear time** turns the selected schedule off.

## Keyboard tools

The sidebar keeps keyboard tools in view. In narrow windows, they move to the top. **Device details** shows the layout, connection, brightness and timers. **Test keys** highlights positions only inside its window. Closing it clears the test. **Battery** reads the local operating system’s last available Keychron Bluetooth reading. The receiver and cable cannot supply a battery percentage. A missing Bluetooth reading does not prevent lighting control.

**Typing and sleep** is available on the host with a locally attached Q1 Ultra 8K ANSI. Change how often it reports via cable and receiver, set the debounce delay for each switch transition, or choose when it sleeps. Apply one section at a time. The app reads the values back to confirm them. Profiles and remote requests never change these settings. For remapping, macros and firmware, the panel links to [Keychron Launcher](https://launcher.keychron.com/).

## Use another computer

1. Run KeyGlow RGB on the computer holding the receiver.
2. Open **Computers and sharing**. Check only the Tailscale computers you trust to change the lights. Choose **Save sharing**.
3. On a selected computer, open the address shown in that dialog. For two-way control, run the app on both computers and select each on the other. The list at the top of the panel selects the computer with the keyboard.
4. To stop sharing, clear the checks and save. No sharing is enabled by default.

You can also run `node main.js pair computer-one computer-two` with Tailscale names or IPv4 addresses to replace the list, or `node main.js pair` to clear it. Keep the Tailscale app running and its command-line tool available. The panel binds only to loopback and, when sharing, the Tailscale address. It checks the originating machine’s Tailscale identity on each remote request. Paired computers can read and change lights, profiles, daily schedules and the lights-out timer. They cannot change the pairing list, adjust typing settings, issue arbitrary USB requests, forward controls or read keystrokes. Pair only machines whose users you trust.

## Tests

`npm test` checks the model tables, commands, permissions, lighting and local HTTP handling without changing a keyboard. For development, `npm run test:ui` uses Chrome and a simulated keyboard to test painting, erasing, undo, profiles and layout. It requires the development dependencies. `node main.js status` reads the attached keyboard. With a keyboard present, `node test-device.js --live` temporarily changes its lighting, restores the starting state and checks the result. The live test does not request a permanent save.

## Portable folders

Use the official Node.js 24 archive for the target machine and verify its checksum against the release manifest. Extract it and pass that directory, including its LICENSE, to the packager. For example, from the desktop folder on Windows, run

```sh
node launch/bundle.js win-x64 /path/to/node-v24.24.0-win-x64 ../dist/win
```

The Windows launcher uses the .NET Framework C# compiler at build time. It uses an existing Node 24 or newer when available. The other targets are `linux-x64`, `darwin-arm64` and `darwin-x64`. Use an archive that preserves execute permission for the launcher and the bundled `app/node` binary. On Linux, open the KeyGlow RGB executable inside the extracted directory. On macOS open KeyGlow RGB.app. The local Mac bundle is unsigned.
