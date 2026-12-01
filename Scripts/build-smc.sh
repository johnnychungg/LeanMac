#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Builds the privileged SMC executable from the vendored source.
set -euo pipefail
cd "$(dirname "$0")/.."
OUTPUT="${1:-build/smc}"
mkdir -p "$(dirname "$OUTPUT")"
xcrun clang -O2 -arch arm64 -mmacosx-version-min=14.0 -DCMD_TOOL_BUILD -o "$OUTPUT" \
    ThirdParty/smc/smc.c -framework IOKit -framework CoreFoundation
shasum -a 256 "$OUTPUT"
