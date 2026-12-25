#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Prints the pictures that the tap tests took, small and as text: one line each,
"PICTURE name base64-of-a-JPEG"."""
import base64
import json
import subprocess
import sys
from pathlib import Path

folder = Path(sys.argv[1])
for test in json.loads((folder / "manifest.json").read_text()):
    for picture in test["attachments"]:
        name = picture["suggestedHumanReadableName"].split("_")[0].replace(" ", "-")
        source, small = folder / picture["exportedFileName"], folder / "small.jpg"
        done = subprocess.run(
            ["sips", "-Z", "900", "-s", "format", "jpeg", "-s", "formatOptions", "45", str(source), "--out", str(small)],
            capture_output=True)
        if done.returncode == 0:
            print("PICTURE", name, base64.b64encode(small.read_bytes()).decode())
