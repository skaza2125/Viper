# Installing Viper on another Mac

Viper is a menu bar app for the **Razer Viper Ultimate** on macOS (USB dongle or wired). It does not appear in the Dock.

## Install

1. Open `Viper-1.0.dmg`.
2. Read `README.txt` on the disk if you need the permission steps.
3. Drag **Viper** into **Applications**.
4. Eject the disk image.
5. Open **Viper** from Applications (first launch may require right‑click → Open if Gatekeeper warns about an unsigned app).

## Input Monitoring (required)

macOS blocks HID access until you allow **Input Monitoring** for Viper:

1. Open **System Settings** → **Privacy & Security** → **Input Monitoring**.
2. Turn **Viper** **on**.
3. If Viper was already listed but controls do not work, turn Viper **off**, then **on** again (this often happens after updating the app).

Quit and reopen Viper, then click the menu bar mouse icon. You should see battery, DPI, polling, and lighting controls.

## What works

- DPI (read/set)
- Battery level and charging state
- Polling rate (125 / 500 / 1000 Hz)
- Logo color, spectrum, off, brightness

## Device support

Tested with the Viper Ultimate wireless dongle (USB PID `0x007B`) and wired (`0x007A`). Other Razer mice are not supported.

## For developers building from source

`build.sh` ad‑hoc code‑signs the app. Each rebuild changes the app’s signature (**CDHash**), so macOS treats it as a new app for TCC. After rebuilding on your Mac, toggle **Input Monitoring** for Viper off and on once.

Rebuild the DMG after code changes:

```bash
./build.sh
./make-dmg.sh
```