#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Builds the example and puts it on a device: DEVICE=<udid> install.sh [derived data]
set -euo pipefail
cd "$(dirname "$0")"; L=$(mktemp); O=${1:-build}
xcodebuild build -project Example.xcodeproj -scheme NautraExample -destination "generic/platform=iOS" -derivedDataPath "$O" -allowProvisioningUpdates > "$L" 2>&1 || { grep 'error:' "$L" | sort -u; exit 1; }
xcrun devicectl --timeout 60 device install app --device "${DEVICE:?the udid of a device}" "$O/Build/Products/Debug-iphoneos/NautraExample.app" 2>&1 | grep -iE 'error|installed'
