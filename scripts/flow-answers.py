#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its Average Balance, its Cash Flow Barchart and its charts of the days of the week for two
books in Fixtures/books, with many sets of options, and writes down the numbers.

    flow-answers.py > Fixtures/answers/flows.json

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
random.seed(20261231)
STEPS = ["DayDelta", "WeekDelta", "TwoWeekDelta", "MonthDelta", "QuarterDelta", "HalfYearDelta", "YearDelta"]
SPANS = [
    ("2026-01-01", "2026-12-31"), ("2025-01-01", "2026-12-31"), ("2025-12-31", "2026-06-30"), ("2026-01-31", "2026-08-15"),
    ("2026-03-05", "2026-04-20"), ("2025-08-30", "2026-08-30"), ("2026-02-03", "2026-02-03")]
MONEY = {
    "reports": [["Bank"], ["Bank", "Cash"], ["Current"], ["Savings", "Card"], ["Rent"], ["Sales"], ["Card", "Loan"]],
    "ledger": [["Bank"], ["Bank", "Cash"], ["Assets"], ["Bank", "Card"], ["Office"], ["Sales"], ["Capital"]]}
DAYS = {
    "reports": {"Income": [["Income"], ["Sales"], ["Online", "Interest"]], "Expenses": [["Expenses"], ["Auto", "Rent"], ["Gas"]]},
    "ledger": {"Income": [["Income"], ["Sales"]], "Expenses": [["Expenses"], ["Paper", "Rent"], ["Office"]]}}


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
        start, end = random.choice([span for span in SPANS if options.get("General/Step Size") != "DayDelta" or span[0] >= "2026-01-31"])
        options = {"General/Start Date": start, "General/End Date": end, **options}
        rows = run(home, ROOT / f"Fixtures/books/{book}-desktop.gnucash", name, {**options, **more}, read)
        cases.append({"book": book, "report": name, "options": options, "rows": rows if read else [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]})

    for book, chosen in MONEY.items():
        for options in some({
            "General/Step Size": STEPS, "Accounts/Include Sub-Accounts": [False], "Accounts/Exclude transactions between selected accounts": [True]}, 60):
            add(book, "Average Balance", {**options, "Accounts/Accounts": random.choice(chosen)}, more={"Display/Show table": True, "Display/Show plot": False})
        for options in some({"General/Step Size": STEPS, **{f"Display/Show {part}": [False] for part in ["Money In", "Money Out", "Net Flow"]}}, 40):
            add(book, "Cash Flow Barchart", {**options, "Accounts/Accounts": random.choice(chosen)}, more={"Display/Show Table": True})
        for kind, all_chosen in DAYS[book].items():
            for options in some({"Accounts/Include Sub-Accounts": [False], "Display/Show Totals": [False]}, 25):
                if random.random() < 0.7:
                    options = {**options, "Accounts/Accounts": random.choice(all_chosen)}
                add(book, f"{kind} vs. Day of Week", options, slices)
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
