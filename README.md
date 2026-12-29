# FanForMac

[Download for Apple silicon](https://github.com/zbuzhi/FanForMac/releases/latest) · [简体中文](README.zh-CN.md) · [Hardware validation](docs/validation.md) · [Roadmap](docs/roadmap.md)

FanForMac is a native macOS menu bar monitor with a timed fan boost. Pin up to three readings, or keep only the fan icon and open the panel when you need it. It uses SwiftUI, AppKit, Mach and IOKit, with no external dependencies or network requests.

<p align="center">
  <img src="docs/dashboard-en.png" width="355" alt="System resource bars, temperatures, battery and timed fan boost">
  <img src="docs/settings-en.png" width="355" alt="Choose panel metrics and menu bar readings separately">
</p>

The previews use sample data. The app follows your system language and appearance.

## Quick start

Requires an Apple silicon Mac running macOS 15 or later. The [latest release](https://github.com/zbuzhi/FanForMac/releases/latest) includes the app ZIP and its SHA-256 checksum. The app is ad hoc signed and has no Apple notarization. macOS may block it on first launch.

To build from reviewed source, install Xcode and run these commands from the project directory.

```sh
./build.sh
open FanForMac.app
```

Click the fan in the top menu bar. The app has no Dock window. Use the gear to select metrics, adjust the 1, 2 or 5 second panel refresh interval, or opt into launch at login. The power button quits the app. Move the app to a stable location before enabling launch at login.

## New in 0.2

- Click CPU or Memory to rank the top five accessible processes. The list updates every 3 seconds only while open. CPU uses one logical core as 100%. Memory uses physical footprint. Names stay in memory.
- System memory pressure is independent of RAM utilization. It uses kernel notifications and needs no polling when pinned by itself.
- Choose your pins under **Display**, then use **Menu bar** to reorder them or select a compact two-row layout.
- **Alerts** are opt-in. The initial rules are CPU at or above 85°C for 60 seconds and disk free space below 10%. Each episode fires once. The default cooldown after a previous alert is 30 minutes. Thresholds, duration and cooldown are adjustable. A menu warning remains available if notifications are denied. Alerts never trigger fan control.

## What you can see

- CPU usage and the last 30 samples, estimated memory in use, swap, and startup data volume usage. Free space below 10% is highlighted.
- Download and upload rates from local Wi-Fi and Ethernet counters. No IP lookup, packet capture or bandwidth test.
- CPU, GPU and battery temperature estimates, charge, power source, battery health and cycle count. Hover over battery values for details. A leading **≈** marks estimated health.
- Actual fan rpm and each fan’s own maximum. A pinned fan value shows the fastest fan. A dash means data is unavailable or a second sample is pending.

The icon-only default stops polling while the panel is closed and no boost or alerts are active. Closed-panel pins normally refresh every 5 seconds. With only alerts enabled, CPU temperature is checked every 15 seconds and free space every 60 seconds. Battery and storage reads are cached for 15 and 30 seconds. Preferences stay in UserDefaults. CPU history stays in memory.

## Fan control

**Mac15,7** has been observed completing a timed boost and returning to automatic mode. An additional 19 MacBook Pro identifiers have experimental support with model and hardware checks. See the [validation matrix](docs/validation.md) before use. Other models and unexpected layouts stay read-only. Available sensors vary by hardware and OS.

Quit other fan control tools first. Select **30 seconds, 1, 3 or 5 minutes**, then **Run at full speed**. Approve the macOS administrator prompt. Firmware can take up to 18 seconds to release control. Closing the panel keeps the timer running in the menu bar. Use **Stop and restore** to finish early.

The helper sets each fan to its own firmware maximum. It checks each target and reports full speed only when all measured speeds reach at least 95% of their limits. It attempts to restore automatic control on timeout, cancellation, sleep, app exit or errors. A forced helper kill or a firmware failure can interrupt recovery. See [Recovery and permissions](SECURITY.md).

## Development

```sh
./build.sh test       # simulations, metrics, helper integrity and syntax
./build.sh preview    # render the README images from sample data
./build.sh package    # build, verify and create a ZIP and SHA-256 file in dist/
FanForMac.app/Contents/MacOS/fanctl status
```

CI runs the build and packaging checks on a macOS runner. Tests do not request administrator access or change fan settings. See [implementation and hardware checks](docs/validation.md) before proposing a new model.

## References

The [AppleSMC fan research](https://github.com/agoodkind/macos-smc-fan/blob/main/docs/research.md) and [Stats M3 discussion](https://github.com/exelban/stats/issues/2928) document the firmware handshake. [MacFanControl](https://github.com/raminsharifi/MacFanControl) reports measurements for the same model. These private interfaces can change with system updates.
