#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# The store text must fit Apple's fields, and the privacy answers must match.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 scripts/build-marketing.py --check
python3 - <<'PY'
import plistlib
import re
import sys

text = open("docs/app-store.md", encoding="utf-8").read()
found = dict(re.findall(r"```text (\w+)\n(.*?)\n```", text, re.S))
problems = []
if not 0 < len(found.get("notes", "")) <= 4000:
    problems.append("notes: must be 1 to 4000 characters")

with open("Saldima/Resources/PrivacyInfo.xcprivacy", "rb") as file:
    manifest = plistlib.load(file)
if manifest["NSPrivacyCollectedDataTypes"]:
    problems.append("privacy: the answers say that nothing is collected, the manifest says otherwise")
if manifest["NSPrivacyTracking"]:
    problems.append("privacy: the app never tracks")

if problems:
    sys.exit("App Store text:\n" + "\n".join(problems))
print("App Store text: OK")
PY
