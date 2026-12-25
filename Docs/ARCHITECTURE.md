# Architecture

LeanMac is a menu bar app split into four SwiftPM libraries and one executable. The split is enforced by `Scripts/check-architecture.sh`.

| Target | May import | Contains |
|---|---|---|
| `LeanDomain` | Foundation, CoreGraphics, Combine | Models, pure logic, **Ports** (protocols), localization, logging. No `Process`, AppKit or IOKit. |
| `LeanDesignSystem` | SwiftUI, AppKit | `Pal` color tokens, the Bento kit (`Tint` domain colors, `bentoTile`, `JValue`, `JBar`), motion helpers and `J*` controls. |
| `LeanPlatform` | Domain, IOKit, AppKit, Process | Adapters that implement the ports (IOKit battery reader, sudo helper gateway, shell runner, notifications...). |
| `LeanFeatures` | Domain, DesignSystem | View models and views, one folder per feature. Platform/IOKit imports are allowed only for files listed in `Docs/architecture-allowlist.txt` (a debt list that may only shrink). |
| `LeanMac` (App) | everything | Composition root: `AppContainer` installs the real adapters, `AppDelegate` owns the status item and popover. |
| `LeanTestSupport` | Domain | Fakes (`FakeShellRunner`, `FakeBatteryServices`) for tests. |

```
LeanMac (App) ──► LeanFeatures ──► LeanDesignSystem
      │                │
      ├──► LeanPlatform └──► LeanDomain
      └──────────────────────────► LeanDomain
```

## Rules
1. Domain never depends on anything but Foundation/CoreGraphics/Combine.
2. Hardware, shell and privileged access go through a port in `Domain/Ports`, implemented in `Platform`.
3. The only place that builds a `sudo` command line is `PrivilegedHelper.sudoCommand`. Helper arguments are typed (`HelperCommand`, `ChargeLimit`).
4. Tabs are registered in `Features/Shell/FeatureRegistry.swift`.
5. User-visible strings and log lines are English source text through `tr("…")`; translations live in `App/Bundle/Localization/<code>.lproj`.
6. New views take colors, tile radii and spacing from `LeanDesignSystem` (`Pal`, `Tint`, `Bento`). Some older inner elements still use literal radii. Animations go through `jMotion(reduceMotion)` so the system Reduce motion setting turns slides into fades.

## Error reporting
`Domain/Reporting` holds the report model, `LogRedactor`, the outbox (`ReportQueue`) and the throttle; `Platform/Reporting`
sends reports (`URLSessionReportUploader`) and finds crash reports; `Features/Reporting` has `ErrorReporter` and the
"Report a problem" window. Any layer reports an unexpected failure with `AppErrors.record`. The server lives in
`Services/report-worker`. See ADR 0006.

## UI snapshots
`Tests/LeanFeaturesTests/UISnapshotTests.swift` renders every popover screen in Light and Dark and at each text size. It is skipped unless `LEANMAC_SNAPSHOT_DIR` is set; `LEANMAC_SNAPSHOT_ONLY` limits it to screens whose name starts with a prefix, and `LEANMAC_SNAPSHOT_HEIGHT` sets the canvas height. `LEANMAC_SNAPSHOT_SEASON=christmas` renders the Christmas look, which the app shows from 20 December to 6 January (`SeasonalTheme`). `LEANMAC_SNAPSHOT_ONLY=alert` renders Overview and Monitor with high memory pressure on a hot Mac. CPU, memory, GPU and temperature readings are scripted. Battery data comes from the `LeanTestSupport` fakes, so nothing touches the SMC.

## Known debt (tracked, not hidden)
- Features still importing Platform/IOKit: see the allowlist.
- Most features still use `.shared` singletons; `FeatureContext` is the seam meant to replace them.
- Some code comments are still Vietnamese.

## Dev mode
`LEANMAC_DEV=1` (or `./build.sh --dev`) makes the helper gateway, charge ceiling and Bluetooth read-only so contributors can run the app without the privileged helper or writing to the SMC.
