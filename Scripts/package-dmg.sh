#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail

APP="${1:?Usage: Scripts/package-dmg.sh LeanMac.app output.dmg}"
OUTPUT="${2:?Usage: Scripts/package-dmg.sh LeanMac.app output.dmg}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/leanmac-dmg.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

codesign --verify --deep --strict "$APP"
mkdir "$WORK/image"
ditto "$APP" "$WORK/image/LeanMac.app"
ln -s /Applications "$WORK/image/Applications"
hdiutil create -quiet -format UDZO -volname LeanMac -srcfolder "$WORK/image" "$WORK/LeanMac.dmg"
hdiutil verify -quiet "$WORK/LeanMac.dmg"
mv "$WORK/LeanMac.dmg" "$OUTPUT"
