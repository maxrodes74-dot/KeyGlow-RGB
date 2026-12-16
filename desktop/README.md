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
- The original Swift app supports Razer devices, Bluetooth battery readings and additional software-driven reactions. Those are specific to that app.

## Use another computer

1. Run KeyGlow RGB on the computer holding the receiver.
2. Open **Computers and sharing**. Check only the Tailscale computers you trust to change the lights. Choose **Save sharing**.
3. On a selected computer, open the address shown in that dialog. For two-way control, run the app on both computers and select each on the other. The list at the top of the panel selects the computer with the keyboard.
4. To stop sharing, clear the checks and save. No sharing is enabled by default.

You can also run `node main.js pair computer-one computer-two` with Tailscale names or IPv4 addresses to replace the list, or `node main.js pair` to clear it. Keep the Tailscale app running and its command-line tool available. The panel binds only to loopback and, when sharing, the Tailscale address. It checks the originating machine’s Tailscale identity on each remote request. Paired computers can read and change the lights and idle timer. They cannot change the pairing list, issue arbitrary USB requests, forward controls or read keystrokes. Pair only machines whose users you trust.

## Tests

`npm test` checks the model tables, commands, permissions and local HTTP handling without changing a keyboard. `node main.js status` reads the attached keyboard. With a keyboard present, `node test-device.js --live` temporarily changes its lighting, restores the starting state and checks the result. The live test does not request a permanent save.
