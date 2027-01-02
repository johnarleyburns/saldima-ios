#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Taps through the app on a simulated iPhone, with a made-up book. Prints small
# pictures of the screens into the log, so that anyone can look at them.
set -uo pipefail
cd "$(dirname "$0")/.."

# With 1, the long ones, with 3 those for other money, shares and Apple's checks, with 4 more long ones, and with 2 every other one, so that a new
# test is never left out. Without any, all.
first=(testInvoicesAreImportedPostedAndPaid testStatementsOpenAndSoDoTheirAccounts testAPurchaseIsSplitCopiedAndVoided testStatementsStandSideBySide)
third=(testScreensPassApplesAccessibilityCheck testDarkScreensPassApplesAccessibilityCheck testLargestTextPassesApplesAccessibilityCheck
    testSharesAreBoughtAndSold testSharePricesComeFromTheInternet testAEuroAccountPaysInDollars testAnInvoiceInAnotherCurrency testAPriceMakesEurosCount
    testAFileOfQuickenComesInWhole testSomebodySaysWhatTheColumnsAre testAGermanReturnAndAnAccountThatIsSorted)
fourth=(testEverythingIsUnderMoreAndCanBeFound testAnAmountIsAFormula testChecksArePrinted testABudgetIsMadeAndChanged
    testAnAccountIsAddedAndDeleted testADepositPaysAnInvoiceOnTheCashBasis testAReceiptStartsWithAPhoto testTheRentIsPlannedAndEntered testACardIsReconciledAndPaid)
part=(-skip-testing:SaldimaTapTests/StoreScreens)
for name in "${first[@]}" "${third[@]}" "${fourth[@]}"; do
    grep -q "func $name()" SaldimaTapTests/TapTests.swift || { echo "there is no $name any more"; exit 1; }
done
case "${1:-}" in
    1) for name in "${first[@]}"; do part+=("-only-testing:SaldimaTapTests/TapTests/$name"); done ;;
    2) for name in "${first[@]}" "${third[@]}" "${fourth[@]}"; do part+=("-skip-testing:SaldimaTapTests/TapTests/$name"); done ;;
    3) for name in "${third[@]}"; do part+=("-only-testing:SaldimaTapTests/TapTests/$name"); done ;;
    4) for name in "${fourth[@]}"; do part+=("-only-testing:SaldimaTapTests/TapTests/$name"); done ;;
esac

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
# When a test says nothing for 25 seconds, writes down what the app does just then. Only looks.
watch_app() {
    local quiet id use
    while sleep 5; do
        quiet=$(($(date +%s) - $(stat -f %m taps.log 2>/dev/null || date +%s)))
        read -r id use < <(ps -Ao pid,pcpu,comm | awk '/\/Saldima$/ { print $1, int($2) }') || continue
        [ "$quiet" -ge 25 ] && [ -n "$id" ] || continue
        echo "quiet for $quiet seconds, the app at $use %: $(date), after: $(grep '^ *t = ' taps.log | tail -1 | cut -c1-140)"
        rm -f sample.txt
        sample "$id" 2 -mayDie -file sample.txt >/dev/null 2>sample.err || head -c 500 sample.err
        # The main thread, without the many small branches.
        awk '/Thread_/ { n++ } n == 1' sample.txt | sed 's/  \[0x[^]]*\]//; s/^[ +!:|]*//' | awk '$1 > 40' | cut -c1-150 | head -90
        sleep 40
    done
}
watch_app > quiet.log 2>&1 &
watcher=$!
# The simulator sometimes stalls for minutes, so a test that fails gets a second go. The
# first failure stays in the log, with its steps and its pictures: look at it, too.
for try in 1 2; do
    rm -rf taps.xcresult
    xcodebuild test -project Saldima.xcodeproj -scheme TapTests -destination "id=$phone" \
        "${part[@]}" -retry-tests-on-failure -test-iterations 2 -resultBundlePath taps.xcresult CODE_SIGNING_ALLOWED=NO \
        -test-timeouts-enabled YES -default-test-execution-time-allowance 1500 -maximum-test-execution-time-allowance 1500 \
        > taps.log 2>&1
    result=$?
    # Sometimes the simulator gives up before the first test. That says nothing about the app.
    if [ "$result" -eq 0 ] || grep -q "^Test Case .*started" taps.log || ! grep -q "preparing to run tests" taps.log; then break; fi
    echo "The simulator gave up before the first test, try $try"
    xcrun simctl shutdown "$phone" || true
    xcrun simctl bootstatus "$phone" -b >/dev/null || true
done
kill "$watcher" 2>/dev/null
head -c 30000 quiet.log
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
