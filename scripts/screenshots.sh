#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Takes the App Store pictures on a simulated iPhone or iPad, in light, and in English in dark, too.
#   screenshots.sh iphone|ipad FOLDER [LANGUAGE LOCALE]      such as: de de_DE
set -uo pipefail
cd "$(dirname "$0")/.."
kind="$1"
out="$2"
export TEST_RUNNER_STORE_LANGUAGE="${3:-en}" TEST_RUNNER_STORE_LOCALE="${4:-en_US}"
case "$kind" in
    iphone) wanted='iPhone \d+ Pro Max' size='1320x2868' ;;
    ipad) wanted='iPad Pro 13-inch.*' size='2064x2752' ;;
    *) echo "iphone or ipad" >&2; exit 2 ;;
esac

device="$(xcrun simctl list devices available -j | WANTED="$wanted" python3 -c '
import json, os, re, sys
found = [(runtime, d["name"], d["udid"]) for runtime, devices in json.load(sys.stdin)["devices"].items()
         if "iOS" in runtime for d in devices if re.fullmatch(os.environ["WANTED"], d["name"])]
runtime, name, udid = max(found)
print(udid)
print(runtime, name, file=sys.stderr)
')"
[ -n "$device" ] || { echo "error: no such device" >&2; exit 1; }
xcrun simctl boot "$device" || true
xcrun simctl bootstatus "$device" -b >/dev/null
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3

# The website shows both in English. The store gets one for each language.
looks=light
[ "$TEST_RUNNER_STORE_LANGUAGE" = en ] && looks="light dark"
result=0
for look in $looks; do
    xcrun simctl ui "$device" appearance "$look"
    rm -rf shots.xcresult shots
    xcodebuild test -project Saldima.xcodeproj -scheme TapTests -destination "id=$device" \
        -only-testing:SaldimaTapTests/StoreScreens -resultBundlePath shots.xcresult CODE_SIGNING_ALLOWED=NO \
        -test-timeouts-enabled YES -default-test-execution-time-allowance 900 -maximum-test-execution-time-allowance 900 \
        >shots.log 2>&1 || result=1
    grep -E "^Test Case .*(passed|failed)|error:|exceeded" shots.log | sort -u | head -20
    xcrun xcresulttool export attachments --path shots.xcresult --output-path shots >/dev/null
    python3 - "$out/$kind-$look" "$size" <<'PY'
import json, re, shutil, subprocess, sys
from pathlib import Path

out, size = Path(sys.argv[1]), sys.argv[2]
out.mkdir(parents=True, exist_ok=True)
for test in json.loads(Path("shots/manifest.json").read_text()):
    for one in test["attachments"]:
        name = re.sub(r"_\d+_[0-9A-F-]{36}\..*$", "", one["suggestedHumanReadableName"])
        if not re.match(r"\d\d-|missing", name):
            continue
        file = out / f"{name}.png"
        # Apple takes no transparency, and PNG files of a megabyte each fill the repository.
        shutil.copy(Path("shots") / one["exportedFileName"], file)
        info = subprocess.run(["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(file)], capture_output=True, text=True).stdout
        found = "x".join(re.findall(r"pixel\w+: (\d+)", info))
        print(out.name, name, found, "" if found == size else f"error: must be {size}")
        subprocess.run(["sips", "-s", "format", "jpeg", "-s", "formatOptions", "85", str(file), "--out", str(file.with_suffix(".jpg"))],
                       capture_output=True, check=True)
        file.unlink()
PY
done
exit "$result"
