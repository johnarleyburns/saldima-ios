#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its budget statements of Fixtures/books/budget-desktop.gnucash for some accounts only.

    budget-chosen-answers.py > Fixtures/answers/budget-chosen.json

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

from gnucash_reports import BUDGETS, ROOT, find_reports, run

os.environ["TZ"] = "UTC"
random.seed(20270104)
BOOK = ROOT / "Fixtures/books/budget-desktop.gnucash"
BUDGETS.update((name, guid) for guid, name in re.findall(
    r'<bgt:id type="guid">(\w+)</bgt:id>\s*<bgt:name>(.*?)<', gzip.decompress(BOOK.read_bytes()).decode()))
PERIODS = {"Year 2026": 12, "Quarters": 4, "Two weeks": 6}
YES = [True, False]
LEVELS = ["all", "1", "2", "3", "4", "5"]
TABLE = {
    "Accounts/Levels of Subaccounts": LEVELS, "Accounts/Flatten list to depth limit": YES, "Display/Include accounts with zero total balances": YES,
    "Display/Omit zero balance figures": YES, "Display/Parent account balances": ["immediate-bal", "recursive-bal", "omit-bal"], "Display/Parent account subtotals": ["t", "f"]}


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def ask(report, options, read=None):
        rows = run(home, BOOK, report, options, read)
        cases.append({"report": report, "options": options, "rows": rows if read else [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]})

    names = ["Assets", "Current", "Bank", "Savings", "Cash", "Loan", "Card", "Income", "Sales", "Online", "Expenses", "Rent", "Gas", "Opening"]
    for index in range(36):
        report, budget = ["Budget Income Statement", "Budget Balance Sheet", "Budget Flow"][index % 3], random.choice(list(PERIODS))
        options = {"General/Budget": budget, "Accounts/Account" if "Flow" in report else "Accounts/Accounts": random.sample(names, random.randint(1, 10))}
        if "Flow" in report:
            options["General/Period"] = str(random.randint(1, PERIODS[budget]))
        else:
            options.update((key, random.choice(values)) for key, values in TABLE.items() if random.random() < 0.3)
        ask(report, options)
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
