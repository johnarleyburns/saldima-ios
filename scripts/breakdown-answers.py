#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its Transaction Breakdown Report for many accounts of two made-up books, and writes down
every cell.

    breakdown-answers.py > Fixtures/answers/breakdowns.json

The app must say the same. Needs GnuCash 5.16 (see newer-gnucash.sh), as older ones do not have it. The program is only
run, none of its report code is read.
"""
import json
import os
import pathlib
import random
import re
import tempfile

import gnucash_reports
from gnucash_reports import ROOT, TEXTS, find_reports, run

os.environ["TZ"] = "UTC"
random.seed(20270110)
TEXTS.add("General/Description Filter")
usual = gnucash_reports.scheme


def scheme(value, is_text=False):
    if value.startswith("@"):
        return f'(gnc-account-lookup-by-name (gnc-get-current-root-account) "{value[1:]}")'
    return value if re.fullmatch(r"\d+\.0", value) else usual(value, is_text)


gnucash_reports.scheme = scheme
SPANS = [("2026-01-01", "2026-12-31"), ("2025-01-01", "2026-12-31"), ("2026-02-15", "2026-08-10"), ("2025-12-31", "2026-03-31"), ("2025-01-01", "2027-12-31")]
BOOKS = {
    "reports-desktop": ["Bank", "Savings", "Card", "Loan", "Rent", "Auto", "Gas", "Sales", "Online", "Opening", "Retained", "Drawings", "Cash", "Expenses"],
    "ledger-desktop": ["Bank", "Cash", "Owed to us", "Loan", "Capital", "Rent", "Paper", "Card", "Sales", "Office"]}
WORDS = ["", "", "", "ent", "Rent", "e", "zzz", "ale"]
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for book, accounts in BOOKS.items():
        for account in accounts:
            for index in range(6):
                start, end = SPANS[1] if index == 0 else random.choice(SPANS)
                options = {"General/Start Date": start, "General/End Date": end, "General/Account": "@" + account}
                if index != 1:
                    options["General/Limit for number of columns"] = "50.0" if index < 4 else random.choice(["2.0", "3.0", "5.0"])
                if index:
                    options["General/Description Filter"] = random.choice(WORDS)
                rows = [[cell.replace("\u00a0", " ").strip() for cell in row] for row in run(home, ROOT / f"Fixtures/books/{book}.gnucash", "Transaction Breakdown Report", options)]
                page = [] if not rows else rows
                # Without rows it says that there are none, or too many accounts.
                cases.append({"book": book, "options": options, "rows": page})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
