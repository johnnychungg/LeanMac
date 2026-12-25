# Changelog

## 1.10.1 - 2026-12-25

LeanMac 1.10.1 keeps the Christmas look on through the new year. No helper reinstall is needed.

### Changed

- **Christmas look.** It now stays from 20 December to 6 January instead of ending on 26 December, and goes back to the usual look by itself on 7 January.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 5 is unchanged.

## 1.10.0 - 2026-12-25

LeanMac 1.10.0 dresses up for Christmas and cleans up the display list. No helper reinstall is needed.

### Added

- **Christmas look.** From 20 to 26 December the popover turns red, pine green and gold, with snow on the tiles, a garland of lights and a small winter scene behind the tab bar. It works in Light and Dark and goes back to the usual look by itself on 27 December. Nothing is animated, so it costs no battery, and warnings keep their own colors.

### Fixed

- **Displays** (Overview, and Hardware → Displays). A monitor that was unplugged or turned off stayed in the list as "Display is off". It now disappears from the list and from the display count.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 5 is unchanged.

## 1.9.1 - 2026-12-23

LeanMac 1.9.1 brings a calmer look with one green accent, and a chart next to the live readings. No helper reinstall is needed.

### Added

- **Charts for live readings** (Overview, and Hardware → Monitor). CPU, RAM, GPU, fan, network and temperature draw their recent activity as a line. Battery and SSD show their level as a ring or a bar. The lines fill in while the popover is open and stay for 10 minutes after you close it; LeanMac does not measure more often in the background for them.
- **Battery charts** (Hardware → Battery). The charge level is a ring, health, cycles and temperature have small gauges, and **Battery history** starts with a chart of the recorded charge level.
- **Size and power bars.** Cleaner → Junk compares the size of each category, and Tools → Processes compares the power use of each app.

### Changed

- **New colors.** Tiles are translucent on a soft green glow instead of having one color per area. A tile turns amber, orange or red only when its reading is abnormal, so a warning now stands out. CPU and GPU change color only when the load stays high for about 10 seconds.
- **Light appearance.** Tiles are off-white instead of pure white to reduce glare, and secondary text has more contrast.
- **Icons** use one color and follow the text around them.

### Fixed

- **Tab bar.** The icon of the selected tab was hard to see against its background in both Light and Dark.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 5 is unchanged.
- LeanMac 1.6.4 and later install this release by themselves.

## 1.8.2 - 2026-12-22

LeanMac 1.8.2 shows more accurate battery health and wear. No helper reinstall is needed.

### Changed

- **Battery health and wear** (Hardware → Battery) are now calculated from the capacity macOS logs for the battery every day, compared with the design capacity. Before, the percentage came from System Settings while the mAh figure was a live reading, so the two did not match, and the live reading could move by several percent within a day. **Current capacity** replaces "Full charge now", and every figure on the card now adds up. Health can be lower than in System Settings; the card then shows that figure too. If macOS has no recent log, LeanMac uses the live reading and says so.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 5 is unchanged.
- LeanMac 1.6.4 and later install this release by themselves.

## 1.8.1 - 2026-12-22

LeanMac 1.8.1 keeps your battery history across restarts, stops badly timed battery alerts, and keeps the lid-closed mode on through short dock dropouts. No helper reinstall is needed.

### Changed

- **Battery health** (Hardware → Battery). The card with the capacity figures is now called **Battery health** instead of "Battery capacity" and uses the green battery color, so it stands apart from the cards below it.
- **Wear** is now shown as a percentage only. The mAh figure next to it came from the health macOS reports and did not match the difference between the design capacity and the full charge shown above it. The note on the card explains where each figure comes from.

### Fixed

- **Battery history** (Hardware → Battery). The history was cleared every time LeanMac started, and a false "100 %, on battery" entry was added. It now keeps the last 7 days across restarts and updates.
- **Lid-closed mode.** With the mode limited to adapter power, a dock that lost contact for a second or two ended the mode at once, which could put a closed Mac to sleep. LeanMac now waits 10 seconds before it treats the Mac as unplugged.
- **Battery alerts.** "External display in use on battery" could appear while the Mac was asleep, or seconds after waking it at a desk before the dock delivered power. Battery alerts are now held while the Mac sleeps, and the time asleep no longer counts as time on battery.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 5 is unchanged; if you have not updated the helper since 1.8.0, Hardware → Battery still asks for it.
- LeanMac 1.6.4 and later install this release by themselves.

### Known issues

- With the lid closed and the mode limited to adapter power, a dock dropout can still occasionally put the Mac to sleep if it coincides with the helper's own power check, which runs every 15 seconds. If your dock drops out often, turn off the adapter-only limit.

## 1.8.0 - 2026-12-18

LeanMac 1.8.0 stops repeated external-display notifications, lets a closed Mac sleep when the lid-closed mode turns off on battery, and tells you when another app keeps the Mac awake on battery. It ships helper version 5, so the helper needs a one-time reinstall.

### Added

- **Sleep blocked on battery.** If the screen has been off for 10 minutes on battery while another app keeps the Mac awake (for example a `caffeinate` started by another app, or audio playback), LeanMac names the app once, with the battery drop. Quit that app or plug in so the Mac can sleep. It follows the **Warn under 20% with external display** switch in Hardware → Battery, like the other battery alerts.
- **More detailed log** (Settings → Diagnostics). The log now records the version at launch, each notification, power-source changes, sleep and wake, lid-closed mode changes and display changes, with local timestamps, so reported problems can be traced.

### Fixed

- **External display alert.** "External display in use on battery" could repeat every 15 minutes all night, even after the display was unplugged. It now appears once each time the Mac runs on battery with an external display attached, and checks the displays live.
- **Lid-closed mode.** When the mode turned off with the lid already closed (for example, unplugging a dock with the lid shut while the mode is limited to adapter power), the Mac could stay awake on battery all night. It now goes to sleep, as if you had just closed the lid.
- **Sleep Guard.** A lid closed and reopened right away no longer sends a "slept 0h0m" report; sleeps under 5 minutes are skipped.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon.
- **Reinstall the helper.** This release ships helper version 5. After updating, Hardware → Battery shows **SMC Helper update required**; click Update and approve with your administrator password. Until then, LeanMac-managed charging, holding a lower level and the lid-closed mode are unavailable. The macOS charge limit keeps working without the helper.
- LeanMac 1.6.4 and later install this release by themselves.

## 1.7.4 - 2026-12-11

LeanMac 1.7.4 is a maintenance release. The app works exactly like 1.7.3; only the tools used to build and check it changed. No helper reinstall is needed.

### Changed

- **Build and release tools.** The localization check, the update-metadata check and the crash symbolicator are now written in Swift, so building LeanMac from source no longer needs Python. Contributors run `Scripts/check-l10n.swift` instead of `Scripts/check-l10n.py`.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 4 is unchanged; no reinstall is needed.
- LeanMac 1.6.4 and later install this release by themselves.

## 1.7.3 - 2026-12-10

LeanMac 1.7.3 shows steady fan speeds. No helper reinstall is needed.

### Fixed

- **Fan speed** (Hardware → Monitor → Fan). The speed changed on every refresh even when the cooling had not, because it showed each raw reading, which wobbles by about 1% around the speed macOS sets. The tile now shows the speed macOS sets for each fan, so it changes only when macOS speeds the fans up or slows them down. On Macs that do not report it, LeanMac shows the average of the last readings rounded to 50 rpm. Hover the tile to see each fan's set speed, measured speed and range.
- **Macs with several fans.** With three or more fans the tile shows the fastest fan and the number of fans. A fan that cannot be read shows "–" instead of hiding every fan, and LeanMac now reads up to eight fans.

### Changed

- **README in your language.** The README is now also available in Vietnamese, Japanese, Korean, Simplified Chinese and Spanish; pick a language at the top of the README. The English README remains the reference.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 4 is unchanged; no reinstall is needed.
- LeanMac 1.6.4 and later install this release by themselves.

## 1.7.2 - 2026-12-10

LeanMac 1.7.2 shows the battery's real health and capacity. No helper reinstall is needed.

### Added

- **Battery capacity** (Hardware → Battery). A new card shows the design capacity and the charge the battery holds when full today, both in mAh, how much it has worn (percent and mAh), and the cycle count against the cycles the battery is designed for.

### Fixed

- **Battery health** (Hardware → Battery → Health). Health always showed 100% on recent macOS versions, because the capacity values had moved in the battery's system data. Health now matches **Maximum Capacity** in System Settings → Battery: the capacity now compared with the design capacity. Until macOS reports its figure, LeanMac shows an estimate and says so. A new battery can read above 100%.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 4 is unchanged; no reinstall is needed.
- LeanMac 1.6.4 and later install this release by themselves.

## 1.7.1 - 2026-12-10

LeanMac 1.7.1 fixes the size of the Report a problem window. No helper reinstall is needed.

### Fixed

- **Report a problem** (Settings → Diagnostics → Report a problem…). The window opened far taller than the screen. It now opens at the size of the form, about 520 × 520 points, and can still be resized.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 4 is unchanged; no reinstall is needed.
- LeanMac 1.6.4 and later install this release by themselves.

## 1.7.0 - 2026-12-10

LeanMac 1.7.0 adds crash and error reporting, so problems can be found and fixed without users having to write them up. No helper reinstall is needed.

### Added

- **Automatic crash and error reports** (Settings → Diagnostics). When LeanMac crashes or hits an unexpected error, such as a failed update install or a charger command that did not apply, it sends a report to LeanMac's own report server. Crashes are picked up at the next launch. Reports are on by default; turn **Send crash and error reports** off to stop them and discard automatic reports that are still waiting to be sent.
- **Report a problem** (Settings → Diagnostics → Report a problem…). Describe what happened and attach up to five screenshots by choosing, dropping or pasting them. The report always includes the LeanMac log; **View log** shows exactly what will be sent. If the server cannot be reached, the report is kept and sent later.

### Privacy

- Before anything leaves your Mac, LeanMac removes your name, home folder, computer name, serial number, e-mail and network addresses from the log. Reports carry the app and macOS versions and the Mac model, and only the maintainer can read them. LeanMac sends at most one automatic report per problem per day.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 4 is unchanged; no reinstall is needed.
- LeanMac 1.6.4 and later install this release by themselves.

## 1.6.6 - 2026-12-10

LeanMac 1.6.6 stops false battery alerts while the charger is plugged in. No helper reinstall is needed.

### Fixed

- **Battery alerts** (Battery → Warn under 20% with external display). "External display in use on battery" and the low battery alerts could appear while the charger was plugged in, when the MagSafe or USB-C connector lost contact for about a second. LeanMac now alerts only after the Mac has run on battery, with no adapter attached, for at least a minute.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 4 is unchanged; no reinstall is needed.
- LeanMac 1.6.4 and later install this release by themselves.

## 1.6.5 - 2026-12-10

LeanMac 1.6.5 simplifies Settings → Updates and shows an **Update** button when a new version is out. No helper reinstall is needed.

### Changed

- **Update button** (popover header). When a newer version is available and is not installing by itself, an **Update** button appears next to the LeanMac name. Click it to install; it shows **Updating…** while the new version downloads.
- **Settings → Updates** now has two rows: the version with **Check now**, **Install** or **Skip**, and the **Install updates automatically** switch. Each row has its own icon.
- **Update checks always run**, at launch and then hourly. The **Check for updates automatically** switch was removed so that every copy learns about new releases. Turn off **Install updates automatically** if you prefer to install each version yourself.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 4 is unchanged; no reinstall is needed.
- LeanMac 1.6.4 installs this release by itself while its window is closed. LeanMac 1.6.3 and earlier need one manual install from Settings → Updates or the DMG.

## 1.6.4 - 2026-12-09

LeanMac 1.6.4 installs updates by itself. It checks at launch and then hourly, and restarts into a new version only while you are not using it. No helper reinstall is needed.

### Changed

- **Automatic updates** (Settings → Updates). When a new version is found, LeanMac downloads and verifies it, then restarts into it while its window is closed, no other LeanMac window is open and no Cleaner job is running. A notification names the new version after the restart. If LeanMac is busy, the update waits and **Restart now** appears in Settings → Updates. Turn off **Install updates automatically** to go back to a notification and the **Install** button. **Check now** and skipped versions never install by themselves.
- **Update checks** run at every launch and then at most once an hour, instead of once a day. Turn them off with **Check for updates automatically**.
- The checks on every update are unchanged: the signed metadata, the download checksum and the app's signing identity must all match, and a failed restart returns to the previous version, which then does not try that release again by itself. If an automatic install fails for any reason other than a network error, LeanMac does not retry that version by itself; **Install** still works.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 4 is unchanged; no reinstall is needed.
- LeanMac 1.6.3 and earlier only notify you about this release. Install it once from Settings → Updates (or the DMG); later versions install automatically.

### Known issues

- During the automatic restart the charge limit is briefly released and keyboard shortcuts stop for a few seconds, as with a manual update.

## 1.6.3 - 2026-12-09

LeanMac 1.6.3 fixes how the Cleaner handles the Trash, finds more files when uninstalling apps and clears its result messages. No helper reinstall is needed.

### Changed

- **Cleaning with the Trash selected** (Cleaner → Junk). When the Trash is part of the selection, the clean is permanent: the button reads **Empty Trash** when only the whole Trash is selected and **Delete permanently** otherwise, and selected caches and logs are deleted instead of being moved to the Trash. Without the Trash selected, items still move to the Trash and can be recovered. The confirmation lists what is deleted.
- **Result messages** (Cleaner). Success messages disappear after 8 seconds. Messages about failures stay until you dismiss them with ✕ or select another app.

### Fixed

- **Trash items were moved to the Trash.** When LeanMac could read the Trash, cleaning it moved its items to the Trash again instead of deleting them.
- **Uninstall leftovers** (Cleaner → Uninstall). Settings folders in `~/.config` named after the app and the app's crash reporter state are now removed with it.
- **Older LeanMac copies** could not be uninstalled. Only the running copy is refused now; removing an older copy keeps the running app's settings.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 4 is unchanged; no reinstall is needed.

## 1.6.2 - 2026-12-09

LeanMac 1.6.2 lets battery calibration run without unplugging the charger and makes the app uninstaller quit apps and clean up the Dock. No helper reinstall is needed.

### Changed

- **Battery calibration while plugged in** (Hardware → Battery → Calibration). On Macs that follow the macOS charge limit, with the SMC helper installed, calibration no longer asks you to unplug: LeanMac discharges to 20% on the adapter, charges to 100%, holds it for 15 minutes, restores your macOS charge limit and then discharges back to it. Unplugging the charger or changing the limit after the cycle cancels the final discharge. Without the helper, the card explains that you still need to unplug and use the battery down to 20%.
- **App uninstaller** (Cleaner → Uninstall). Apps that are open are now quit before they are moved to the Trash, instead of asking you to quit them first. Apps are quit normally, never forced: an app that does not quit within 30 seconds, for example because it asks to save a document, is left installed and named in the result.

### Fixed

- **Uninstalled apps stayed in the Dock.** A pinned app moved to the Trash kept its Dock icon and could not be opened. The uninstaller now removes it from the Dock (the Dock restarts briefly).
- **Uninstall leftovers.** Files named after the app's bundle ID with an extra suffix, such as helper preferences, cookies, updater caches and per-host preferences, are now included with the app's related files.
- **Calibration message at 100%.** After a brief unplug while macOS finished charging, the card kept showing "Plug in the charger to continue calibration." It now shows that the charge is finishing at 100%.
- **Removing the helper** while Stay awake with the lid closed was on logged a failed command to the already-removed helper. Nothing is sent to the helper after it is removed.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Helper version 4 is unchanged; no reinstall is needed after updating from 1.6.1.

### Known issues

- A full calibration takes several hours. While macOS tops off the last percent at 100% it can take 20–60 minutes before the 15-minute hold starts.

## 1.6.1 - 2026-12-08

LeanMac 1.6.1 ships a smaller, locked-down charge helper and fixes overlapping info bubbles. The helper must be reinstalled once after updating.

### Changed

- **Charge helper with its own SMC tool.** The helper no longer bundles the general-purpose `smc` utility from smcFanControl. LeanMac now builds a small tool that can only read and write the Apple Silicon charge keys, with the exact values the helper uses, so it cannot change fans or any other SMC setting.
- **Battery hints** (Hardware → Battery). Hold around a level now has an (i) button that explains it, and the note under Return to limit after full charge moved into its (i) button.

### Fixed

- **Info buttons.** Clicking an (i) button showed the system tooltip and the popover at the same time, so two bubbles overlapped. Only the popover appears now.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. Intel charge control (`BCLM`) is removed from the helper.
- **Reinstall the helper.** This release ships helper version 4. After updating, Hardware → Battery shows **SMC Helper update required**; click Update and approve with your administrator password. Until then, LeanMac-managed charging, holding a lower level and the lid-closed mode are unavailable. The macOS charge limit keeps working without the helper.

## 1.6.0 - 2026-12-07

LeanMac 1.6.0 brings a completely redesigned interface, an option to keep the Mac running with the lid closed and a safer charge helper. The helper must be reinstalled once after updating.

### Added

- **New Bento interface.** Every screen is rebuilt from color-coded tiles: green for battery, blue for CPU, purple for memory, orange for heat, cyan for displays and amber for the cleaner. Overview shows battery, CPU, RAM, temperature, Keep awake, Annotated screenshots and your displays at a glance.
- **Floating tab bar.** A pill bar at the bottom of the popover switches between Overview, Hardware, Tools and Cleaner with a sliding indicator. Content fades out above the bar instead of scrolling underneath it.
- **Popover sized to your screen.** The popover is 400 points wide and grows with the screen height, up to 720 points.
- **Stay awake with the lid closed** (Hardware → Battery → Sleep Guard). Keep the Mac running with the lid shut, for example with an external display or during a long download. By default it works only on the power adapter. It turns itself off at 10% battery, when LeanMac quits or crashes, and when you unplug in adapter-only mode. It also blocks idle sleep. Requires the updated helper. Do not carry a closed Mac in a bag while it is on.
- **Text size** (Settings → General). Choose Small, Default or Large for the popover and the shortcuts window.

### Changed

- **Motion.** Tabs and sections slide with a short spring. With Reduce motion on in System Settings → Accessibility → Display, they fade instead.
- **Typography.** The popover and Settings use a single type scale with an 11-point minimum, so captions are easier to read.
- **Settings.** Dividers stay visible, rows line up, Updates shows the current version and Menu bar items are always expanded.
- **Overview.** The Charge to 100% button moved out of Overview; use Temporary 100% top-up in Hardware → Battery.

### Fixed

- **Battery safety when LeanMac hangs.** If the app froze (not crashed) while the helper had cut the adapter, the battery could drain until the Mac shut down. The helper now restores the adapter at 10% or lower on its own and refuses to start discharging there.
- **Helper removal** (Settings → Advanced). On Macs that use the macOS charge limit, removing the helper stopped halfway and left it installed. Removal now completes and also turns off Hold around a level and Return to limit, which need the helper.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon.
- **Reinstall the helper.** This release ships helper version 3. After updating, Hardware → Battery shows **SMC Helper update required**; click Update and approve with your administrator password. Until then, LeanMac-managed charging, holding a lower level and the lid-closed mode are unavailable. The macOS charge limit keeps working without the helper.

### Known issues

- If the Mac crashes or loses power while the lid-closed mode is on, sleep stays disabled after the restart until LeanMac launches again. Open LeanMac once, or run `sudo pmset -a disablesleep 0` in Terminal.

## 1.5.0 - 2026-12-04

### Added

- **Automatic return to the charge limit** (Hardware → Battery). On supported Macs with the charge helper, enable the option to discharge to the macOS charge limit after the battery reaches 100% and finishes charging. LeanMac must be running while the Mac is awake.

### Changed

- **Updates.** This release accepts signed DMG updates in addition to ZIP updates. The 1.5.0 release includes a ZIP to support automatic upgrades from earlier versions.

- **Reduce effects** (Tools → Utilities) also enables Reduce Motion and Reduce Transparency. Turn it off to restore the previous settings. If it was already enabled before updating, turn it off and on to apply the new options.
- **Battery calibration** (Hardware → Battery) is available with macOS charge limits. Enable periodic calibration to start it when due. When the helper cannot control the adapter, unplug the charger to discharge and reconnect it at 20%. LeanMac restores the macOS limit after calibration.
- **Battery settings** show calibration and Sleep Guard without expanding Advanced.

### Known issues

- The automatic return option detects a completed full charge and can also act after a manually requested full charge.

## 1.4.0 - 2026-12-02

### Added

- **Hold around a level** (Hardware → Battery). On compatible Macs with the SMC helper, choose 50–70% in five-point steps. LeanMac may discharge the battery while plugged in to reach the displayed range. macOS takes over when the Mac sleeps or LeanMac quits.
- **RAM pressure** in Overview, Hardware → Monitor and the optional menu-bar reading. Overview and Monitor show the macOS pressure status and an explanation beside RAM. Monitor shows RAM temperature when available and used / total memory otherwise.

### Changed

- **Duotone icons** give navigation, hardware readings, Cleaner and utilities distinct marks in Light and Dark. Cleaner uses a brush and collection tray.
- **Charge limit** (Hardware → Battery). Supported Macs use the same 80–100% limit as System Settings. The native limit works with LeanMac closed and requires no helper.
- **Battery history** groups repeated readings and shows a compact, paginated history.
- **Uninstall** shows the full size of each app and its matched files before selection. The action moves both to Trash with a single confirmation. Protected app containers are left in place. Items macOS blocks can be revealed in Finder.
- **Reduce effects** is directly visible in Tools → Utilities.

### Fixed

- **CPU readings** retain the last sample while switching tabs and refresh as soon as a new sample is available.
- **Trash** stays selectable when Finder can count items but cannot measure them all. A size marked **≥** includes the files Finder could measure. Empty Trash still asks for confirmation.
- **Cleaner** hides Xcode DerivedData when the scan finds no entries.

### Compatibility and upgrade

- Requires macOS 14 or later on Apple Silicon. The macOS Charge Limit and lower hold controls appear when the hardware and OS support them.
- The helper shipped with the previous public release remains compatible. macOS can occasionally charge to 100% to keep its battery reading accurate.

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
