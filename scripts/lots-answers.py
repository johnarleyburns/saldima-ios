#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw its Investment Lots of Fixtures/books/lots-desktop.gnucash.

    lots-answers.py > Fixtures/answers/lots.json

The program is only run."""
import json
import os
import pathlib
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for start, end in [("2023-01-01", "2025-12-31"), ("2025-01-01", "2025-12-31"), ("2023-01-01", "2025-07-15"), ("2026-01-01", "2026-12-31"), ("2025-03-04", "2025-08-31"), ("2024-07-01", "2025-07-01")]:
        for closed in [True, False]:
            rows = run(home, ROOT / "Fixtures/books/lots-desktop.gnucash", "Investment Lots", {
                "General/Start date": start, "General/End date": end, "Chart/Show Chart": False, "Display/Include closed lots": closed})
            rows = [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]
            cases.append({"from": start, "to": end, "closed": closed, "rows": [row for row in rows if row[4] or row[8] or row[12]]})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
