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

The script runs the test suite and repository checks, increments the build number, generates a draft changelog entry from commit subjects and creates the signed app ZIP, update manifest and manifest signature. Repeat the smoke test against the packaged candidate if the contents changed.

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

1. Review the final plist and changelog. Verify the ZIP contains the expected version and build, verify the app's code signature against the previous release identity, and verify the manifest signature against the public key embedded in the app. Confirm the manifest SHA-256 matches the ZIP.
2. Commit the plist and changelog, create the annotated tag and push both refs. Save the reviewed GitHub notes from step 2 to a local file and set `NOTES_FILE` to its path.

```bash
VERSION=X.Y.Z
git add -- App/Bundle/Info.plist Docs/CHANGELOG.md
git commit -m "Release $VERSION"
git tag -a "v$VERSION" -m "LeanMac $VERSION"
git push --atomic origin main "v$VERSION"
gh release create "v$VERSION" "dist/LeanMac-$VERSION.zip" dist/update.json dist/update.json.sig \
  --verify-tag --draft --title "LeanMac $VERSION" --notes-file "$NOTES_FILE"
```

3. Review the rendered draft and confirm all three release assets are present. Publish it as the latest stable release when ready.

```bash
gh release edit "v$VERSION" --draft=false --latest
```

4. Verify the public GitHub release URL and compare `releases/latest/download/update.json` and `update.json.sig` with the signed local artifacts. Check the published ZIP against the manifest checksum. Record the release URL and test results.

The automatic updater reads the latest stable release. A broken release can be taken down or superseded by a higher version. Installed apps reject downgrades.

## Notes
- The first download is quarantined by macOS ("unidentified developer": right-click, Open). Later updates installed by the
  app are not quarantined.
- If a release changes `leanmac-power`, bump `HELPER_VERSION` and `PrivilegedHelper.requiredVersion` together; the app asks
  the user to reinstall the helper.
- A manifest's `minimumSystemVersion` comes from `LSMinimumSystemVersion` in the plist.
