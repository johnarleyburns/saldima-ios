#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its own reports of Fixtures/books/reports-desktop.gnucash, with many sets of options,
and writes down every line.

    report-answers.py > Fixtures/answers/reports.json

The app's reports must say the same. Needs GnuCash 5.16 (see newer-gnucash.sh). The program is only run, none of its report code is read.
"""
import json
import pathlib
import random
import tempfile

from gnucash_reports import ROOT, find_reports, run, some

BOOK = ROOT / "Fixtures/books/reports-desktop.gnucash"
random.seed(20261227)


def tree(rows):
    """Depth, words, and the amount, wherever its column is. Only the words of a code column come before them."""
    found = []
    for cells in rows:
        words = cells[0]
        depth = (len(words) - len(words.lstrip("\u00a0 "))) // 6
        amounts = [cell.strip() for cell in cells[1:] if cell.strip()]
        assert len(amounts) <= 1, cells
        found.append([depth, words.strip(), amounts[0] if amounts else ""])
    return found


def columns(rows, count):
    """The name and the amounts, without what only makes room between them."""
    return [[cells[0].strip()] + [cell.strip() for cell in cells[-count:]] for cells in rows]


TREE = {
    "Accounts/Levels of Subaccounts": ["all", "1", "2", "4"], "Display/Parent account balances": ["recursive-bal", "omit-bal"],
    "Display/Parent account subtotals": ["t"], "Display/Include accounts with zero total balances": [False], "Display/Omit zero balance figures": [True],
}
FLAT = {"Accounts/Flatten list to depth limit": [True]}
SHEET = {f"Display/{key}": [False] for key in [
    "Label the assets section", "Include assets total", "Label the liabilities section", "Include liabilities total", "Label the equity section", "Include equity total"]}
INCOME = {f"Display/{key}": [False] for key in [
    "Label the revenue section", "Include revenue total", "Label the expense section", "Include expense total", "Display in standard, income first, order"]}
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def add(name, options, read):
        cases.append({"report": name, "options": options, "rows": read(run(home, BOOK, name, options))})

    for options in some({**TREE, **FLAT, **SHEET, "General/Use standard US layout": [False]}, 30):
        add("Balance Sheet", {"General/Balance Sheet Date": random.choice(["2026-12-31", "2025-12-30", "2025-12-31", "2026-03-09"]), **options}, tree)
    for name, count in [("Income Statement", 30), ("Profit & Loss", 2)]:
        for options in list(some({**TREE, **FLAT, **INCOME}, count))[0 if count > 2 else -4:]:
            start, end = random.choice([("2026-01-01", "2026-12-31"), ("2025-01-01", "2025-12-31"), ("2025-01-01", "2026-12-31"), ("2026-03-01", "2026-03-31")])
            add(name, {"General/Start Date": start, "General/End Date": end, **options}, tree)
    for options in some({**TREE, "Accounts/Depth limit behavior": ["flatten", "truncate"]}, 30):
        # Without the column of codes, the name comes first.
        add("Account Summary", {"General/Date": random.choice(["2026-12-31", "2025-12-30"]), "Display/Account Code": False, **options}, tree)
    for variation in ["current", "pre-adj", "work-sheet"]:
        for start, end in [("2026-01-01", "2026-12-31"), ("2025-01-01", "2025-12-31"), ("2026-07-01", "2026-12-31")]:
            # With more levels, GnuCash moves the first two amounts of the work sheet out of their columns.
            for levels in ["1"] if variation == "work-sheet" else ["1", "2", "all"]:
                add("Trial Balance", {
                    "General/Start of Adjusting/Closing": start, "General/Date of Report": end,
                    "General/Report variation": variation, "Accounts/Levels of Subaccounts": levels}, lambda rows: columns(rows, 10 if variation == "work-sheet" else 2))
    for start, end in [("2025-01-01", "2025-12-31"), ("2026-01-01", "2026-12-31"), ("2026-04-01", "2026-04-30"), ("2026-08-01", "2026-08-31"), ("2026-09-01", "2026-09-30")]:
        days = {"General/Start Date": start, "General/End Date": end}
        for chosen in [None, ["Opening"], ["Drawings", "Sales", "Online", "Rent"]]:
            add("Equity Statement", {**days, **({"Accounts/Accounts": chosen} if chosen else {})}, tree)
        for chosen in [None, ["Bank"], ["Bank", "Card"], ["Cash"], ["Assets"]]:
            for below in [False, True]:
                if chosen or not below:
                    add("Cash Flow", {**days, "Accounts/Always show sub-accounts": below, **({"Accounts/Account": chosen} if chosen else {})}, tree)
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
