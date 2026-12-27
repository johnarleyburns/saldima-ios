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
# If the app itself is stuck, says where. Looks only, every ten seconds.
watch_app() {
    local busy=0 id use
    while sleep 10; do
        read -r id use < <(ps -Ao pid,pcpu,comm | awk '/\/Saldima$/ { print $1, int($2) }') || { busy=0; continue; }
        if [ "${use:-0}" -gt 80 ]; then busy=$((busy + 1)); else busy=0; fi
        if [ "$busy" = 3 ]; then
            echo "busy for 30 seconds: $(date)"
            sample "$id" 3 -mayDie -file sample.txt >/dev/null 2>&1
            # The main thread, and what is on top of the stacks.
            awk '/Thread_/ { n++ } n == 1' sample.txt | sed 's/  \[0x[^]]*\]//; s/^[ +!:|]*//' | cut -c1-170 | head -150
            sed -n '/Sort by top of stack/,/Binary Images/p' sample.txt | head -30
        fi
    done
}
watch_app > busy.log 2>&1 &
watcher=$!
# The simulator sometimes stalls for minutes, so a test that fails gets a second go. The
# first failure stays in the log, with its steps and its pictures: look at it, too.
xcodebuild test -project Saldima.xcodeproj -scheme TapTests -destination "id=$phone" \
    -skip-testing:SaldimaTapTests/StoreScreens -retry-tests-on-failure -test-iterations 2 -resultBundlePath taps.xcresult CODE_SIGNING_ALLOWED=NO \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 600 -maximum-test-execution-time-allowance 600 \
    > taps.log 2>&1
result=$?
kill "$watcher" 2>/dev/null
head -c 20000 busy.log
# The last steps of a test that failed.
awk '/^Test Case .*started/ { steps = "" } /^ +t = / { steps = steps "\n" substr($0, 1, 160) }
    /^Test Case .*failed/ { print $0; n = split(steps, line, "\n"); for (i = (n > 45 ? n - 45 : 1); i <= n; i++) print line[i] }' taps.log
# How long each test took, or the errors when it did not even build. One that hangs is
# stopped after its allowance, so that the others and the pictures still come.
grep -E "^Test Case .*(started|passed|failed)|error:|exceeded" taps.log | sort -u | head -80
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
