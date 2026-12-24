#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Runs the tests on a device: test.sh <udid> [derived data]
cd "$(dirname "$0")"; L=$(mktemp)
xcodebuild test -project Example.xcodeproj -scheme NautraExample -destination "id=$1" -derivedDataPath "${2:-build}" -allowProvisioningUpdates > $L 2>&1
grep -E 'error:|✘|✔|\*\* ' $L | grep -v ProcessAssertion | sort -u | cut -c1-300; rm $L
