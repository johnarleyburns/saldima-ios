#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 list transactions with each amount in the unit of its account, with its numbers of shares and its prices.

    own-units-answers.py > Fixtures/answers/own-units.json

Each row has only the texts and the numbers that stand in it: "€2,000.00" is 2000. The program is only run."""
import json
import os
import pathlib
import random
import re
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
random.seed(20261231)
BOOK = ROOT / "Fixtures/books/currency-desktop.gnucash"
ACCOUNTS = [["Bank", "Euro bank", "Acme", "Euro card"], ["Acme", "Fund"], ["Bank", "Yen", "Dinars", "Euro sales", "Salary"], ["Euro bank", "Pounds", "Paris"], ["Bank", "Food"]]
SPANS = [("2026-01-01", "2026-12-31"), ("2026-03-01", "2026-09-30"), ("2025-01-01", "2026-06-30")]
CHOICES = {
    "Sorting/Primary Key": ["date", "account-name", "corresponding-acc-name"], "Sorting/Primary Subtotal for Date Key": ["monthly", "quarterly", "none"],
    "Sorting/Secondary Key": ["date", "register-order"], "Sorting/Secondary Subtotal for Date Key": ["quarterly", "none"], "Display/Sign Reverses": ["income-expense"]}
FIXED = {
    "Display/Price": True, "Display/Shares": True, "Display/Num": False, "Display/Memo": False, "Display/Notes": False, "Display/Other Account Name": False,
    "Display/Amount": "single", "Display/Running Totals": "all"}


def cell(text):
    """A number where there is one, a day as it is, and other words."""
    text = text.replace("\u00a0", " ").strip()
    if re.fullmatch(r"\d\d/\d\d/\d\d", text):
        return text
    number = re.fullmatch(r"(-?)[^\da-zA-IK-OQ-Z]{0,4}?([\d,]+(?:\.\d*)?)(?: [A-Z]+)?", text)
    return float(number[1] + number[2].replace(",", "")) if number else text


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for index in range(40):
        start, end = SPANS[index % 3]
        options = {"General/Start Date": start, "General/End Date": end, "Accounts/Accounts": ACCOUNTS[index % 5]}
        if index > 4:
            options.update((key, random.choice(values)) for key, values in CHOICES.items() if random.random() < 0.5)
        if options.get("Sorting/Primary Key") == "date" == options.get("Sorting/Secondary Key"):
            options.pop("Sorting/Secondary Key")
        rows = [[cell(text) for text in row if text.replace("\u00a0", " ").strip()] for row in run(home, BOOK, "Transaction Report", {**options, **FIXED})]
        cases.append({"options": options, "rows": rows[1:]})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
