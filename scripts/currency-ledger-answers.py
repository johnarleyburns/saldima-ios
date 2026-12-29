#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw its Transaction Report of Fixtures/books/currency-desktop.gnucash, a book in several currencies with
shares: with everything in dollars by each of its sources of prices, and one account by itself in its own currency.

    currency-ledger-answers.py > Fixtures/answers/currency-ledger.json

The program is only run. The marks for dollars in the titles are left out. "Last up through report date" is not asked for: it
leaves out a price of the day itself here, and the app does not. By what was paid, it does not know the worth of other sides
in accounts that are not chosen, so these are not asked for either."""
import json
import os
import pathlib
import random
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
random.seed(20261231)
BOOK = ROOT / "Fixtures/books/currency-desktop.gnucash"
SOURCES = ["pricedb-nearest", "pricedb-latest", "average-cost", "weighted-average"]
SPANS = [("2026-01-01", "2026-12-31"), ("2026-04-01", "2026-12-31"), ("2026-03-20", "2026-09-15")]
ACCOUNTS = [["Bank", "Euro bank", "Acme"], ["Euro bank", "Euro card", "Paris", "Yen"], ["Bank", "Fund", "Dinars", "Euro sales", "Salary"], ["Bank", "Paris", "Pounds"]]
CHOICES = {
    "Sorting/Primary Key": ["date", "account-name", "corresponding-acc-name"], "Sorting/Primary Subtotal for Date Key": ["monthly", "quarterly", "none"],
    "Display/Detail Level": ["multi-line"], "Display/Amount": ["single"], "Display/Sign Reverses": ["income-expense"], "Display/Running Totals": ["all", "grand"]}
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def add(options, fixed={}):
        rows = [[cell.replace("\u00a0", " ").replace(" (USD)", "").strip() for cell in row] for row in run(home, BOOK, "Transaction Report", {**options, **fixed})]
        cases.append({"report": "Transaction Report", "options": options, "table": [], "rows": rows})

    for source in SOURCES:
        for index in range(15):
            start, end = SPANS[index % 3]
            options = {"General/Start Date": start, "General/End Date": end, "Accounts/Accounts": random.choice(ACCOUNTS), "Currency/Price Source": source, "Display/Account Balance": True}
            if index > 2:
                options.update((key, random.choice(values)) for key, values in CHOICES.items() if random.random() < 0.4)
            if "pricedb" not in source:
                options.pop("Display/Detail Level", None)
            add(options, {"Currency/Common Currency": True})
    for account in ["Euro bank", "Euro card", "Paris", "Pounds"]:
        for start, end in SPANS:
            for more in [{}, {"Sorting/Primary Key": "date", "Sorting/Primary Subtotal for Date Key": "quarterly", "Display/Running Totals": "all"}]:
                add({"General/Start Date": start, "General/End Date": end, "Accounts/Accounts": [account], "Display/Account Balance": True, **more})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
