# Fang

A Mac app for the Razer Viper V2 Pro and Viper V3 Pro. It is not made or approved by Razer. Razer and Viper are trademarks of Razer Inc.

> **Early version, use at your own risk.** On a real Viper V2 Pro (wireless), reading the settings and changing the polling rate have been confirmed. Everything else, and the whole Viper V3 Pro, has only been checked against simulated mice.

## Install

You need macOS 13 or later and Apple's command line tools (the script offers to install them).

1. Open Terminal, type `bash ` (with the space), drag `build.command` into the window, and press Return.
2. Fang opens. If it asks, turn it on in System Settings, Privacy & Security, **Input Monitoring**. macOS requires this for any app that talks to a mouse.
3. The first time you use a macro or typed text, also allow **Accessibility**.

If the build stops, the reason is in `build.log`.
After each code change and rebuild, add Fang to Input Monitoring again with the **+** button, then quit and reopen it.

## What it does

| Area | Settings | Works without Fang running |
|---|---|---|
| Buttons | 8 inputs, 2 layers (HyperShift): clicks, double and rapid click, keys, Mac shortcuts, media, DPI | Yes |
| Buttons | Macros, open app or website, type text, switch profile | No |
| DPI | 1 to 5 stages, separate X and Y | Yes |
| Polling | 125 to 1000 Hz, up to 8000 Hz on the V3 Pro's dongle | Yes |
| Lift-off | 1, 2 or 3 mm, or separate lift-off and landing heights | Yes |
| Motion | Rotation and dynamic sensitivity (V3 Pro only) | Yes |
| Power | Battery, charging, sleep timer, low power mode, 20% notice | Timers yes, notice no |
| Dongle light | What it shows (V3 Pro, HyperPolling dongle) | Yes |
| Profiles | Any number, linked to apps, import and export | The last one used stays in the mouse |
| Tools | Measured polling rate, sensitivity match between two mice | No |

## What it doesn't do

- **Mouse mat calibration:** Razer doesn't offer it for the V3 Pro, and it hasn't been worked out for the V2 Pro.
- **Firmware updates and dongle pairing:** a mistake could leave the mouse unusable. Use Razer's software on Windows.

## Safety

- Fang copies the mouse's settings before its first change. Power, Restore brings them back.
- It reads back each change. If the mouse didn't keep one, Fang says so and returns to the old value where it can.
- It refuses to leave the mouse without a left click.

Profiles are stored in `~/Library/Application Support/Fang/config.json`, unencrypted. Fang makes no network connections.

## Code

- `Sources/FangCore`: protocol, profiles and macros. No Mac frameworks.
- `Sources/Fang`: the app. Run the binary with `--demo` to use simulated mice.
- `Sources/FangCheck`: checks for the core. Run `swift run FangCheck`.

The protocol was learned from the OpenRazer driver, razerqdhid, MotusVane and freenapse. The lift-off, rotation and dynamic sensitivity commands, and the curve calculation, follow freenapse (MIT License, copyright 2026 MatthewSaintbull), which is verified on both Vipers. Its author hasn't confirmed lift-off or HyperShift on the V2 Pro. See [CREDITS.md](CREDITS.md).

## License

[MIT](LICENSE)
