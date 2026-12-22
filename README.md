<div align="center">

<img src="Docs/images/icon.png" alt="LeanMac icon" width="112">

# LeanMac

**Battery care, system monitoring and everyday Mac tools in one menu bar app.**

A native, open-source app for Apple Silicon Macs. Keep charging under control, see what your Mac is doing, arrange windows, tune your displays and clean up files from one popover.

[**Download for macOS**](https://github.com/johnnychungg/LeanMac/releases/latest) · [Features](#features) · [Shortcuts](#keyboard-shortcuts) · [Install](#install) · [Build from source](#build-from-source)

[![Apple Silicon · macOS 14+](https://img.shields.io/badge/macOS-Apple%20Silicon%20·%2014%2B-black?style=flat-square&logo=apple)](#install)
[![GPL-3.0-only](https://img.shields.io/badge/license-GPL--3.0--only-blue?style=flat-square)](LICENSE)

**English** · [Tiếng Việt](README.vi.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [简体中文](README.zh-Hans.md) · [Español](README.es.md)

<br>

<img src="Docs/images/overview.png" alt="Overview: battery, CPU, RAM, temperature and display tiles" width="260">&nbsp;
<img src="Docs/images/tools.png" alt="Tools: Keep awake and window feature tiles" width="260">&nbsp;
<img src="Docs/images/monitor.png" alt="Hardware Monitor: CPU, RAM, GPU, battery, SSD, fan and network tiles" width="260">

</div>

## At a glance

LeanMac lives in the menu bar and opens a single popover with four tabs:

| Tab | What you find there |
| --- | --- |
| **Overview** | Battery, CPU, RAM and temperature as tiles, one-click Keep awake and screenshot actions, and your displays |
| **Hardware** | **Battery** care and charge limits · **Displays** brightness, resolution and tuning · **Monitor** live readings and sensors |
| **Tools** | **Utilities** (Keep awake, window tools, Finder cut and paste, Reduce effects) · **Startup** items · **Processes** by energy use |
| **Cleaner** | **Junk** · **Uninstall** apps with their leftovers · **Large files** |

It is written in Swift, free and open source, with no account, ads or subscription. Every feature is optional: turn on what you need and grant permissions as you go.

## Features

### 🔋 Battery

- **Charge limit.** Set the same 80–100% limit as **System Settings → Battery** on supported Macs. macOS applies it even when LeanMac is closed and no helper is needed. On other supported hardware, LeanMac manages charging through its optional SMC helper.
- **Hold around a level.** Choose 50–70% in five-point steps on compatible Macs with the helper. LeanMac may discharge the battery while plugged in to reach the range. macOS takes over when the Mac sleeps or LeanMac quits.
- **Return to limit after a full charge.** When macOS finishes a 100% gauge refresh, LeanMac runs on battery until the limit is reached again. Requires the helper.
- **Temporary 100% top-up.** Charge to full once, for a trip, then go back to the limit (LeanMac-managed limiter).
- **Calibration.** Run it now or automatically every 30, 45 or 60 days: drain to 20%, charge to 100%, rest 15 minutes, then return to your charge limit. With the helper LeanMac runs the whole cycle while plugged in; otherwise it tells you when to unplug and reconnect.
- **Stay awake with the lid closed.** Keep the Mac running with the lid shut, for an external display or a long download. It also blocks idle sleep. It turns itself off at 10% battery, when LeanMac quits or crashes, and within about 10 seconds of unplugging if you limit it to adapter power (a dock losing contact for a moment normally does not end it). Requires the helper. If it turns off while the lid is already closed on battery, the Mac goes to sleep. Do not carry a closed Mac in a bag while it is on.
- **Sleep Guard.** Turn off Bluetooth when the lid closes to prevent Dark Wake and background heat, restore it on wake, and get a report of how much the battery drained during sleep (sleeps under 5 minutes are skipped).
- **Details and history.** Health and wear from the capacity macOS logs daily for the battery, compared with the design capacity (steadier than a live reading; System Settings can show a different percentage), design and current capacity in mAh, cycle count, temperature, adapter wattage, time remaining and a paginated charging history you can clear.
- **Alerts.** Notifications for low battery (20% and 10%), a battery hotter than 38 °C, an external display in use on battery (once each time you unplug), and an app keeping the Mac awake on battery after the screen has been off for 10 minutes.

### 🖥️ Displays

- **Brightness for every display.** Built-in and external displays get their own slider. ⌘F1 / ⌘F2 change the display under the pointer and show an on-screen indicator.
- **Resolution and refresh rate.** Pick HiDPI or native modes and any refresh rate macOS supports. A change you do not confirm reverts after 15 seconds.
- **Display tuning.** Analyze all connected displays and match their UI size and refresh rate in one step, with the same confirm-or-revert safety net.

<p align="center"><img src="Docs/images/displays.png" alt="Hardware → Displays: brightness, resolution, refresh rate and Display tuning" width="240"></p>

### 📊 Monitor

- **Live tiles.** CPU usage and temperature, RAM pressure (ⓘ explains how it is estimated) with RAM temperature or used / total memory, GPU, battery, SSD space, fan speed and network up/down. Every tile has a chart: recent activity as a line, levels as a bar.
- **Heat at a glance.** Thermal state, throttling and the hottest spot. **View all sensors** opens a searchable list of every temperature sensor.
- **Menu bar readings.** Show the icon only, a compact preset or a custom set of readings beside the LeanMac icon.

### 🪟 Windows, screenshots and utilities

- **Window snapping.** Halves, corners, maximize, center and restore with the keyboard, and move windows to the next or previous display. See [Keyboard shortcuts](#keyboard-shortcuts).
- **Window switcher.** ⌘Tab shows live thumbnails, including minimized windows. Use the arrow keys to move in the grid, **W** to close a window, **Q** to quit its app and **Esc** to cancel. It can show only windows on the current display.
- **Annotated screenshots.** Press ⌘⇧4 or F4, drag an area (hold Space to move it, Tab to switch screens), then add arrows, rectangles, pen or highlighter strokes and text, pixelate or redact. Copy with ⌘C, save to `Downloads/Screenshots` with ⌘S, undo with ⌘Z.
- **Finder cut and paste.** ⌘X then ⌘V moves files in Finder. Esc cancels.
- **Keep awake.** For 15 minutes, 30 minutes, 1 or 2 hours, or indefinitely, from Overview or Tools.
- **Reduce effects.** One switch for Reduce Motion, Reduce Transparency and lighter window animations. Turning it off restores your previous settings.
- **Startup items.** See and switch off third-party Launch Agents, optionally show Apple items, or jump to macOS Login Items.
- **Processes.** The apps using the most energy right now, with a quit button.
- **Secure Input warning.** If an app blocks keyboard shortcuts with Secure Input, LeanMac names it so you know what to quit.

### 🧹 Cleaner

- **Junk.** App caches, logs and crash reports, Trash and Xcode DerivedData when present. A **≥** before the Trash size means Finder could measure only some items. When the Trash is selected the clean is permanent: the whole Trash is emptied, or only the Trash items you pick are deleted, and caches or logs selected with it are deleted too.
- **Uninstall.** Search your apps; each row shows the size of the app plus its matched files. LeanMac quits the app if it is open, moves both to the Trash and removes the app from the Dock. macOS-protected containers and ambiguous matches stay in place, and items that cannot be moved can be revealed in Finder.
- **Large files.** Find files above a size you choose in your personal folders and move the ones you pick to the Trash.

Everything else goes to the Trash, so it can be recovered.

### 🎨 Look and feel

- **Bento layout.** Glass tiles of different sizes sit on a soft green glow. Color carries meaning: charts are green, and a tile turns amber, orange or red only when its reading is abnormal. Big readings use rounded, tabular digits.
- **Floating tab bar.** A pill bar with a sliding indicator switches tabs. Content fades out above it instead of scrolling underneath.
- **Sized to your screen.** The popover is 400 points wide and grows with the screen height up to 720 points.
- **Your settings, respected.** Light, Dark or automatic appearance; Small, Default or Large text; with **Reduce motion** on in System Settings, slides become quick fades.
- **Languages.** English, Vietnamese, Japanese, Simplified Chinese, Korean and Spanish.

<p align="center">
<img src="Docs/images/overview.png" alt="Overview in Dark appearance" width="240">&nbsp;
<img src="Docs/images/overview-light.png" alt="Overview in Light appearance" width="240">
</p>

## Keyboard shortcuts

Defaults are listed below. Change, add or disable any of them in **Settings → Shortcuts**; LeanMac warns about combinations that clash with macOS or with each other. Window shortcuts need the Accessibility permission.

| Action | Default |
| --- | --- |
| Left / right / top / bottom half | ⌃⌥← / ⌃⌥→ / ⌃⌥↑ / ⌃⌥↓ |
| Top left / top right / bottom left / bottom right | ⌃⌥U / ⌃⌥I / ⌃⌥J / ⌃⌥K (or keypad 7 / 9 / 1 / 3) |
| Maximize · center · restore | ⌃⌥↩ · ⌃⌥C · ⌃⌥⌫ |
| Next / previous display | ⌥⌘→ or ⌥⌘↑ / ⌥⌘← or ⌥⌘↓ |
| Switch windows | ⌘Tab or ⌥Tab (add ⇧ to go back) |
| Annotated screenshot | ⌘⇧4 or F4 |
| Brightness of the display under the pointer | ⌘F1 / ⌘F2 |

If ⌘⇧4 still opens the macOS screenshot tool, turn off **Save picture of selected area as a file** in **System Settings → Keyboard → Keyboard Shortcuts → Screenshots**.

## Install

**Requirements:** an Apple Silicon Mac with macOS 14 Sonoma or later. Some hardware and charging controls depend on the model and macOS version.

1. Download the DMG from [GitHub Releases](https://github.com/johnnychungg/LeanMac/releases/latest).
2. Open it and drag **LeanMac.app** to **Applications**.
3. Open LeanMac. The app is self-signed and not notarized by Apple. If macOS blocks the first launch, go to **System Settings → Privacy & Security** and choose **Open Anyway**.
4. Open **Settings → Permissions** and grant access for the features you use.

| Permission | Used for |
| --- | --- |
| Accessibility | Window snapping, the window switcher, Finder cut and paste and global shortcuts |
| Screen Recording | Window thumbnails and annotated screenshots |
| Bluetooth | Sleep Guard |
| Administrator approval | Installing or removing the optional SMC helper |

### The optional SMC helper

The helper is a small script installed with your administrator approval. A user-specific sudoers entry lets LeanMac run only its fixed commands. It enables adapter control, LeanMac-managed charging, holding a lower level, discharging while plugged in and the lid-closed awake mode. The macOS charge limit works without it. When a new LeanMac version ships a newer helper, **Hardware → Battery** shows **SMC Helper update required**; reinstalling asks for approval once. Remove it any time in **Settings → Advanced**.

### Settings

**General** holds language, appearance, text size and launch at login. **Updates** checks for and installs new versions. **Diagnostics** copies a report for bug reports. **About** shows the version and license and has a Quit button.

## Updates, privacy and security

LeanMac makes two kinds of network access. The update check talks only to GitHub. Crash and error reports go to LeanMac's own report server: crashes and unexpected errors are sent automatically, and **Settings → Report a problem…** lets you describe a problem and attach screenshots. Reports include the LeanMac log, the app and macOS versions and the Mac model; your name, home folder, computer name, serial number, e-mail and network addresses are removed on your Mac first, and only the maintainer can read reports. Turn automatic reports off in **Settings → Diagnostics**. Before installing an update LeanMac verifies the signed metadata, the download checksum and the app's signing identity. LeanMac checks at launch and then hourly, and installs a new version by itself while its window is closed, then tells you it was updated. Turn automatic install off in **Settings → Updates**; LeanMac then shows an **Update** button next to its name when a new version is out. Self-built copies are updated by rebuilding from source.

Some hardware features rely on private macOS interfaces and may stop working after an OS update or on a different model. See the [security policy](.github/SECURITY.md), the update design ([ADR 0004](Docs/adr/0004-update-check.md), [ADR 0005](Docs/adr/0005-automatic-update-install.md)) and the [third-party notices](Docs/third-party.md).

## Build from source

```bash
git clone https://github.com/johnnychungg/LeanMac.git
cd LeanMac
./Scripts/setup-signing-identity.sh   # once: creates the signing identity
./build.sh                            # builds, installs to /Applications and launches
```

Keep using the same signing identity so macOS keeps your permissions between builds.

| Command | Purpose |
| --- | --- |
| `./build.sh --no-run` | Package `build/LeanMac.app` without installing |
| `./build.sh --dev --no-run` | Contributor build: no helper, no SMC writes |
| `swift test` | Unit tests (needs full Xcode) |
| `LEANMAC_SNAPSHOT_DIR=/path swift test --filter UISnapshotTests` | Render every screen to PNG in Light and Dark with fake battery data |

App logs are written to `~/Library/Logs/LeanMac/leanmac.log`.

## Contributing

Start with the [contributing guide](.github/CONTRIBUTING.md) and the [architecture overview](Docs/ARCHITECTURE.md). Use [GitHub Issues](https://github.com/johnnychungg/LeanMac/issues) for bugs and ideas and the [security policy](.github/SECURITY.md) for private reports. Translators can follow the [localization guide](App/Bundle/Localization/README.md). Maintainers will find the [changelog](Docs/CHANGELOG.md) and the [release procedure](Docs/releasing.md) in the repository.

## License

LeanMac is distributed under [GPL-3.0-only](LICENSE). It is a modified version of [HyperMac](https://github.com/mrgoose000000-gif/HyperMac) v1.9.8 (GPL-3.0), changed from 2026-11-26 onward. Attribution and licenses for bundled code are listed in [third-party notices](Docs/third-party.md).
