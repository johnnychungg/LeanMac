# Releasing

Versions follow SemVer (`MAJOR.MINOR.PATCH`). The single source of truth is `App/Bundle/Info.plist`:
`CFBundleShortVersionString` is the version and `CFBundleVersion` is an integer build number that only goes up.
Releases are built on the maintainer's Mac with the fixed signing identity, never ad-hoc.

## One-time setup
1. `Scripts/setup-signing-identity.sh` (the identity users' Accessibility permission is tied to; keep it for every release).
2. `Scripts/updater-keygen.sh`: creates the Ed25519 update key in your login keychain and prints the public key.
   Paste it into `UpdateConfig.publicKeyBase64` (`Sources/LeanDomain/Update/UpdateManifest.swift`), commit it, and ship a
   first release with it. **Back the key up**: without it no installed app can verify a later release.

## 1. Prepare the release

1. Review the changes since the last published tag. Use a patch for backward-compatible fixes, a minor release for backward-compatible features, and a major release for breaking changes.
2. Review the README against the release candidate. Update affected feature descriptions, keyboard shortcuts, setup steps, requirements and compatibility notes. Keep README download links pointed at GitHub Latest. Apply the same changes to the translated READMEs (`README.<code>.md`, one per app language), using the app's own translations for UI labels. Record release-specific versions and changes in the changelog and release notes.
3. Review each screenshot or demo that shows an affected screen or workflow. Replace it if navigation, controls, labels, layout or appearance are visibly different. Capture the candidate app using demo data or hide personal information. For README screenshots, keep the overview, tools and monitor crops comparable and update alt text when the content changes. A release with no visible difference can reuse its images.
4. Smoke-test changed flows in the packaged app before publication. For charge-helper changes, complete code-owner review and verify installation, upgrading from the previous helper, unplug/sleep/wake, calibration cancellation, and removal on supported real hardware. For updater changes, verify a successful restart and a failed launch recovery in a disposable user environment. For UI changes, check the affected screens in Light and Dark. Check shortcut changes with the actual key combinations on macOS and record any hardware or manual checks still pending.
5. If the release changes the error-report contract or turns on a client feature that needs a new server behavior, deploy `Services/report-worker` first and check `GET https://leanmac-report.johnnychung.vip/v1/health` (see its README). Installed apps start sending reports as soon as they update.
6. Commit the candidate changes. Start the release script from clean `main` or a clean release branch based on current `main` on the maintainer's Mac with full Xcode, the signing identity and the updater key.

```bash
Scripts/release.sh X.Y.Z
```

The script runs the test suite and repository checks, increments the build number, generates a draft changelog entry from commit subjects and creates a DMG for manual installs and automatic updates, the signed metadata pair, `update.json` and `update.json.sig`, and `LeanMac-X.Y.Z.dSYM.zip` (debug symbols for reading crash reports; its UUID is checked against the shipped binary). Repeat the smoke test against the packaged candidate if the contents changed.

## 2. Write the release notes

Use English to match the README and existing release notes. Title the release **LeanMac X.Y.Z** and write notes for that version. Start with a short summary for a larger release. Use only the headings that apply. Each bullet should say what changed, where users can find it and what they need to do. For a fix, name the symptom and the corrected behavior. Include exact shortcuts, settings paths, compatibility changes and any required permission or helper reinstall. List known issues users could encounter, with a workaround when one exists.

Use this outline for both the new top entry in `Docs/CHANGELOG.md` and the GitHub release body. Rewrite the generated commit subjects into user-facing bullets and use the GitHub body for the current version.

Record compatibility and upgrade instructions when they change. Keep ongoing install instructions in the README.

```markdown
## Added
- **Feature name** (Hardware → Monitor). Explain what users can do.

## Changed
- **Keyboard shortcuts.** Explain the new shortcut and how to enable it.

## Fixed
- **Monitor.** Describe the symptom and what now works.

## Compatibility and upgrade
- Requires macOS 14 or later on Apple Silicon. Note any requirement changes and required upgrade steps here.

## Known issues
- Describe the user impact and any workaround.

[Full changelog](https://github.com/johnnychungg/LeanMac/blob/vX.Y.Z/Docs/CHANGELOG.md)
```

Use `## X.Y.Z - YYYY-MM-DD` as the changelog entry heading and its applicable categories as third-level headings. The tagged changelog link in the GitHub body gives users a permanent reference.

## 3. Sign off and publish

1. Review the final plist and changelog. Verify the ZIP contains the expected version and build, verify the app's code signature against the previous release identity, and verify the manifest signature against the public key embedded in the app. Confirm the manifest SHA-256 matches the DMG. Mount the DMG read-only and check its app, signature and Applications link.
2. Open a release PR containing the plist, changelog, README and any refreshed demo assets. In the PR, record which README sections and images you reviewed, which images were refreshed or still depict an earlier version, and any manual checks still pending. Write that description to a local file and set `PR_BODY_FILE` to its path. Merge after the required checks and applicable reviews pass. Confirm the merged source and bundle inputs match the packaged candidate before tagging. Save the reviewed GitHub notes from step 2 to a local file and set `NOTES_FILE` to its path. Include a direct DMG link at the top of the notes.

```bash
VERSION=X.Y.Z
git switch -c "release/$VERSION" # Skip if already on the release branch.
git add -- App/Bundle/Info.plist Docs/CHANGELOG.md README.md Docs/images
git commit -m "Release $VERSION"
git push --set-upstream origin HEAD
gh pr create --base main --title "Release $VERSION" --body-file "$PR_BODY_FILE"
```

After the release PR merges:

```bash
git switch main
git pull --ff-only origin main
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' App/Bundle/Info.plist)" = "$VERSION"
git tag -a "v$VERSION" -m "LeanMac $VERSION"
git push origin "v$VERSION"
gh release create "v$VERSION" "dist/LeanMac-$VERSION.dmg" "dist/LeanMac-$VERSION.dSYM.zip" \
  dist/update.json dist/update.json.sig \
  --verify-tag --draft --title "LeanMac $VERSION" --notes-file "$NOTES_FILE"
```

3. Confirm that the draft has the DMG, the dSYM zip and both metadata files before publication. Publish the new stable release with GitHub's Latest designation.

```bash
gh release edit "v$VERSION" --draft=false --latest
test "$(gh api repos/johnnychungg/LeanMac/releases/latest --jq .tag_name)" = "v$VERSION"
```

4. Verify the public files through the same Latest URLs used by the app. Confirm that the published app reports itself up to date.

```bash
VERIFY_DIR="$(mktemp -d)"
BASE=https://github.com/johnnychungg/LeanMac/releases/latest/download
curl -fsSL "$BASE/update.json" -o "$VERIFY_DIR/update.json"
curl -fsSL "$BASE/update.json.sig" -o "$VERIFY_DIR/update.json.sig"
curl -fsSL "$BASE/LeanMac-$VERSION.dmg" -o "$VERIFY_DIR/LeanMac-$VERSION.dmg"
cmp dist/update.json "$VERIFY_DIR/update.json"
python3 Scripts/update-metadata.py verify "$VERIFY_DIR/update.json" "$VERIFY_DIR/update.json.sig" "$VERIFY_DIR/LeanMac-$VERSION.dmg"
```

## One-time migration from GitHub Pages

LeanMac 1.2.2 through 1.2.6 check only [the Pages feed](https://johnnychungg.github.io/LeanMac/stable.json).
For the first release that uses `update.json` again, publish its tagged assets as Latest, then dispatch the
**Publish legacy updater migration feed** workflow on protected `main`:

```bash
gh workflow run update-feed.yml --ref main -f migration_tag="v$VERSION"
```

The workflow validates the tagged release, the app version and build on `main`, the signature and the public ZIP
checksum, then repackages the same signed bytes for older clients. Wait for success and check that the public Pages
file offers the migration release to both 1.2.2 and 1.2.6. Keep that feed and the migration release
ZIP available so users on these versions can migrate later. Leave the feed pointing to the migration release.
Subsequent releases use GitHub Release assets and require no Pages deployment.

LeanMac 1.2.1 and earlier builds with the signed Releases updater can read the restored Latest assets directly.
Users can also upgrade manually with the latest DMG.

## Supported macOS verification

- On macOS 14 and the latest supported macOS, check Light and Dark, optional permissions, and the menu bar.
- On an Apple Silicon MacBook, check native/system-managed charging and the LeanMac limiter on the hardware that supports each.
- With an external display, check brightness shortcuts, safe preview, reopen after sleep, and switching/mirroring displays.
- Verify app launch and update behavior using the shipping DMG. GitHub-hosted macOS checks build and test source, while this checklist covers hardware and TCC permissions.
- Refresh README screenshots from the candidate with demo data before publication if the visible flows differ.

## Notes
- The first download is quarantined by macOS ("unidentified developer": right-click, Open). Later updates installed by the
  app are not quarantined.
- If a release changes `leanmac-power`, bump `HELPER_VERSION` and `PrivilegedHelper.requiredVersion` together; the app asks
  the user to reinstall the helper.
- A manifest's `minimumSystemVersion` comes from `LSMinimumSystemVersion` in the plist.
