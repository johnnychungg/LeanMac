<div align="center">

<img src="Docs/images/icon.png" alt="LeanMac icon" width="112">

# LeanMac

**Battery care, system monitoring and everyday Mac tools in one menu bar app.**

A native, open-source app for Apple Silicon Macs. Keep charging under control, see what your Mac is doing, manage windows and clean up files from one place.

[**Download for macOS**](https://github.com/johnnychungg/LeanMac/releases/latest) · [Explore features](#features) · [Installation](#install) · [Build from source](#build-from-source)

[![Apple Silicon · macOS 14+](https://img.shields.io/badge/macOS-Apple%20Silicon%20·%2014%2B-black?style=flat-square&logo=apple)](#install)
[![GPL-3.0-only](https://img.shields.io/badge/license-GPL--3.0--only-blue?style=flat-square)](LICENSE)

<br>

<img src="Docs/images/overview.png" alt="Overview showing battery, quick actions and RAM pressure" width="260">&nbsp;
<img src="Docs/images/tools.png" alt="Utilities showing Keep awake, Reduce effects and window shortcuts" width="260">&nbsp;
<img src="Docs/images/monitor.png" alt="Hardware Monitor showing CPU, RAM pressure, GPU, battery, SSD and network" width="260">

</div>

## Your Mac, at a glance

| Overview | Hardware | Tools | Cleaner |
| --- | --- | --- | --- |
| Battery, CPU, RAM, temperature and displays as tiles, plus one-click actions | Battery care, display controls and a live monitor | Keep awake, window tools, startup items and energy use | Junk, app uninstall and large files |

LeanMac is written in Swift and lives in the menu bar. It is free and open source, with no account, ads, subscription or telemetry. Use the features you need and grant permissions as you go.

## Features

### 🔋 Battery

- **Charge limit.** Set the same 80–100% limit as **System Settings → Battery** on supported Macs. macOS applies it even when LeanMac is closed. On other supported hardware, LeanMac can manage charging through its optional SMC helper.
- **Hold around a level.** Choose 50–70% in five-point steps on compatible Macs with the helper. LeanMac may discharge the battery while connected to power to bring it into the target range. macOS takes over when the Mac sleeps or LeanMac quits.
- **Calibration.** Start a cycle or enable automatic calibration every 30, 45 or 60 days in **Hardware → Battery**. On supported Macs with the helper, LeanMac can discharge while plugged in. Otherwise, unplug to discharge to 20%, then reconnect. LeanMac restores the previous limit after calibration.
- **Return to limit after a full charge.** Enable the option to use battery power down to the macOS limit after the battery reaches 100% and finishes charging. This requires the charge helper and supported hardware. It can also run after a manually requested full charge.
- **Stay awake with the lid closed.** Keep the Mac running with the lid shut, for example with an external display or during a long download. It also stops idle sleep. The mode turns itself off at 10% battery, when LeanMac quits or crashes, and on unplug if you limit it to adapter power. It needs the SMC helper. Do not carry a closed Mac in a bag while it is on.
- **Battery details.** View health, cycle count, temperature, adapter power and charging history. The LeanMac-managed limiter also offers a temporary 100% top-up.

### 📊 Hardware Monitor

- **Live readings.** Track CPU and GPU utilization, RAM pressure, temperatures, fan speeds, SSD space and network activity. Use the ⓘ beside RAM to see how pressure is estimated. The RAM tile also shows its temperature when a supported sensor is available and used / total memory otherwise.
- **Menu bar metrics.** Choose Icon only, Compact or Custom and show the system readings you want beside the LeanMac icon.

### 🧰 Windows, displays and shortcuts

- **Window snapping and switching.** Snap windows to halves and corners, move them between displays, or use ⌘Tab to browse live thumbnails. The switcher can show only windows on the current display.
- **Display controls.** Change brightness, resolution and refresh rate. Use ⌘F1 / ⌘F2 for brightness on the display under the pointer. Display mode changes revert after 15 seconds if you leave them unconfirmed.
- **Annotated screenshots.** Capture an area with ⌘⇧4, then draw, add text, pixelate or redact before copying or saving. If the native macOS shortcut still takes precedence, disable **Save picture of selected area as a file** in **System Settings → Keyboard → Keyboard Shortcuts → Screenshots**.
- **Utilities.** Keep the Mac awake, reduce motion, transparency and window animations, cut and paste in Finder with ⌘X / ⌘V, manage startup items and see which apps are using the most energy. Customize shortcuts in **Settings → Shortcuts**.
- **Sleep Guard.** Let LeanMac turn off Bluetooth when you close the lid and restore it when your Mac wakes. You can also see a report of the last sleep.

### 🧹 Cleaner

- **Junk.** Review caches, logs, crash reports, Trash and Xcode DerivedData when present. A **≥** next to Trash size marks a subtotal when Finder provides sizes for only some items. Emptying Trash requires a separate confirmation and deletes its contents permanently.
- **Uninstall.** Each row shows the combined size of the app and its matched files before you select it. LeanMac moves both into Trash using your current permissions. macOS-protected app containers and ambiguous matches stay in place. If an item cannot be moved, you can reveal it in Finder.
- **Large files.** Find large files in your personal folders and choose which ones to move to Trash.

### 🎨 Look and feel

- **Bento layout.** Each area has its own color, so a tile tells you what it is before you read it: green for battery, blue for CPU, purple for memory, orange for heat, cyan for displays and amber for the cleaner. Big readings use rounded, tabular digits.
- **Floating tab bar.** A pill bar at the bottom switches between Overview, Hardware, Tools and Cleaner. A sliding indicator follows your choice, and content fades out above the bar instead of scrolling under it.
- **Sized to your screen.** The popover is 400 points wide and grows with the screen height, up to 720 points, so more fits without scrolling.
- **Text size.** Choose Small, Default or Large in **Settings → General**.
- **Motion that respects your settings.** Tabs and sections slide with a short spring. With **Reduce motion** on in System Settings, LeanMac uses a quick fade instead.
- **Appearance and languages.** Light, Dark or automatic, with duotone icons. The interface is available in English, Vietnamese, Japanese, Simplified Chinese, Korean and Spanish.

## Install

**Requirements** — an Apple Silicon Mac with macOS 14 Sonoma or later. Some hardware and charging controls depend on model and macOS support.

1. Download the DMG from [GitHub Releases](https://github.com/johnnychungg/LeanMac/releases/latest).
2. Open the DMG and drag **LeanMac.app** to **Applications**.
3. Open LeanMac. The app is self-signed and is distributed without Apple notarization. If macOS blocks the first launch, go to **System Settings → Privacy & Security** and choose **Open Anyway**.
4. Open **LeanMac → Settings → Permissions** to grant access for the features you use.

| Permission | Used for |
| --- | --- |
| Accessibility | Window snapping, the window switcher, Finder cut and paste, and global shortcuts |
| Screen Recording | Window thumbnails and annotated screenshots |
| Bluetooth | Sleep Guard's Bluetooth controls |
| Administrator approval | Installing or removing the optional SMC helper for adapter control, LeanMac-managed charging and the lid-closed awake mode |

The macOS Charge Limit works without the SMC helper. When a new LeanMac version ships a newer helper, **Hardware → Battery** shows **SMC Helper update required**. Reinstalling it asks for administrator approval once. LeanMac can check for signed updates under **Settings → Updates**. For a manual update, use the latest DMG. Version 1.5.0 also supports signed DMG updates for future releases. Self-built copies are updated by rebuilding from source.

## Updates, privacy and security

LeanMac’s optional update check talks to GitHub. Before installing an update, LeanMac verifies the signed metadata, the download checksum and the app's signing identity.

The optional helper uses a user-specific sudoers entry restricted to fixed commands. Some hardware features rely on private macOS interfaces and may be unavailable after an OS update or on a different model. See the [security policy](.github/SECURITY.md), [update design](Docs/adr/0004-update-check.md) and [third-party notices](Docs/third-party.md).

## Build from source

```bash
git clone https://github.com/johnnychungg/LeanMac.git
cd LeanMac
./Scripts/setup-signing-identity.sh
./build.sh
```

Use the same signing identity on subsequent builds to preserve macOS permissions. Run `./build.sh --dev --no-run` for a contributor build with hardware writes disabled. Run `swift test` with full Xcode. To render every screen to PNG files for a visual check, run `LEANMAC_SNAPSHOT_DIR=/path/to/folder swift test --filter UISnapshotTests`. It uses fake battery data and never touches the SMC. App logs are in `~/Library/Logs/LeanMac/leanmac.log`.

## Contributing

Start with the [contributing guide](.github/CONTRIBUTING.md) and the [architecture overview](Docs/ARCHITECTURE.md). Use [GitHub Issues](https://github.com/johnnychungg/LeanMac/issues) for bugs or ideas and the [security policy](.github/SECURITY.md) for private reports. Translators can follow the [localization guide](App/Bundle/Localization/README.md).

Maintainers can find the [changelog](Docs/CHANGELOG.md) and [release procedure](Docs/releasing.md) in the repository.

## License

LeanMac is distributed under [GPL-3.0-only](LICENSE). It is a modified version of [HyperMac](https://github.com/mrgoose000000-gif/HyperMac) v1.9.8 (GPL-3.0), changed from 2026-11-26 onward. The bundled SMC utility is derived from [smcFanControl](https://github.com/hholtmann/smcFanControl). Attribution and licenses for bundled code are listed in [third-party notices](Docs/third-party.md).
