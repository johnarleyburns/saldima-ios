#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw Receivable Aging and Payable Aging of Fixtures/books/party-desktop.gnucash, and writes down every cell.

    aging-answers.py > Fixtures/answers/aging.json

The app's reports must say the same. Needs GnuCash 5.18 (see newer-gnucash.sh). The program is only run, none of its report code is read.
"""
import json
import os
import pathlib
import random
import tempfile

from gnucash_reports import ROOT, find_reports, run, some

os.environ["TZ"] = "UTC"
random.seed(20270102)
BOOK = ROOT / "Fixtures/books/party-desktop.gnucash"
DAYS = ["2024-06-01", "2025-10-05", "2026-01-19", "2026-02-10", "2026-03-31", "2026-04-10", "2026-05-20", "2026-06-01", "2026-12-31", "2027-12-31"]
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for name in ["Receivable Aging", "Payable Aging"]:
        for day in DAYS:
            for options in some({
                "General/Sort By": ["total", "oldest-bracket"], "General/Sort Order": ["decreasing"], "General/Show zero balance items": [True], "General/Due or Post Date": ["postdate"],
                "General/Show all owners including inactive": [True]}, 3):
                rows = run(home, BOOK, name, {"General/To": day, **options})
                cases.append({"report": name, "day": day, "options": options, "rows": [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
