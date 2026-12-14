# Viper

Menu bar app for the Razer Viper Ultimate on macOS. Razer Synapse does not control this mouse usefully on the Mac, so Viper talks to the dongle directly.

It can change DPI, set the logo light, and read battery and charging. The menu bar shows battery by default. Switch that to DPI, or battery and DPI, from the panel.

Viper is not affiliated with Razer. The code is MIT licensed. See [LICENSE](LICENSE).

## Requirements

- macOS 14 or later
- Viper Ultimate on the wireless dongle or a USB cable
- Swift command-line tools (`swiftc`), no Xcode project

## Build

```bash
./build.sh
open Viper.app
```

The first launch needs **System Settings → Privacy & Security → Input Monitoring → Viper** turned on. Each rebuild changes the ad-hoc signature, so if controls stop working after a build, turn that switch off and on once.

A disk image for other Macs:

```bash
./build.sh
./make-dmg.sh
```

Install steps are in [DISTRIBUTION.md](DISTRIBUTION.md).

## What is in the repo

| Path | |
|------|--|
| `Sources/` | Protocol, HID, and the menu bar UI |
| `Info.plist` | Bundle settings (`LSUIElement`, so it stays out of the Dock) |
| `build.sh` | Compiles and ad-hoc signs `Viper.app` |
| `make-dmg.sh` | Builds `Viper-1.0.dmg` |
| `logos/` | Icon concepts, when present |

`Viper.app` and the DMG are build outputs and are gitignored.
