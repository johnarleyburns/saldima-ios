#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its Income and GST Statement of Fixtures/books/gst-desktop.gnucash, and its General Journal
and Register of Fixtures/books/ledger-desktop.gnucash, and writes down every cell.

    gst-answers.py > Fixtures/answers/gst.json

The app's reports must say the same. Needs GnuCash 5.16 (see newer-gnucash.sh). The program is only run, none of its report code is read.
"""
import json
import os
import pathlib
import random
import tempfile

import gnucash_reports
from gnucash_reports import ROOT, find_reports, run, scheme, some

os.environ["TZ"] = "UTC"
random.seed(20261229)
SALES, PURCHASES = ["Goods", "Services", "Goods to the EU"], ["Material", "Rent", "Goods from the EU", "Tools"]
TAXES = ["Tax on sales", "City tax", "Tax on purchases", "Tax on goods from the EU", "Tax back on goods from the EU"]
CHOICES = {
    "Format/Report Format": ["au-bas", "uk-vat"], "Format/Individual sales columns": [True], "Format/Individual purchases columns": [True],
    "Format/Individual tax columns": [True], "Format/Gross Balance": [True], "Format/Net Balance": [True], "Format/Tax payable": [True],
    "Sorting/Primary Subtotal for Date Key": ["monthly", "quarterly"], "Sorting/Primary Key": ["account-name", "description"],
    "Filter/Void Transactions": ["both", "void-only"], "Display/Grand Total": [False], "Display/Num": [False], "Display/Notes": [False],
}
JOURNAL = {"Display/Num": [True], "Display/Totals": [True], "Display/Amount": ["single"], "Display/Account": [False], "Display/Date": [False]}

cases = []
# A query for the register, in the words of the program's own language.
gnucash_reports.scheme = lambda value, is_text=False: value["scheme"] if isinstance(value, dict) else scheme(value, is_text)


def query(accounts):
    return {"scheme": f"""(let ((q (qof-query-create-for-splits)))
        (qof-query-set-book q (gnc-get-current-book))
        (xaccQueryAddAccountMatch q {scheme(accounts)} QOF-GUID-MATCH-ANY QOF-QUERY-AND) (gnc-query2scm q))"""}


with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def add(book, name, options, more={}):
        rows = run(home, ROOT / f"Fixtures/books/{book}-desktop.gnucash", name, {key: value for key, value in {**options, **more}.items() if key != "Account"})
        cases.append({"report": name, "options": options, "rows": [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]})

    for index, options in enumerate(some(CHOICES, 60)):
        accounts = {"Accounts/Sales": SALES, "Accounts/Purchases": PURCHASES, "Accounts/Tax Accounts": TAXES}
        if index % 3 == 1:
            accounts = {"Accounts/Sales": SALES[:1], "Accounts/Purchases": PURCHASES[:2], "Accounts/Tax Accounts": TAXES[:1]}
        start, end = random.choice([("2026-01-01", "2026-12-31"), ("2026-01-10", "2026-03-31")])
        add("gst", "Income and GST Statement", {"General/Start Date": start, "General/End Date": end, **accounts, **options})
    for options in some(JOURNAL, 10):
        add("ledger", "General Journal", options)
    for account in ["Bank", "Cash", "Card", "Sales", "Rent", "Capital", "Owed to us", "Paper"]:
        for amount in ["double", "single"]:
            add("ledger", "Register", {"Account": account, "Display/Amount": amount}, {"__reg/query": query([account])})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
