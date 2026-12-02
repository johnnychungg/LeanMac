<div align="center">

<img src="Docs/images/icon.png" alt="LeanMac icon" width="120" height="120">

# LeanMac

**One small menu bar app for the things your Mac should have done for you.**
Charge limit, window snapping, a better ⌘Tab, live system stats, screenshots and a safe cleaner, in plain Swift.

[![Stable release 1.3.2](https://img.shields.io/badge/release-1.3.2-2ea88c?style=flat-square)](https://github.com/johnnychungg/LeanMac/releases/tag/v1.3.2)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue?style=flat-square)](LICENSE)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?style=flat-square&logo=apple)](#install)
[![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-native-black?style=flat-square&logo=apple)](#install)
[![Swift](https://img.shields.io/badge/Swift-5.9-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![No telemetry](https://img.shields.io/badge/telemetry-none-2ea88c?style=flat-square)](#privacy-and-trust)

[**Download LeanMac 1.3.2**](https://github.com/johnnychungg/LeanMac/releases/tag/v1.3.2) ·
[Features](#features) · [Install](#install) · [Build from source](#build-from-source) · [Contributing](#contributing)

<br>

<img src="Docs/images/overview.png" alt="Overview: battery, quick actions and system metrics" width="260">&nbsp;
<img src="Docs/images/tools.png" alt="Tools: keep awake, window snapping, switcher, screenshots" width="260">&nbsp;
<img src="Docs/images/monitor.png" alt="Hardware Monitor: color-coded readings, status labels, fan speed and network" width="260">

</div>

Tools shows LeanMac 1.3.1. Overview and Monitor show LeanMac 1.2.6.

## About LeanMac

LeanMac lives in your menu bar and replaces a handful of single-purpose utilities with one light app.
It is **open source and free forever**: no ads, no account, no subscription, no "pro" tier, no telemetry.

It is a **vibe-coded** project, built in the open for the Mac community. That makes honesty important, so the
[trust notes](#privacy-and-trust) below say plainly what it touches and what is still rough. Issues and pull requests
are very welcome.

## New in 1.3.2

LeanMac keeps a controlled discharge active when macOS reports the adapter as disconnected. This fixes repeated
adapter switching at the 70% setting and prevents false external-display battery alerts. The existing helper
works with this release.

## Features

### 🔋 Battery
- **Charge limit**: on supported Macs, LeanMac reads and changes the same 80–100% limit as **System Settings → Battery**. macOS keeps the setting when LeanMac closes and may occasionally charge to 100% to keep its battery-level estimate accurate. Macs without the system control can use LeanMac's helper-based limiter.
- **Hold around a level**: on Macs with adapter control, opt in under **Hardware → Battery** and choose 50–70% in 5-point steps. LeanMac targets within two percentage points of the selected level while awake and returns control to macOS when the Mac sleeps or the app quits.
- **Temporary 100 % top-up** for the days you need a full battery, then it locks again by itself.
- **Battery calibration**, on demand or periodically.
- Health, cycle count, battery temperature, adapter wattage and time remaining.
- Alerts when the battery runs hot, or drops below 20 % with an external display connected.
- A **safety watchdog**: if LeanMac is killed, the helper releases the lock by itself after about 30 seconds.
- **Battery history** shows five events per page. It records changes to charging, the adapter connection, the selected limit and charge-control failures.

### 🧰 Tools
- **Window snapping** with the keyboard: halves, corners, centre and maximize, plus **moving windows between displays**, either keeping the window size or scaling it to the destination display.
- **Window switcher** on ⌘Tab: several rows with live thumbnails, grid navigation, quit or close from the switcher, and the option to show only windows on the current display.
- **Annotated screenshots** (⌘⇧4): drag an area, draw with pen, highlighter and text, **pixelate** or cover sensitive areas with an **opaque redaction**, then copy to the clipboard or save to Downloads/Screenshots. Existing custom shortcuts are preserved. If macOS still opens its own capture tool, disable **Save picture of selected area as a file** in System Settings → Keyboard → Keyboard Shortcuts → Screenshots.
- **Finder cut and paste** (⌘X, ⌘V), which Finder never had.
- **Keep awake** from 15 minutes to infinite, and an advanced **Reduce effects** option for turning off selected animations.
- **Sleep Guard**: turns Bluetooth off when the lid closes and restores it on wake, so a sleeping Mac does not wake itself, and shows a report of the last sleep.
- **Startup items and processes**: manage LeanMac launch at login and Launch Agents, open macOS Login Items, and see which apps use the most energy.
- **Customizable shortcuts**: change, add or disable any key combination, with warnings when one clashes with a macOS shortcut or another LeanMac action.

### 📊 Monitor
- Show CPU, RAM, GPU, temperature or network rates alongside the LeanMac icon using the Icon only, Compact or Custom preset.
- The RAM reading estimates Memory Pressure as 100% minus macOS system-wide available memory. Its color follows the kernel's Normal, Warning or Critical state. Hardware Monitor shows RAM temperature when a supported sensor is available and used / total RAM otherwise. CPU and GPU display utilization.
- The Monitor tab shows battery status, SSD space, network speed, read-only fan speed and a searchable, paginated temperature sensor list.

### 🖥️ Displays
- Brightness, resolution and refresh rate for each connected display. Enable cursor-based brightness to use ⌘F1 / ⌘F2 on the display under the cursor.
- **Display tuning**: compares your displays by UI points per inch, matches them to the built-in screen, picks each display's best refresh rate and tells you which modes macOS resizes. Changes revert automatically after 15 seconds unless you confirm them.

### 🧹 Cleaner
- **Junk**: app caches, logs and crash reports, Trash and Xcode DerivedData, listed with sizes. Folders macOS owns are hidden instead of being shown locked.
- **Uninstall**: moves the selected app and its matched related files to the Trash using your current permissions. LeanMac uses the bundle identifier and exact app folder names, leaving ambiguous matches and macOS-protected app containers in place. If an item cannot be moved, LeanMac can reveal it in Finder.
- **Large files**: finds what is eating your disk.
- Selected files and apps move to the **Trash**. Emptying the Trash is a separate, permanent action.

### 🌐 Languages
The whole interface, notifications and macOS permission prompts are translated into **six languages**, picked from a dropdown in Settings:
**English · Tiếng Việt · 日本語 · 简体中文 · 한국어 · Español**.
On first launch LeanMac follows your macOS language; changing it in Settings applies instantly and is remembered. Translations are plain `.strings` files, so adding a language is a small pull request ([guide](App/Bundle/Localization/README.md)).

### ✨ And also
- **Signed, user-confirmed updates.** LeanMac tells you when a new version exists. It downloads and installs only after you press Install, and only if the download carries the maintainer's signature.
- **Light, dark and automatic appearance**, and **launch at login**.
- A **permissions hub** that shows which permissions are granted, why each is needed, and lets you grant them with one click.
- Small and quiet: it pauses sampling and background timers when the Mac sleeps.

**Deliberately left out** because they are risky or easy to get wrong: fan control, process freezing, virtual displays, clipboard history, mouse chords, hiding menu bar icons, disk speed tests.

## Install

1. Download and open the DMG from the [current stable release](https://github.com/johnnychungg/LeanMac/releases/tag/v1.3.2).
2. Drag **LeanMac.app** onto the **Applications** shortcut in the disk image.
3. **First launch.** LeanMac is signed with a self-signed identity and is **not notarized** (there is no paid Apple Developer account behind it), so macOS blocks the first start. Open **System Settings > Privacy & Security**, scroll down and press **Open Anyway**. If you prefer the terminal:
   ```bash
   xattr -dr com.apple.quarantine /Applications/LeanMac.app
   ```
4. Grant the permissions you want (below). Everything is optional; a feature without its permission simply stays off.

**Updating an existing installation:** Open Settings → Updates in LeanMac, or install the DMG from the latest release. Versions 1.2.2 through 1.2.6 use GitHub Pages to find a one-time migration update. After installing it, LeanMac checks the signed assets on the release marked Latest.

**Requirements:** macOS 14 Sonoma or newer, Apple Silicon.

**Updates.** Releases update themselves from the Settings page (once a day, can be turned off). Copies you build yourself
are signed with your own identity, so they cannot update in place; update those with `git pull` and a rebuild.

### Permissions

| Permission | Used for |
|---|---|
| Accessibility | Window snapping, the ⌘Tab switcher, Finder cut and paste, keyboard shortcuts |
| Screen Recording | Window thumbnails in the switcher, and screenshots |
| Bluetooth | Turning Bluetooth off when the lid closes (Sleep Guard) |
| Administrator password (once) | Installing the small helper that the charge limit needs |

## Privacy and trust

- **No telemetry, no accounts, no analytics.** The only network use is the optional update check against GitHub, at most once a day, with no identifiers ([ADR 0004](Docs/adr/0004-update-check.md)).
- **Updates are verified.** The update manifest is signed (Ed25519), the download is checked against its SHA-256, and the app bundle must match the running app's code signature. A downgrade is refused.
- **Privileged helper.** The charge limit writes to the SMC, which needs root. Installing it asks for your administrator password once and adds a small helper under `/Library/PrivilegedHelperTools/com.local.leanmac.*` and a sudoers rule limited to your user. The helper accepts a fixed set of commands. Without it, everything else still works. Details and the threat model: [SECURITY.md](.github/SECURITY.md).
- **Private macOS interfaces.** A few features use undocumented APIs that may break on any macOS update. They fail soft (the feature turns off). The list is in [Docs/third-party.md](Docs/third-party.md).
- **Honest status.** Battery behaviour (charge limit, calibration, sleep and wake) has been tested on a limited set of Macs. Watch the battery the first days and [report problems](https://github.com/johnnychungg/LeanMac/issues).
- **Display modes** revert after 15 seconds unless you confirm the change.

## Build from source

```bash
git clone https://github.com/johnnychungg/LeanMac.git && cd LeanMac
./Scripts/setup-signing-identity.sh   # once; keeps the Accessibility permission across rebuilds
./build.sh                            # builds, installs into /Applications and launches
./build.sh --dev --no-run             # contributor mode: no helper, no SMC writes
swift test                            # needs full Xcode
```

Requirements: macOS 14+, Xcode or the Command Line Tools, and OpenSSL 3 (`brew install openssl`) for the signing script.
Logs go to `~/Library/Logs/LeanMac/leanmac.log`. Architecture overview: [Docs/ARCHITECTURE.md](Docs/ARCHITECTURE.md).
The [release guide](Docs/releasing.md) covers release notes, README and demo updates, signing and publication.

## Contributing

Bug reports, ideas and pull requests are welcome. Please read [CONTRIBUTING.md](.github/CONTRIBUTING.md) first, and the
[Code of Conduct](.github/CODE_OF_CONDUCT.md). Report security problems privately, as described in [SECURITY.md](.github/SECURITY.md).
Coding agents should start from [AGENTS.md](AGENTS.md). Translations live in `App/Bundle/Localization`; fixes from native speakers are very welcome.

## Acknowledgements

- The bundled `smc` command-line tool comes from [smcFanControl](https://github.com/hholtmann/smcFanControl), by devnull and Michael Wilber (GPL-2.0-or-later). See [Docs/third-party.md](Docs/third-party.md).
- Thanks to every Mac utility that showed what is possible from a menu bar.

## License

Copyright (C) 2026 Johnny Chung. Released under the [GPL-3.0-only](LICENSE) license, so it stays free for everyone.
