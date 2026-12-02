#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
#
# Generate real Simulator screenshots of the five redesigned screens
# (Accounts, Register, Reconcile, Reports, Budgets) for
# .github/workflows/mockup-fidelity-audit.yml's on-demand audit against
# saldima-ios-redesign-mockup.html.
#
# Modeled directly on johnarleyburns/parso-voxglass's own proven
# generate-app-store-screenshots.sh: pick a real destination from
# `xcodebuild -showdestinations` rather than hardcoding a device name,
# boot and wait on `simctl bootstatus`, drive the app with a DEBUG-only
# launch argument instead of tapping through real UI, and wait for a
# readiness marker file instead of a fixed sleep.
#
# The app accepts this DEBUG-only launch argument (DebugScreenshotTarget
# in SaldimaCore, read by AccountsView's own debug-only hook):
#   -SaldimaInitialTab accounts|register|reconcile|reports|budgets
#
# Usage:
#   scripts/generate-mockup-fidelity-screenshots.sh \
#       --appearance light|dark [--output DIR]
#
# The default output is the sibling `saldima-mockup-screenshots`
# directory next to the repository, so generated images never land in
# the working tree.
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

appearance="light"
output_dir="$(cd "$ROOT/.." && pwd)/saldima-mockup-screenshots"
derived_data="${SALDIMA_SCREENSHOT_DERIVED_DATA:-$ROOT/.build/mockup-fidelity-screenshots}"
bundle_id="guru.parso.saldima"

usage() {
  sed -n '4,26p' "$0" | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --appearance) appearance="$2"; shift 2 ;;
    --output) output_dir="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$appearance" in
  light|dark) ;;
  *) echo "--appearance must be light or dark" >&2; exit 2 ;;
esac

test -n "$output_dir"
mkdir -p "$output_dir"
find "$output_dir" -maxdepth 1 -name "$appearance-*.png" -delete

destinations="$(mktemp)"

# Pick a real, currently-available iPhone destination rather than
# hardcoding a device name/runtime pair -- hardcoding exactly that way
# is the bug class this workflow already hit once (a device type and an
# iOS runtime that don't actually pair, per `simctl create`'s own
# "Incompatible device" error). `-showdestinations` only ever lists
# pairs Xcode itself already considers valid, so there is no pairing
# question here at all.
select_simulator() {
  xcodebuild \
    -project Saldima.xcodeproj \
    -scheme Saldima \
    -showdestinations > "$destinations" 2> "$destinations.err" || {
      cat "$destinations.err" >&2
      exit 1
    }

  pick_destination() {
    local needle="$1" matches id
    matches="$(grep 'platform:iOS Simulator' "$destinations" \
      | grep "name:$needle" \
      | grep 'arch:arm64' || true)"
    if [ -z "$matches" ]; then
      matches="$(grep 'platform:iOS Simulator' "$destinations" | grep "name:$needle" || true)"
    fi
    id="$(printf '%s\n' "$matches" \
      | sort -t: -k5,5V \
      | tail -1 \
      | sed -E 's/.*id:([0-9A-F-]+).*/\1/' || true)"
    printf '%s' "$id"
  }

  # Listed newest-preferred first, so the same script keeps working as
  # newer iPhone models and iOS runtimes land on the runner image.
  local preferred name id
  preferred=$'iPhone 18 Pro Max\niPhone 17 Pro Max\niPhone 16 Pro Max\niPhone 17'
  while IFS= read -r name; do
    [ -z "$name" ] && continue
    id="$(pick_destination "$name")"
    if [ -n "$id" ]; then
      echo "$id"
      return
    fi
  done <<< "$preferred"
  id="$(pick_destination "iPhone")"
  if [ -n "$id" ]; then
    echo "$id"
    return
  fi
  echo "No matching iPhone simulator destination. Available destinations:" >&2
  cat "$destinations" >&2
  exit 1
}

boot() {
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b >/dev/null 2>&1 &
  local pid=$!
  local waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge 180 ]; then
      kill "$pid" 2>/dev/null || true
      echo "Simulator $1 did not finish booting within 180s; continuing." >&2
      return 0
    fi
    sleep 2
    waited=$((waited + 2))
  done
  wait "$pid" || true
}

set_status_bar() {
  xcrun simctl status_bar "$1" override \
    --time "9:41" \
    --batteryState charged \
    --batteryLevel 100 \
    --wifiBars 3 \
    --cellularBars 4 2>/dev/null || true
}

build_and_install() {
  local udid="$1"
  echo "Building Saldima for $udid"
  xcodebuild build \
    -project Saldima.xcodeproj \
    -scheme Saldima \
    -destination "platform=iOS Simulator,id=$udid" \
    -derivedDataPath "$derived_data" \
    CODE_SIGNING_ALLOWED=NO
  local app="$derived_data/Build/Products/Debug-iphonesimulator/Saldima.app"
  test -d "$app"
  # A real fresh install each pass: uninstalling removes the app's whole
  # sandboxed container, including any book a previous pass's launches
  # wrote to Documents, so light and dark start from the same "Personal"
  # template with no transactions or budgets, not whatever the other
  # pass left behind.
  xcrun simctl uninstall "$udid" "$bundle_id" >/dev/null 2>&1 || true
  xcrun simctl install "$udid" "$app"
}

# Waits for the DEBUG-only readiness marker
# (AccountsView.writeScreenshotReadyMarker) instead of guessing a fixed
# delay -- a fixed delay can capture mid-transition content on a slow
# runner.
capture_when_ready() {
  local udid="$1" name="$2" tab="$3" timeout="$4"
  local container marker_path waited=0
  container="$(xcrun simctl get_app_container "$udid" "$bundle_id" data)"
  marker_path="$container/Documents/SaldimaScreenshotReady"
  rm -f "$marker_path"
  xcrun simctl terminate "$udid" "$bundle_id" >/dev/null 2>&1 || true
  xcrun simctl launch "$udid" "$bundle_id" -SaldimaInitialTab "$tab" >/dev/null
  while [ ! -f "$marker_path" ]; do
    if [ "$waited" -ge "$timeout" ]; then
      echo "Timed out after ${timeout}s waiting for $name marker: $marker_path" >&2
      exit 1
    fi
    sleep 1
    waited=$((waited + 1))
  done
  # Let the sheet-presentation animation settle after the app reports
  # the target screen's state is already set.
  sleep 2
  xcrun simctl io "$udid" screenshot "$output_dir/$appearance-$name.png" >/dev/null
  echo "Captured $output_dir/$appearance-$name.png"
  xcrun simctl terminate "$udid" "$bundle_id" >/dev/null 2>&1 || true
}

udid="$(select_simulator)"
echo "Using simulator $udid ($appearance appearance)"
boot "$udid"
xcrun simctl ui "$udid" appearance "$appearance" 2>/dev/null || true
set_status_bar "$udid"
build_and_install "$udid"

# Order matters: Register/Reconcile/Budgets each seed real data (one
# transaction, one budget) the first time they're asked for, and every
# capture after that reopens the same on-disk book, so later screens
# see earlier screens' seeded data instead of re-seeding duplicates.
# Accounts goes first specifically so it's captured before any seeding
# happens -- a true first-run Accounts screen.
capture_when_ready "$udid" "accounts" accounts 60
capture_when_ready "$udid" "register" register 60
capture_when_ready "$udid" "reconcile" reconcile 60
capture_when_ready "$udid" "reports" reports 60
capture_when_ready "$udid" "budgets" budgets 60

echo
sips -g pixelWidth -g pixelHeight "$output_dir/$appearance"-*.png
echo "Screenshots written to $output_dir"
