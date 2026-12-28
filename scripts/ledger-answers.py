#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its Transaction Report, its General Ledger and its Reconciliation Report of
Fixtures/books/ledger-desktop.gnucash, with many sets of options, and writes down every cell.

    ledger-answers.py > Fixtures/answers/ledger.json

The app's reports must say the same. Needs Ubuntu's gnucash. The program is only run, none of its report code is read.
"""
import json
import os
import pathlib
import random
import tempfile

from gnucash_reports import ROOT, find_reports, run, some

# West of Greenwich GnuCash 5.5 starts a week on Saturday, elsewhere on Sunday.
os.environ["TZ"] = "UTC"
BOOK = ROOT / "Fixtures/books/ledger-desktop.gnucash"
random.seed(20261228)

KEYS = [
    "account-name", "account-code", "date", "reconciled-date", "reconciled-status", "corresponding-acc-name", "corresponding-acc-code",
    "amount", "description", "number", "memo", "notes"]
PERIODS = ["none", "daily", "weekly", "monthly", "quarterly", "yearly"]
CHOICES = {
    "Sorting/Primary Key": KEYS + ["none"], "Sorting/Primary Sort Order": ["descend"], "Sorting/Primary Subtotal": [False],
    "Sorting/Primary Subtotal for Date Key": PERIODS,
    "Sorting/Secondary Key": KEYS + ["none"], "Sorting/Secondary Sort Order": ["descend"], "Sorting/Secondary Subtotal": [True],
    "Sorting/Secondary Subtotal for Date Key": PERIODS,
    "Sorting/Show Full Account Name": [True], "Sorting/Show Account Code": [True], "Sorting/Show Informal Debit/Credit Headers": [True],
    "Display/Detail Level": ["multi-line"], "Display/Amount": ["single"], "Display/Sign Reverses": ["income-expense", "credit-accounts"],
    "Display/Running Totals": ["all", "grand", "sub"], "Display/Account Balance": [True], "Display/Grand Total": [False], "Display/Subtotal Table": [True],
    "Display/Reconciled Date": [True], "Display/Date Entered": [True], "Display/Num": [False], "Display/Description": [False], "Display/Memo": [False],
    "Display/Notes": [False], "Display/Account Name": [True], "Display/Account Code": [True], "Display/Use Full Account Name": [False],
    "Display/Other Account Name": [False], "Display/Other Account Code": [True], "Display/Use Full Other Account Name": [True],
    "Filter/Account Name Filter": ["ank", "ANK", "S"], "Filter/Account Name Filter excludes matched strings": [True],
    "Filter/Transaction Filter": ["ent", "RENT", "February", "#market"], "Filter/Transaction Filter excludes matched strings": [True],
    "Filter/Transaction Filter is case insensitive": [True],
    "Filter/Reconciled Status": ["unreconciled", "cleared", "reconciled"], "Filter/Void Transactions": ["void-only", "both"],
    "Filter/Closing transactions": ["include-both", "closing-only"], "General/Date Filter": ["reconciled", "entered"],
}
SPANS = [("2026-01-01", "2026-12-31"), ("2025-01-01", "2026-12-31"), ("2025-12-31", "2026-03-31"), ("2026-02-01", "2027-12-31")]
ACCOUNTS = [["Bank", "Card", "Sales"], ["Bank", "Cash", "Owed to us", "Loan", "Capital", "Rent", "Paper"], ["Capital", "Sales", "Office", "Paper"], ["Bank"]]


def pages(count):
    for options in some(CHOICES, count):
        first, second = options.get("Sorting/Primary Key", "account-name"), options.get("Sorting/Secondary Key", "register-order")
        special = {"date", "reconciled-date", "reconciled-status", "notes"}
        # Beside one of these, GnuCash 5.5 puts number 103 before 11, and without a first key it needs one of them.
        if "number" in (first, second) and special & {first, second} or first == "none" and second not in special:
            continue
        # The same key twice, and no order at all, are not offered.
        if first == second or (first.startswith("account") and second.startswith("account")):
            continue
        if first.startswith("corresponding") and second.startswith("corresponding"):
            continue
        # GnuCash 5.5 forgets the descending order of the register there.
        if first in ["date", "reconciled-date", "reconciled-status"] and second == "register-order":
            options.pop("Sorting/Secondary Sort Order", None)
        # A month that comes twice is there only with its last amount.
        if first == "reconciled-date":
            options.pop("Display/Subtotal Table", None)
        yield options


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def add(name, options):
        rows = [[cell.replace("\u00a0", " ").strip() for cell in row] for row in run(home, BOOK, name, options)]
        start = next((index for index, row in enumerate(rows) if row[-1] and set(row) & {"Amount", "Debit", "Funds In"}), len(rows))
        cases.append({"report": name, "options": options, "table": rows[:start], "rows": rows[start:]})

    for options in pages(170):
        start, end = random.choice(SPANS) if options else SPANS[0]
        add("Transaction Report", {"General/Start Date": start, "General/End Date": end, "Accounts/Accounts": random.choice(ACCOUNTS), **options})
    for start, end in SPANS:
        for accounts in ACCOUNTS:
            days = {"General/Start Date": start, "General/End Date": end, "Accounts/Accounts": accounts}
            add("General Ledger", days)
            add("Reconciliation Report", days)
            for kind in ["include", "exclude"]:
                add("Transaction Report", {**days, "Accounts/Filter Type": kind, "Accounts/Filter By…": ["Rent", "Cash"]})
            add("Transaction Report", {
                **days, "Filter/Transaction Filter": "^(R|S)", "Filter/Use regular expressions for transaction filter": True,
                "Filter/Account Name Filter": "^Inc|ank$", "Filter/Use regular expressions for account name filter": True})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
