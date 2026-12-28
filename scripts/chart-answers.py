#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its charts of two books in Fixtures/books, with many sets of options, and writes down the
numbers they are drawn from.

    chart-answers.py > Fixtures/answers/charts.json

The app's reports must say the same. Needs GnuCash 5.16 (see newer-gnucash.sh). The program is only run, none of its report
code is read.
"""
import json
import os
import pathlib
import random
import re
import tempfile

from gnucash_reports import ROOT, find_reports, run, some

os.environ["TZ"] = "UTC"
random.seed(20261230)
STEPS = ["DayDelta", "WeekDelta", "TwoWeekDelta", "MonthDelta", "QuarterDelta", "HalfYearDelta", "YearDelta"]
SPANS = [
    ("2026-01-01", "2026-12-31"), ("2025-01-01", "2026-12-31"), ("2025-12-31", "2026-06-30"), ("2026-01-31", "2026-08-15"),
    ("2026-03-05", "2026-04-20"), ("2025-08-30", "2026-08-30"), ("2026-02-01", "2026-02-01")]
SORTS = {"reports": ["alphabetical"], "ledger": ["acct-code", "alphabetical"]}
LEVELS = ["all", "1", "3", "4"]
OVER_TIME = {
    "Accounts/Levels of Subaccounts": LEVELS, "Display/Show long account names": [True], "Display/Maximum Bars": ["2", "3", "4"],
    "Display/Percentage chart": [True], "General/Step Size": STEPS}
AVERAGES = {"General/Show Average": ["MonthDelta", "WeekDelta", "DayDelta"]}
SHARES = {
    "Accounts/Levels of Subaccounts": LEVELS, "Display/Show long names": [True], "Display/Maximum Slices": ["2", "3", "4"],
    "Display/Show Totals": [False], "Display/Show Percents": [False]}
SHARE_AVERAGES = {"General/Show Average": ["YearDelta", "MonthDelta", "WeekDelta"]}
CHOSEN = {
    "reports": {
        "Assets": [["Cash", "Bank", "Savings"], ["Assets", "Deep"]], "Liabilities": [["Card"]],
        "Income": [["Sales"], ["Online", "Interest"]], "Expense": [["Auto", "Rent"], ["Gas"]]},
    "ledger": {"Assets": [["Cash", "Bank"]], "Liabilities": [["Card"]], "Income": [["Sales"]], "Expense": [["Paper", "Rent"]]}}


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

    def add(book, name, options, read=None, more={}):
        rows = run(home, ROOT / f"Fixtures/books/{book}-desktop.gnucash", name, {**options, **more}, read)
        cases.append({"book": book, "report": name, "options": options, "rows": rows if read else [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]})

    def with_days(options, chosen=None):
        # A day at a time makes a long page.
        start, end = random.choice([span for span in SPANS if options.get("General/Step Size") not in ["DayDelta", "WeekDelta"] or span[0] >= "2026-01-31"])
        if chosen and random.random() < 0.25:
            options = {**options, "Accounts/Accounts": random.choice(chosen)}
        return {"General/Start Date": start, "General/End Date": end, **options}

    table = {"Display/Show table": True}
    for book, chosen in CHOSEN.items():
        sort = {"Display/Sort Method": SORTS[book]}
        for kind in ["Assets", "Liabilities", "Income", "Expense"]:
            flows = kind in ["Income", "Expense"]
            for options in some({**OVER_TIME, **sort, **(AVERAGES if flows else {})}, 20):
                add(book, f"{kind} Over Time", with_days(options, chosen[kind]), more=table)
            for options in some({**SHARES, **sort, **(SHARE_AVERAGES if flows else {})}, 12):
                options = with_days(options, chosen[kind])
                if not flows:
                    del options["General/Start Date"]
                add(book, f"{kind} Accounts" if flows else kind, options, slices)
        for name, parts in [("Net Worth Barchart", ["Asset & Liability", "Net Worth"]), ("Net Worth Linechart", ["Asset & Liability", "Net Worth"]),
                            ("Income/Expense Chart", ["Income/Expense", "Net Profit"]), ("Income & Expense Linechart", ["Income/Expense", "Net Profit"])]:
            for options in some({"General/Step Size": STEPS, **{f"Display/Show {part}": [False] for part in parts}}, 4):
                add(book, name, with_days(options), more=table)
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
