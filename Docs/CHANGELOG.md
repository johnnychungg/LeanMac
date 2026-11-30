# Changelog

## 1.2.5 - 2026-11-30

This release combines the improvements previously published in 1.2.3 and 1.2.4 with the latest release workflow changes.

### Changed

- **Monitor.** CPU, RAM, and GPU show a label at every severity. Overview uses the same CPU and RAM labels. RAM severity is based on macOS memory pressure.
- **Hardware readings.** Battery shows its power state or low-charge warning. SSD labels storage availability. The fan row distinguishes spinning, stopped, and unavailable readings.
- **GitHub Releases.** The Latest link points to the current stable release.

### Fixed

- **Battery overview.** “On battery” appears once when unplugged. LeanMac still shows calibration progress when a calibration is running.
- **Charge limit status.** LeanMac distinguishes charging above the configured limit, applying the limit, and stopped charging. macOS can occasionally charge to 100% to keep its battery-level estimate accurate.
- **Temperature sensors.** In Vietnamese, the pagination buttons read “Trước” and “Sau”.

## 1.2.2 - 2026-11-30

### Changed

- **Automatic updates.** LeanMac now checks GitHub Pages for signed update information. The app verifies the update information, download checksum, and app signature before installing an update.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon.
- This is the bridge release for LeanMac 1.2.1 and earlier. Install 1.2.2 through the in-app updater, reopen LeanMac, then check for updates again.
- For manual installation, open the DMG and drag LeanMac to Applications.

## 1.2.1 - 2026-11-30

### Changed
- **Monitor.** Temperatures use green, yellow, orange and red, with transitions at 65, 75 and 85 °C. RAM and SSD capacities match their percentage colors. RAM uses macOS memory pressure alongside usage.
- **Brightness shortcuts.** Enable cursor-based brightness in Hardware → Displays and use ⌘F1 or ⌘F2 on the display under the pointer. Plain F1 and F2 are available to macOS.

### Fixed
- **Menu bar items.** The switches in Hardware → Monitor now align. Temperature updates automatically without a manual refresh button.

## 1.2.0 - 2026-11-27

- Refresh LeanMac interface and improve display and cleanup workflows
- Tools: warn when another app holds Secure Input and blocks shortcuts, with a Quit button
- README: soften the permissions hub description
- README: current screenshots, fuller feature list, languages section
- README: three demo screenshots at the top, text-only feature list

All notable changes to LeanMac. Versions follow [Semantic Versioning](https://semver.org); every release is signed, see [releasing.md](releasing.md).

## 1.1.8 - 2026-11-26

### Added
- **Six interface languages.** Settings > Language is now a dropdown with English, Tiếng Việt, 日本語, 简体中文, 한국어 and Español, including the macOS permission prompts. Translations are new and welcome for native-speaker review.

### Changed
- The language row, README and translation guide list the new languages.

## 1.1.7 - 2026-11-26

### Added
- **Display tuning** (Hardware > Displays). Compares your displays by UI points per inch, matches them to the built-in screen, picks each display's best refresh rate and flags modes that macOS resizes. Applying changes asks you to confirm and goes back automatically after 15 seconds, so a bad mode can never trap you.
- **Appearance**: Auto, Light and Dark now take effect immediately, and the header logo follows the chosen scheme.

### Changed
- Updates card shows just the version, and its buttons no longer squeeze the message.
- The "Charge locked at N%" notification appears once per lock, not on every launch (at least 12 hours apart).
- The network row in Monitor is labelled "Network".
- The popover no longer shows the arrow that pointed at the menu bar icon.

## 1.1.0 - 2026-11-26

First public release.

### Added
- **Signed updates.** LeanMac tells you when a new version exists, and downloads and installs it only after you press Install. The update manifest is signed, the download is checked against its SHA-256 and the app's code signature, and downgrades are refused.
- **Fan speeds** in the Monitor tab (read only; fans are never controlled). Idle fans show "Idle, fans stopped".
- The header shows the colored logo and the app version.
- The helper row in Settings shows Installed, Update needed or Not installed, and a newer helper is detected and offered automatically.

### Changed
- Cleaner lists only what it can clean; folders owned by macOS are hidden instead of shown locked.
- The "Last sleep" report follows the interface language.
- The Appearance label no longer wraps.
