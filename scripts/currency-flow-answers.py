#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw its charts of the average balance, the cash flow and the days of the week of
Fixtures/books/currency-desktop.gnucash, a book in several currencies with shares, by each of its sources of prices.

    currency-flow-answers.py > Fixtures/answers/currency-flows.json

The program is only run. By what was paid it looks at the day after each time too (docs/UPSTREAM.md, 25), so that is not asked for."""
import json
import os
import pathlib
import random
import re
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
random.seed(20270101)
BOOK = ROOT / "Fixtures/books/currency-desktop.gnucash"
SOURCES = ["pricedb-nearest", "pricedb-latest"]
SPANS = [("2026-01-01", "2026-12-31"), ("2026-01-15", "2026-08-31"), ("2026-03-05", "2026-10-15"), ("2026-02-01", "2027-01-31")]
MONEY = [["Bank", "Euro bank"], ["Euro bank"], ["Euro bank", "Euro card", "Yen"], ["Acme"], ["Bank"]]


def slices(page):
    if '"datasets"' not in page:
        return []
    labels, data = (json.loads(re.search(rf'"{key}" : (\[.*?\])', page, re.S)[1]) for key in ["labels", "data"])
    return [[label.replace("\u00a0", " "), number] for label, number in zip(labels, data, strict=True)]


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for source in SOURCES:
        for start, end in SPANS:
            days = {"General/Start Date": start, "General/End Date": end, "General/Price Source": source}
            for accounts in MONEY:
                for name, more in [("Average Balance", {"Display/Show table": True, "Display/Show plot": False}), ("Cash Flow Barchart", {"Display/Show Table": True})]:
                    options = {**days, "Accounts/Accounts": accounts, "General/Step Size": random.choice(["MonthDelta", "QuarterDelta", "HalfYearDelta"])}
                    rows = run(home, BOOK, name, {**options, **more})
                    cases.append({"book": "currency", "report": name, "options": options, "rows": [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]})
            for kind in ["Income", "Expenses"]:
                cases.append({"book": "currency", "report": f"{kind} vs. Day of Week", "options": days, "rows": run(home, BOOK, f"{kind} vs. Day of Week", days, slices)})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
