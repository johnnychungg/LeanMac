# Changelog

## 1.3.2 - 2026-12-01

### Fixed

- **70% charge limit.** LeanMac keeps a controlled discharge active when macOS reports a power-source change while the adapter is still attached. It restores adapter power at the selected level or on unplug and avoids starting another cycle as the charge level rises.
- **External-display notifications.** LeanMac suppresses false on-battery alerts during a controlled discharge and rate-limits alerts across power-source changes.

### Compatibility and upgrade

- On Macs whose built-in limit starts at 80%, LeanMac can drain to 70% once. macOS may charge back to its built-in limit when the adapter is restored.
- The existing LeanMac helper works with this release.

## 1.3.1 - 2026-12-01

### Changed

- **Annotated screenshots.** The default shortcut is now ⌘⇧4. Existing custom bindings are preserved.
- **Battery settings.** The ⓘ buttons in Hardware → Battery explain how the macOS and LeanMac charge limits work.

### Fixed

- **Charge limit.** Lowering the limit in Hardware → Battery while plugged in now discharges the battery to the selected level and restores adapter power. The app shows progress while the battery drains.

### Compatibility and upgrade

- On Macs with an 80% minimum built-in limit, LeanMac manages the 70% setting while the app is running and the Mac is awake. It starts discharging again at 72% to avoid repeated adapter switching.
- The existing LeanMac helper works with this release.

## 1.3.0 - 2026-12-01

This release improves charging visibility, desktop tools, and update recovery.

### Added

- **Battery history.** Review recent charge, adapter and limit changes in Hardware → Battery. Clear the locally stored entries at any time.
- **Monitor.** Choose Icon only, Compact or Custom menu bar display, and browse temperature sensors by category.
- **Screenshots.** Cover private details with an opaque redaction before copying or saving.
- **Settings.** Preview diagnostics before copying them. Startup provides a shortcut to macOS Login Items.

### Changed

- **Cleaner.** Review related files individually and see the path of each installed copy. Removing an app comes before moving its selected related files.
- **Updates.** The app verifies signed metadata attached to GitHub Latest. Legacy Pages clients receive a one-time migration release.
- **Helper.** LeanMac requests helper v2 for advanced charge control. Settings → Advanced can remove it after restoring charging.

### Fixed

- Canceling calibration restores the adapter even if the disconnect command was still in progress.
- A failed updater swap or startup keeps the original app available for recovery.
- Display mode previews are saved permanently once confirmed.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. System-managed charge limits are offered on supported macOS versions.
- Open Settings → Updates in LeanMac 1.2.2 through 1.2.6 to upgrade directly. If you use LeanMac charge control, update the helper in Settings → Advanced when prompted.

## 1.2.6 - 2026-11-30

This release brings together the Monitor, battery status, and update improvements made since 1.2.2.

### Changed

- **Monitor.** CPU, RAM, and GPU show a label at every severity. Overview uses the same CPU and RAM labels. RAM severity follows macOS memory pressure.
- **Hardware readings.** Battery shows its power state or low-charge warning. SSD labels storage availability. The fan row distinguishes spinning, stopped, and unavailable readings.
- **Updates.** GitHub Latest points to the current stable release, and new deployments appear as LeanMac. The app reads signed update information from GitHub Pages. The release includes the DMG for manual installation and the ZIP for in-app updates.

### Fixed

- **Battery overview.** “On battery” appears once when unplugged. Calibration progress still appears during a LeanMac calibration.
- **Charge limit status.** LeanMac distinguishes charging above the configured limit, applying the limit, and stopped charging. macOS can occasionally charge to 100% to keep its battery-level estimate accurate.
- **Temperature sensors.** In Vietnamese, the pagination buttons read “Trước” and “Sau”.

## 1.2.2 - 2026-11-30

This release brings together the features and fixes from the earlier public versions of LeanMac.

### Changed

- **Appearance and Overview.** The redesigned Light and Dark modes retain the LeanMac logo. Overview offers quick access to a temporary full charge, a 30-minute Keep Awake session, and screenshots. The menu bar popover has no pointer, and the header shows the app version.
- **Monitor.** Temperatures update automatically and use green, yellow, orange, and red, with CPU transitions at 65, 75, and 85 °C. RAM uses macOS memory pressure alongside usage, and RAM and SSD capacity figures follow their percentage colors. Monitor includes readable fan speeds, network speed, searchable temperature sensors, and aligned menu bar switches.
- **Displays.** Display tuning matches UI sizes across displays and suggests refresh rates. Changes revert after 15 seconds unless confirmed. Enable cursor-based brightness in Hardware → Displays and press ⌘F1 or ⌘F2 to adjust the display under the pointer.
- **Battery and helper.** The charge-lock notification appears once per lock. Settings shows the helper's installation state and offers updates when available.
- **Cleaner and Tools.** Cleaner hides macOS-owned cache and log folders and asks for separate confirmation before emptying the Trash. Tools identifies apps using Secure Input when they block global shortcuts.
- **Languages.** Settings supports English, Tiếng Việt, 日本語, 简体中文, 한국어, and Español. The last-sleep report and permission prompts follow the selected language.
- **Automatic updates.** This is the first version that reads the signed update feed from GitHub Pages. LeanMac verifies the signed information, ZIP checksum, and app signature and asks before installing.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon.
- If you still use LeanMac 1.2.1 or earlier, install this DMG manually by dragging LeanMac to Applications. Reopen LeanMac and check for updates to continue in the app.
