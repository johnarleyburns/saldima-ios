#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw statements of Fixtures/books/currency-desktop.gnucash, a book in several currencies with shares, by
each of its sources of prices, and writes down every line into Fixtures/answers/currencies.json. The program is only run.
Its balance sheet is asked without the lunch in Paris: an expense in euros that was paid in dollars makes its two sides differ."""
import gzip
import json
import os
import pathlib
import random
import re
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
random.seed(20261229)
SOURCES = ["pricedb-nearest", "pricedb-before", "pricedb-latest", "average-cost", "weighted-average"]
DAYS = ["2026-01-05", "2026-02-28", "2026-03-31", "2026-05-31", "2026-06-29", "2026-08-31", "2026-09-30", "2026-12-31", "2027-06-30"]
MORE = {
    "Accounts/Levels of Subaccounts": ["all", "1", "2"], "Display/Parent account balances": ["recursive-bal", "omit-bal"], "Display/Parent account subtotals": ["t"],
    "Display/Include accounts with zero total balances": [False], "Display/Omit zero balance figures": [True]}


def tree(rows):
    """Depth, words, and the amount."""
    found = []
    for cells in rows:
        amounts = [cell.strip() for cell in cells[1:] if cell.strip()]
        assert len(amounts) <= 1, cells
        found.append([(len(cells[0]) - len(cells[0].lstrip("\u00a0 "))) // 6, cells[0].strip(), amounts[0] if amounts else ""])
    return found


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
    for source in SOURCES:
        for day in DAYS:
            for name in ["Balance Sheet", "Account Summary", "Income Statement"]:
                options = {"Commodities/Price Source": source, "Commodities/Show Foreign Currencies": False}
                options.update((key, random.choice(values)) for key, values in MORE.items() if random.random() < 0.25)
                if name == "Balance Sheet":
                    options["General/Balance Sheet Date"] = day
                elif name == "Account Summary":
                    options.update({"General/Date": day, "Display/Account Code": False})
                else:
                    options.update({"General/Start Date": random.choice(["2026-01-01", "2026-03-16", "2026-04-01"]), "General/End Date": day})
                    if options["General/Start Date"] > day:
                        continue
                cases.append({"report": name, "options": options, "rows": tree(run(home, without if name == "Balance Sheet" else whole, name, options))})
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    book = home / "whole.gnucash"
    book.write_text(text)
    for source in SOURCES:
        for day in ["2026-02-28", "2026-06-29", "2026-08-31", "2026-12-31"]:
            for variation, count in [("current", 2), ("work-sheet", 10)]:
                options = {"General/Start of Adjusting/Closing": "2026-01-01", "General/Date of Report": day, "Commodities/Price Source": source, "Commodities/Show Foreign Currencies": False,
                           "General/Report variation": variation, "Accounts/Levels of Subaccounts": "1"}
                rows = [[cells[0].strip()] + [cell.strip() for cell in cells[-count:]] for cells in run(home, book, "Trial Balance", options)]
                cases.append({"report": "Trial Balance", "options": options, "rows": rows})
        # With what was paid, GnuCash does not say what is missing between the lines, so it is asked by its prices only.
        for start, day in [("2026-01-01", "2026-12-31"), ("2026-04-01", "2026-08-31"), ("2026-06-30", "2026-12-31"), ("2026-07-01", "2026-09-30"), ("2026-11-01", "2026-12-31")]:
            if source.startswith("pricedb"):
                options = {"General/Start Date": start, "General/End Date": day, "Commodities/Price Source": source, "Commodities/Show Foreign Currencies": False}
                cases.append({"report": "Equity Statement", "options": options, "rows": tree(run(home, book, "Equity Statement", options))})
    for start, day in [("2026-01-01", "2026-12-31"), ("2026-03-01", "2026-07-31"), ("2026-08-01", "2026-12-31")]:
        for chosen in [None, ["Bank"], ["Euro bank"], ["Euro card"], ["Broker"], ["Euro bank", "Euro card", "Yen"]]:
            for below in [False, True]:
                if chosen or not below:
                    options = {"General/Start Date": start, "General/End Date": day, "Accounts/Always show sub-accounts": below, **({"Accounts/Account": chosen} if chosen else {})}
                    cases.append({"report": "Cash Flow", "options": options, "rows": tree(run(home, book, "Cash Flow", options))})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
