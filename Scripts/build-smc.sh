#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Builds the privileged SMC tool (App/Bundle/Helper/smc.swift) for Apple Silicon and prints its SHA-256.
set -euo pipefail
cd "$(dirname "$0")/.."
OUTPUT="${1:-build/smc}"
mkdir -p "$(dirname "$OUTPUT")"
xcrun swiftc -O -target arm64-apple-macos14.0 -o "$OUTPUT" App/Bundle/Helper/smc.swift -framework IOKit
shasum -a 256 "$OUTPUT"
