#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
# Runs a scenario, puts another app in front for a while, comes back: DEVICE=<udid> away.sh <scenario> <seconds before> <away> <after>
# FLAGS='-continued 1' does it under BackgroundWork.
D=${DEVICE:?the udid of a device}; cd "$(dirname "$0")"; B=$(cat Example.xcconfig Local.xcconfig 2>/dev/null | sed -n 's/^EXAMPLE_ID = //p' | tail -1); R=$(mktemp -d)
go() { xcrun devicectl --timeout 15 device process launch --device $D "$@" 2>&1 | grep -iE '^error|ERROR'; }
go --terminate-existing -- $B -scenario "$1" $FLAGS; sleep $2
if [ "$3" != 0 ]; then go com.apple.Preferences; sleep $3; go $B; fi; sleep $4
xcrun devicectl --timeout 15 device copy from --device $D --domain-type appDataContainer --domain-identifier $B --source Documents/scenario.txt --destination $R/s.txt >/dev/null 2>&1; cat $R/s.txt
