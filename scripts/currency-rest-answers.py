#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw its General Journal and its Transaction Breakdown Report of Fixtures/books/currency-desktop.gnucash,
and its Budget Report of currency-budget-desktop.gnucash, books in several currencies with shares.

    currency-rest-answers.py > Fixtures/answers/currency-rest.json

The program is only run. Of the breakdown only what moved in the account's own unit is kept, without the brackets before it."""
import gzip
import json
import os
import pathlib
import re
import tempfile

import gnucash_reports
from gnucash_reports import BUDGETS, ROOT, find_reports, run

os.environ["TZ"] = "UTC"
usual = gnucash_reports.scheme


def scheme(value, is_text=False):
    if isinstance(value, str) and value.startswith("@"):
        return f'(gnc-account-lookup-by-name (gnc-get-current-root-account) "{value[1:]}")'
    return value if isinstance(value, str) and re.fullmatch(r"\d+\.0", value) else usual(value, is_text)


gnucash_reports.scheme = scheme
BOOK, PLANNED = ROOT / "Fixtures/books/currency-desktop.gnucash", ROOT / "Fixtures/books/currency-budget-desktop.gnucash"
raw = PLANNED.read_bytes()
text = (gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw).decode()
BUDGETS.update((name, guid) for guid, name in re.findall(r'<bgt:id type="guid">(\w+)</bgt:id>\s*<bgt:name>(.*?)<', text))
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def ask(book, report, options, account=""):
        rows = [[re.sub(r"^\[.*?\] ", "", cell.replace("\u00a0", " ").strip()) for cell in row] for row in run(home, book, report, options)]
        cases.append({"report": report, "account": account, "from": options.get("General/Start Date", ""), "to": options.get("General/End Date", ""), "rows": rows})

    for start, end in [("2026-01-01", "2026-12-31"), ("2026-03-15", "2026-08-01")]:
        days = {"General/Start Date": start, "General/End Date": end}
        # It is always about all days.
        if start == "2026-01-01":
            ask(BOOK, "General Journal", days)
        for account in ["Bank", "Euro bank", "Euro card", "Acme", "Paris"]:
            ask(BOOK, "Transaction Breakdown Report", {**days, "General/Account": "@" + account, "General/Limit for number of columns": "50.0"}, account)
    ask(PLANNED, "Budget Report", {"General/Budget": "Year 2026", "Accounts/Account": ["Expenses", "Income"], "Accounts/Always show sub-accounts": False, "Accounts/Account Display Depth": "1"})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
