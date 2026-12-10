#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
#
# Prepares a release: bumps the version, builds and signs the app, packages a disk image, and writes the signed update manifest.
#   Scripts/release.sh 1.1.0
# It never commits, tags or publishes anything: it prints the commands for that at the end.
#
# Requirements: the maintainer's fixed signing identity (Scripts/setup-signing-identity.sh, never ad-hoc),
# the updater key (Scripts/updater-keygen.sh) and its public key committed in UpdateConfig.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-}"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Usage: Scripts/release.sh MAJOR.MINOR.PATCH" >&2; exit 1; }

PLIST="App/Bundle/Info.plist"
OWNER_REPO="johnnychungg/LeanMac"
SERVICE="LeanMac updater signing key"
CURRENT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
[[ "$BUILD" =~ ^[0-9]+$ ]] || { echo "CFBundleVersion must be an integer build number, found '$BUILD'." >&2; exit 1; }

# Version must go up.
newer() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)" = "$1" ] && [ "$1" != "$2" ]; }
newer "$VERSION" "$CURRENT" || { echo "Version $VERSION must be greater than the current $CURRENT." >&2; exit 1; }

[ -z "$(git status --porcelain)" ] || { echo "The working tree must be clean before a release." >&2; exit 1; }
grep -Eq 'publicKeyBase64 = "[A-Za-z0-9+/=]{44}"' Sources/LeanDomain/Update/UpdateManifest.swift \
    || { echo "UpdateConfig.publicKeyBase64 is empty: run Scripts/updater-keygen.sh and commit the key first." >&2; exit 1; }

OPENSSL=""
for c in /opt/homebrew/bin/openssl /usr/local/bin/openssl; do
    if [ -x "$c" ] && "$c" pkeyutl -help 2>&1 | grep -q -- '-rawin'; then OPENSSL="$c"; break; fi
done
[ -n "$OPENSSL" ] || { echo "OpenSSL 3 is required (brew install openssl)." >&2; exit 1; }

# Run the gates first.
Scripts/check-architecture.sh
python3 Scripts/check-l10n.py
Scripts/check-license-header.sh
Scripts/test-helper.sh
swift test

# Bump versions (the plist is the single source of truth).
NEW_BUILD=$((BUILD + 1))
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NEW_BUILD" "$PLIST"

# Changelog: commit subjects since the last tag.
LAST_TAG="$(git describe --tags --abbrev=0 2>/dev/null || true)"
RANGE="${LAST_TAG:+$LAST_TAG..}HEAD"
NOTES="$(mktemp "${TMPDIR:-/tmp}/leanmac-changelog.XXXXXX")"
{
    echo "## $VERSION - $(date +%Y-%m-%d)"
    echo ""
    git log --no-merges --format='- %s' $RANGE
    echo ""
} > "$NOTES"
if [ -f Docs/CHANGELOG.md ]; then
    { head -2 Docs/CHANGELOG.md; cat "$NOTES"; tail -n +3 Docs/CHANGELOG.md; } > Docs/CHANGELOG.md.tmp
else
    { echo "# Changelog"; echo ""; cat "$NOTES"; } > Docs/CHANGELOG.md.tmp
fi
mv Docs/CHANGELOG.md.tmp Docs/CHANGELOG.md
rm -f "$NOTES"

# Build with the real identity; an ad-hoc signature would make every update fail its identity check.
Scripts/build.sh --no-run
codesign --verify --deep --strict build/LeanMac.app
if codesign -dvv build/LeanMac.app 2>&1 | grep -q 'Signature=adhoc'; then
    echo "The app is signed ad-hoc. Run Scripts/setup-signing-identity.sh and build again." >&2
    exit 1
fi

mkdir -p dist
# Debug symbols for reading crash reports (ADR 0006). The UUID must match the shipped binary.
BIN="$(swift build -c release --show-bin-path)/LeanMac"
DSYM="dist/LeanMac-$VERSION.dSYM"
rm -rf "$DSYM" "$DSYM.zip"
dsymutil "$BIN" -o "$DSYM"
APP_UUID="$(dwarfdump --uuid build/LeanMac.app/Contents/MacOS/LeanMac | awk '{print $2}')"
DSYM_UUID="$(dwarfdump --uuid "$DSYM" | awk '{print $2}')"
[ -n "$APP_UUID" ] && [ "$APP_UUID" = "$DSYM_UUID" ] \
    || { echo "dSYM UUID ($DSYM_UUID) does not match the app binary ($APP_UUID)." >&2; exit 1; }
(cd dist && ditto -c -k --keepParent "LeanMac-$VERSION.dSYM" "LeanMac-$VERSION.dSYM.zip")
rm -rf "$DSYM"

DMG="dist/LeanMac-$VERSION.dmg"
Scripts/package-dmg.sh build/LeanMac.app "$DMG"
SHA="$(shasum -a 256 "$DMG" | awk '{print $1}')"
hdiutil verify "$DMG" >/dev/null
MINOS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$PLIST")"

# Keep the new manifest and signing key in private temporary files.
umask 077
WORK="$(mktemp -d "${TMPDIR:-/tmp}/leanmac-release.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/manifest.json" <<JSON
{"version":"$VERSION","build":$NEW_BUILD,"minimumSystemVersion":"$MINOS","url":"https://github.com/$OWNER_REPO/releases/download/v$VERSION/LeanMac-$VERSION.dmg","sha256":"$SHA","notesURL":"https://github.com/$OWNER_REPO/releases/tag/v$VERSION"}
JSON

security find-generic-password -s "$SERVICE" -a "$USER" -w | base64 -D > "$WORK/key.pem"
"$OPENSSL" pkeyutl -sign -rawin -inkey "$WORK/key.pem" -in "$WORK/manifest.json" -out "$WORK/sig.bin"
openssl_signature="$WORK/signature.b64"
"$OPENSSL" base64 -A -in "$WORK/sig.bin" -out "$openssl_signature"
python3 Scripts/update-metadata.py verify "$WORK/manifest.json" "$openssl_signature" "$DMG"
cp "$WORK/manifest.json" dist/update.json
cp "$openssl_signature" dist/update.json.sig

echo ""
echo "Release $VERSION (build $NEW_BUILD) is ready in dist/:"
ls -l "$DMG" "$DSYM.zip" dist/update.json dist/update.json.sig
echo ""
echo "Next steps (nothing has been committed or published):"
echo "  1. Follow Docs/releasing.md. Edit the generated changelog and save the notes for this version to a separate file."
echo "  2. Review README and demo assets. Include required updates in the release PR with the plist and changelog."
echo "     Tag the merged main commit v$VERSION after confirming it matches the packaged source."
echo "  3. Attach $DMG, $DSYM.zip, dist/update.json and dist/update.json.sig."
echo "  4. Publish with --latest. Follow the one-time Pages migration step only for the transition release."
