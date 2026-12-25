#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Taps through the app on a simulated iPhone, with a made-up book. Prints small
# pictures of the screens into the log, so that anyone can look at them.
set -uo pipefail
cd "$(dirname "$0")/.."

phone="$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
found = [(runtime, d["name"], d["udid"]) for runtime, devices in json.load(sys.stdin)["devices"].items()
         if "iOS" in runtime for d in devices if re.fullmatch(r"iPhone \d+( Pro)?", d["name"])]
newest = max(runtime for runtime, _, _ in found)
phones = sorted((name, udid) for runtime, name, udid in found if runtime == newest)
print([udid for _, udid in phones][0])
print(newest, [name for name, _ in phones], file=sys.stderr)
')"
rm -rf taps.xcresult taps
date
xcrun simctl boot "$phone" || true
xcrun simctl bootstatus "$phone" -b >/dev/null
date
xcodebuild test -project Saldima.xcodeproj -scheme TapTests -destination "id=$phone" \
    -resultBundlePath taps.xcresult -quiet CODE_SIGNING_ALLOWED=NO
result=$?
date
xcrun xcresulttool get test-results summary --path taps.xcresult | python3 -c '
import json, sys
for failure in json.load(sys.stdin).get("testFailures", []):
    print("error:", failure["testName"], failure["failureText"])
'

if xcrun xcresulttool export attachments --path taps.xcresult --output-path taps >/dev/null; then
    python3 scripts/tap-pictures.py taps
fi
exit "$result"
