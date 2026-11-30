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
2. Review the README against the release candidate. Update affected feature descriptions, keyboard shortcuts, setup steps, requirements and compatibility notes. The Latest release badge and download link follow GitHub automatically.
3. Review each screenshot or demo that shows an affected screen or workflow. Replace it if navigation, controls, labels, layout or appearance are visibly different. Capture the candidate app using demo data or hide personal information. For README screenshots, keep the overview, tools and monitor crops comparable and update alt text when the content changes. A release with no visible difference can reuse its images.
4. Smoke-test changed flows in the packaged app before publication. For UI changes, check the affected screens in Light and Dark. Check shortcut changes with the actual key combinations on macOS and record any hardware or manual checks still pending.
5. Commit the reviewed changes, including any required docs and assets. Start the release script from clean `main` on the maintainer's Mac with full Xcode, the signing identity and the updater key.

```bash
Scripts/release.sh X.Y.Z
```

The script runs the test suite and repository checks, increments the build number, generates a draft changelog entry from commit subjects and creates a DMG for manual installs, a signed app ZIP for automatic updates, and a signed update feed. It also exports the detached manifest and signature for the transition described below. Repeat the smoke test against the packaged candidate if the contents changed.

## 2. Write the release notes

Use English to match the README and existing release notes. Title the release **LeanMac X.Y.Z** and write notes for that version. Start with a short summary for a larger release. Use only the headings that apply. Each bullet should say what changed, where users can find it and what they need to do. For a fix, name the symptom and the corrected behavior. Include exact shortcuts, settings paths, compatibility changes and any required permission or helper reinstall. List known issues users could encounter, with a workaround when one exists.

Use this outline for both the new top entry in `Docs/CHANGELOG.md` and the GitHub release body. Rewrite the generated commit subjects into user-facing bullets and use the GitHub body for the current version.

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

1. Review the final plist and changelog. Verify the ZIP contains the expected version and build, verify the app's code signature against the previous release identity, and verify the manifest signature against the public key embedded in the app. Confirm the manifest SHA-256 matches the ZIP. Mount the DMG read-only and check its app, signature and Applications link.
2. Commit the plist and changelog, create the annotated tag and push both refs. Save the reviewed GitHub notes from step 2 to a local file and set `NOTES_FILE` to its path. Append the signed metadata after the last edit to the notes.

```bash
VERSION=X.Y.Z
git add -- App/Bundle/Info.plist Docs/CHANGELOG.md
git commit -m "Release $VERSION"
git tag -a "v$VERSION" -m "LeanMac $VERSION"
git push --atomic origin main "v$VERSION"
python3 Scripts/publish-update-feed.py notes dist/stable.json "$NOTES_FILE" dist/signed-release-notes.md
gh release create "v$VERSION" "dist/LeanMac-$VERSION.dmg" "dist/LeanMac-$VERSION.zip" \
  --verify-tag --draft --title "LeanMac $VERSION" --notes-file dist/signed-release-notes.md
```

3. Put a direct link to the DMG at the top of the release notes. Review the draft and check the DMG and ZIP are present. For a bridge release, also attach `dist/update.json` and `dist/update.json.sig` before publishing. Publish the draft as the latest stable release.

```bash
gh release edit "v$VERSION" --draft=false --latest
gh workflow run update-feed.yml --ref main
```

4. Wait for the **Publish signed update feed** workflow to succeed. Download [the live Pages feed](https://johnnychungg.github.io/LeanMac/stable.json), compare it with `dist/stable.json`, and verify it using `python3 Scripts/publish-update-feed.py verify dist/stable.json`. Confirm that a previous app detects the release through its supported feed and that the new app reports itself up to date. If you publish via the web UI, run the workflow from Actions after publishing.

## Update feed transition

The signed envelope is embedded as an HTML comment in the release notes. Keep that comment when editing notes. GitHub Actions verifies its signature, the stable release tag and the published ZIP checksum, then deploys only `stable.json` to Pages. The workflow runs from protected `main` when dispatched by the maintainer. App clients read the public Pages file without a GitHub API token. The DMG is for manual installation.

The first release with the new updater must be a **bridge release**. Publish the DMG, ZIP, `update.json` and `update.json.sig` so LeanMac 1.2.1 and older can update through their existing URL. Deploy the signed feed to Pages after the release goes live.

For later releases, the changelog and release checklist must explicitly record whether older installs are still supported. Keep publishing both legacy files until the maintainer ends the transition. Once a latest release omits the legacy files, any pre-bridge install that missed the bridge must install the current DMG manually. Earlier release assets can stay as published. The automatic updater rejects downgrades.

## Notes
- The first download is quarantined by macOS ("unidentified developer": right-click, Open). Later updates installed by the
  app are not quarantined.
- If a release changes `leanmac-power`, bump `HELPER_VERSION` and `PrivilegedHelper.requiredVersion` together; the app asks
  the user to reinstall the helper.
- A manifest's `minimumSystemVersion` comes from `LSMinimumSystemVersion` in the plist.
