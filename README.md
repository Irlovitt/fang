# Fang

A Mac app for the Razer Viper V2 Pro and Viper V3 Pro. It is not made or approved by Razer. Razer and Viper are trademarks of Razer Inc.

> **Early version, use at your own risk.** On a real Viper V2 Pro (wireless), reading the settings and changing the polling rate have been confirmed. Everything else, and the whole Viper V3 Pro, has only been checked against simulated mice.

## Install

Needs macOS 13 or later, on Apple silicon or Intel.

1. Download the `.dmg` from [Releases](https://github.com/Irlovitt/fang/releases), open it, and drag Fang to Applications.
2. Open Fang. macOS blocks it the first time, because this free build isn't notarized by Apple. Click **Done**.
3. In System Settings, Privacy & Security, scroll to Security and click **Open Anyway**.
4. In Privacy & Security, **Input Monitoring**, turn Fang on, or add it with **+**. macOS requires this for any app that talks to a mouse. Then quit Fang from the menu bar and open it again.
5. Macros and typed text also need **Accessibility**. Fang asks the first time.

After an update, remove Fang from Input Monitoring and Accessibility and add it again.

## Build it yourself

You need Apple's command line tools (the script offers to install them). Open Terminal, type `bash ` with a space, drag `build.command` into the window, and press Return. If it stops, the reason is in `build.log`. After each code change, add Fang to Input Monitoring again.

To publish a version, change the number in `VERSION` and push to `main`. GitHub builds it, tests it and adds it to Releases.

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
