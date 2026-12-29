#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw statements side by side and charts of Fixtures/books/currency-desktop.gnucash, a book in several
currencies with shares, by each of its sources of prices.

    currency-column-answers.py > Fixtures/answers/currency-columns.json

The program is only run. Pounds have no price: GnuCash writes them beside the dollars, and here they are left out. As in
currency-answers.py the balance sheet is asked without the lunch in Paris."""
import gzip
import json
import os
import pathlib
import random
import re
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
random.seed(20261230)
SOURCES = ["pricedb-nearest", "pricedb-before", "pricedb-latest", "average-cost", "weighted-average"]
SPANS = [("2026-01-01", "2026-12-31"), ("2026-01-15", "2026-08-31"), ("2026-03-01", "2026-10-15")]
STEPS = ["QuarterDelta", "MonthDelta", "HalfYearDelta"]
MORE = {
    "Display/Parent account amounts include children": [False], "Display/Include accounts with zero total balances": [False], "Accounts/Levels of Subaccounts": ["1", "2"],
    "Display/Omit zero balance figures": [True], "General/Period order is most recent first": [False]}


def dollars(cell):
    return next(iter(re.findall(r"-?\$[\d,.]*\d", cell)), "") if "\u00a3" in cell or "$" in cell else cell


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    raw = (ROOT / "Fixtures/books/currency-desktop.gnucash").read_bytes()
    text = (gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw).decode()
    whole, without = home / "whole.gnucash", home / "without.gnucash"
    whole.write_text(text)
    lunch = re.compile(r"<gnc:transaction version=\"2.0.0\">(?:(?!</gnc:transaction>).)*Lunch in Paris.*?</gnc:transaction>\n", re.S)
    assert len(lunch.findall(text)) == 1
    without.write_text(lunch.sub("", text))
    for report in ["Income Statement (Multicolumn)", "Balance Sheet (Multicolumn)"]:
        for source in SOURCES:
            for index in range(7):
                start, end = SPANS[0] if index == 0 else random.choice(SPANS)
                options = {"General/Start Date": start, "General/End Date": end, "General/Period duration": "QuarterDelta" if index == 0 else random.choice(STEPS), "Commodities/Price Source": source}
                if index:
                    options.update((key, random.choice(values)) for key, values in MORE.items() if random.random() < 0.3)
                fixed = {"Commodities/Common Currency": True, "Commodities/Show original currency amount": False, "Commodities/Show Exchange Rates": False}
                rows = [[cell.replace("\u00a0", " ").strip() for cell in row] for row in run(home, whole if report.startswith("Income") else without, report, {**options, **fixed})]
                days, lines = [cell for cell in rows[0][1:] if cell], []
                for row in rows[1:]:
                    depth = next((place for place, cell in enumerate(row) if cell), 0)
                    lines.append([depth, row[depth], *map(dollars, row[len(row) - len(days):])])
                cases.append({"report": report, "options": options, "days": days, "rows": lines})
    for name in ["Assets Over Time", "Liabilities Over Time", "Income Over Time", "Expense Over Time", "Net Worth Barchart", "Income/Expense Chart"]:
        for source in SOURCES:
            for index in range(3):
                start, end = SPANS[index]
                options = {"General/Start Date": start, "General/End Date": end, "General/Step Size": random.choice(STEPS), "General/Price Source": source}
                if "Over Time" in name:
                    options["Accounts/Levels of Subaccounts"] = random.choice(["all", "1", "2"])
                rows = run(home, whole, name, {**options, "Display/Show table": True})
                cases.append({"report": name, "options": options, "days": [], "rows": [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
