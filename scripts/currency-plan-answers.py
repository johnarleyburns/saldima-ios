#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw its Income and GST Statement and its Balance Forecast of Fixtures/books/currency-desktop.gnucash
and currency-business-desktop.gnucash, and both reports on what is scheduled of currency-schedule-desktop.gnucash.

    currency-plan-answers.py > Fixtures/answers/currency-plans.json

The program is only run. Of what is scheduled only the accounts of the plan in euros are asked for: GnuCash counts just one side of a plan
between two currencies, and dollars as euros (docs/UPSTREAM.md)."""
import json
import os
import pathlib
import re
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"


def lines(page):
    if '"datasets"' not in page:
        return []
    labels, names = json.loads(re.search(r'"labels" : (\[.*?\])', page, re.S)[1]), re.findall(r'"label" : "(.*?)"', page)
    return [["Date"] + labels] + [[name] + json.loads(one) for name, one in zip(names, re.findall(r'"data" : (\[.*?\])', page, re.S), strict=True)]


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def ask(name, report, options, *more):
        rows = run(home, ROOT / f"Fixtures/books/{name}.gnucash", report, options, *more)
        rows = [[cell.replace("\u00a0", " ").strip() if isinstance(cell, str) else cell for cell in row] for row in rows]
        lists = {key.split("/")[1]: value for key, value in options.items() if isinstance(value, list)}
        cases.append({"book": name, "report": report, "accounts": lists, "from": options["General/Start Date"], "to": options["General/End Date"], "rows": rows})

    year = {"General/Start Date": "2026-01-01", "General/End Date": "2026-12-31"}
    for name, sales, purchases, taxes in [
        ("currency-desktop", ["Salary", "Euro sales"], ["Food", "Paris"], ["Fees"]), ("currency-desktop", ["Euro sales"], ["Paris"], []),
        ("currency-business-desktop", ["Euro sales", "Sales"], ["Paper"], ["Sales tax"]), ("currency-business-desktop", ["Euro sales"], ["Paper"], ["Sales tax"])]:
        ask(name, "Income and GST Statement", {**year, "Accounts/Sales": sales, "Accounts/Purchases": purchases, "Accounts/Tax Accounts": taxes})
    months = {"General/Start Date": "2026-01-31", "General/End Date": "2026-12-31", "General/Interval": "MonthDelta", "Display/Show future minimum": True}
    for accounts in [["Euro bank"], ["Bank", "Euro bank", "Yen", "Pounds", "Dinars"], ["Acme", "Fund"], ["Euro card"], ["Paris", "Food"]]:
        ask("currency-desktop", "Balance Forecast", {**months, "Accounts/Accounts": accounts}, lines)
    ask("currency-schedule-desktop", "Balance Forecast", {**months, "Accounts/Accounts": ["Paris"]}, lines)
    ask("currency-schedule-desktop", "Future Scheduled Transactions Summary", {"General/Start Date": "2026-06-01", "General/End Date": "2026-12-31", "Accounts/Levels of Subaccounts": "all"})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
