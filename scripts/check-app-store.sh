#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# The store text must fit Apple's fields, and the privacy answers must match.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 - <<'PY'
import plistlib
import re
import sys

text = open("docs/app-store.md", encoding="utf-8").read()
limits = {
    "name": 30, "subtitle": 30, "promotional": 170, "keywords": 100,
    "description": 4000, "whatsnew": 4000, "notes": 4000,
}
found = dict(re.findall(r"```text (\w+)\n(.*?)\n```", text, re.S))
problems = []
for name, limit in limits.items():
    length = len(found.get(name, ""))
    if not 0 < length <= limit:
        problems.append(f"{name}: {length} characters, must be 1 to {limit}")
for name in ("name", "subtitle", "keywords"):
    if "gnucash" in found.get(name, "").lower():
        problems.append(f"{name}: must not use GnuCash's name")
for name, body in found.items():
    if re.search(r"[$€£]\s?\d", body):
        problems.append(f"{name}: names a price")

with open("Saldima/Resources/PrivacyInfo.xcprivacy", "rb") as file:
    manifest = plistlib.load(file)
kinds = {
    "EmailAddress": "email address", "Name": "name", "UserID": "user ID",
    "OtherFinancialInfo": "other financial info", "PhotosorVideos": "photos or videos",
    "OtherUserContent": "other user content", "PurchaseHistory": "purchase history",
}
table = text.split("## App Privacy answers")[1].split("Not collected:")[0]
declared = {
    entry["NSPrivacyCollectedDataType"].removeprefix("NSPrivacyCollectedDataType")
    for entry in manifest["NSPrivacyCollectedDataTypes"]
}
if declared != set(kinds):
    problems.append(f"privacy: the manifest and this script disagree: {sorted(declared ^ set(kinds))}")
problems += [f"privacy: the answers leave out {words}" for words in kinds.values() if words not in table]
if manifest["NSPrivacyTracking"]:
    problems.append("privacy: the app never tracks")

if problems:
    sys.exit("App Store text:\n" + "\n".join(problems))
print("App Store text: OK")
PY
