#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its budget reports of Fixtures/books/budget-desktop.gnucash in many ways, and writes down
the numbers.

    budget-answers.py > Fixtures/answers/budgets.json

The app must say the same. Needs GnuCash 5.16 (see newer-gnucash.sh). The program is only run, none of its report code is
read.
"""
import gzip
import json
import os
import pathlib
import random
import re
import tempfile

from gnucash_reports import BUDGETS, ROOT, find_reports, run, some

os.environ["TZ"] = "UTC"
random.seed(20270103)
BOOK = ROOT / "Fixtures/books/budget-desktop.gnucash"
BUDGETS.update((name, guid) for guid, name in re.findall(
    r'<bgt:id type="guid">(\w+)</bgt:id>\s*<bgt:name>(.*?)<', gzip.decompress(BOOK.read_bytes()).decode()))
PERIODS = {"Year 2026": 12, "Quarters": 4, "Two weeks": 6}
YES = [True, False]
LEVELS = ["all", "1", "2", "3", "4", "5"]
TABLE = {
    "Accounts/Levels of Subaccounts": LEVELS, "Accounts/Flatten list to depth limit": YES, "Display/Include accounts with zero total balances": YES,
    "Display/Omit zero balance figures": YES, "Display/Parent account balances": ["immediate-bal", "recursive-bal", "omit-bal"], "Display/Parent account subtotals": ["t", "f"]}
ACCOUNTS = [["Expenses"], ["Expenses", "Rent", "Gas"], ["Assets", "Current", "Bank", "Savings", "Cash"], ["Bank", "Loan", "Sales", "Opening"], ["Income", "Sales", "Online", "Card"]]


def chart(page):
    """The numbers of each line of each picture, below its title."""
    pictures = []
    for part in page.split('"datasets"')[1:]:
        title = re.search(r'"title" :\s*\{.*?"text" : (\[.*?\]|".*?")', part, re.S)
        found = json.loads(title[1]) if title else ""
        pictures.append([[" ".join(found) if isinstance(found, list) else found]] + [json.loads(one) for one in re.findall(r'"data" : (\[.*?\])', part, re.S)])
    return pictures


def range_of(budget):
    first = random.randint(1, PERIODS[budget])
    return first, random.randint(first, PERIODS[budget])


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def ask(report, options, read=None):
        rows = run(home, BOOK, report, options, read)
        cases.append({"report": report, "options": options, "rows": rows if read else [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]})

    for options in some({
            "Accounts/Account Display Depth": LEVELS, "Accounts/Always show sub-accounts": YES, "Accounts/Account": ACCOUNTS, "Accounts/Flatten list to depth limit": YES,
            "Display/Show Budget": YES, "Display/Show Actual": YES, "Display/Show Difference": YES, "Display/Show Column with Totals": YES,
            "Display/Include accounts with zero total balances and budget values": YES, "General/Use accumulated amounts": YES,
            "General/Include collapsed periods before selected.": YES, "General/Include collapsed periods after selected.": YES}, 90):
        budget = random.choice(list(PERIODS))
        options = {"General/Budget": budget, "Display/Show Budget Notes": False, **options}
        if random.random() < 0.6:
            first, last = range_of(budget)
            options |= {
                "General/Report for range of budget periods": True, "General/Range start": "manual", "General/Exact start period": str(first),
                "General/Range end": "manual", "General/Exact end period": str(last)}
        ask("Budget Report", options)
    for report, choices, count in [
        ("Budget Income Statement", TABLE | {"Display/Display in standard, income first, order": YES}, 50), ("Budget Profit & Loss", {}, 0),
        ("Budget Balance Sheet", TABLE | {"Display/Include new/existing totals": YES}, 50)]:
        for options in some(choices, count):
            budget = random.choice(list(PERIODS))
            options = {"General/Budget": budget, **options}
            if "Sheet" not in report and random.random() < 0.5:
                first, last = range_of(budget)
                options |= {"General/Report for range of budget periods": True, "General/Range start": str(first), "General/Range end": str(last)}
            ask(report, options)
    for budget, count in PERIODS.items():
        for period in range(1, count + 1):
            ask("Budget Flow", {"General/Budget": budget, "General/Period": str(period)})
        for levels in LEVELS:
            for running in YES:
                first, last = range_of(budget)
                ask("Budget Chart", {
                    "General/Budget": budget, "Accounts/Accounts": [random.choice(["Rent", "Expenses", "Sales", "Income", "Loan", "Bank", "Assets", "Card", "Gas"])],
                    "Accounts/Levels of Subaccounts": levels, "Display/Running Sum": running, "General/Range start": "manual", "General/Exact start period": str(first),
                    "General/Range end": "manual", "General/Exact end period": str(last)}, chart)
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
