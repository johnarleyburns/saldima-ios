#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw a few reports with options that no other script asks for: where the prices of a budget come from, the
Customer Summary for some accounts, the day of exchange of the Tax Schedule Report, and the word that marks a fee in the IFRS report.

    more-options-answers.py > Fixtures/answers/more-options.json

The program is only run, none of its report code is read."""
import gzip
import json
import os
import pathlib
import re
import tempfile

import gnucash_reports
from gnucash_reports import BUDGETS, ROOT, TEXTS, find_reports, run

os.environ["TZ"] = "UTC"
FEES = "General/Action field filter for fees"
TEXTS.add(FEES)
plain = gnucash_reports.scheme
gnucash_reports.scheme = lambda value, is_text=False: (
    f'(gnc-account-lookup-by-name (gnc-get-current-root-account) "{value[0]}")' if isinstance(value, tuple) else plain(value, is_text))
BOOKS = ROOT / "Fixtures/books"


def text(name):
    raw = (BOOKS / f"{name}.gnucash").read_bytes()
    return (gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw).decode()


BUDGETS.update((name, guid) for guid, name in re.findall(r'<bgt:id type="guid">(\w+)</bgt:id>\s*<bgt:name>(.*?)<', text("currency-budget-desktop")))
SOURCES = ["pricedb-latest", "pricedb-nearest", "pricedb-before", "average-cost", "weighted-average"]
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def ask(book, report, options, told=None):
        rows = [[re.sub(r"\s+", " ", cell.replace("\u00a0", " ")).strip() for cell in row] for row in run(home, book, report, options)]
        options = {key: value[0] if isinstance(value, tuple) else value for key, value in (told or options).items()}
        cases.append({"report": report, "options": options, "rows": [[cell for cell in row if cell] for row in rows]})

    plan = {"General/Budget": "Year 2026"}
    for source in SOURCES:
        for period in "1234":
            ask(BOOKS / "currency-budget-desktop.gnucash", "Budget Flow", {**plan, "General/Period": period, "General/Price Source": source})
        # GnuCash has no prices from purchases before the budget begins.
        shown = {**plan, "Commodities/Show Exchange Rates": True, "Commodities/Price Source": source}
        ask(BOOKS / "currency-budget-desktop.gnucash", "Budget Balance Sheet", shown)
        ask(BOOKS / "currency-budget-desktop.gnucash", "Budget Income Statement", shown)
        for first, last in ["12", "22", "34", "44"]:
            ask(BOOKS / "currency-budget-desktop.gnucash", "Budget Income Statement", {
                **shown, "General/Report for range of budget periods": True, "General/Range start": first, "General/Range end": last})

    names = [name for name, kind in re.findall(r"<act:name>(.*?)</act:name>.*?<act:type>(\w+)</act:type>", text("party-desktop"), re.S) if kind in ("INCOME", "EXPENSE")]
    incomes = [name for name, kind in re.findall(r"<act:name>(.*?)</act:name>.*?<act:type>(\w+)</act:type>", text("party-desktop"), re.S) if kind == "INCOME"]
    costs = [name for name in names if name not in incomes]
    year = {"General/From": "2025-01-01", "General/To": "2026-12-31"}
    for one in [[name] for name in incomes] + [[]]:
        ask(BOOKS / "party-desktop.gnucash", "Customer Summary", {**year, "Income Accounts/Income Accounts": one})
    for one in [[name] for name in costs] + [[]]:
        ask(BOOKS / "party-desktop.gnucash", "Customer Summary", {**year, "Expense Accounts/Expense Accounts": one})
    ask(BOOKS / "party-desktop.gnucash", "Customer Summary", {**year, "Income Accounts/Income Accounts": incomes[:2], "Expense Accounts/Expense Accounts": costs[:1]})

    # A sale in euros that goes on a tax return.
    marked = text("currency-desktop")
    place = marked.index("<act:parent", marked.index("<act:name>Euro sales</act:name>"))
    slot = '<slot><slot:key>{}</slot:key><slot:value type="{}">{}</slot:value></slot>'.format
    marked = marked[:place] + "<act:slots>" + slot("tax-US", "frame", slot("code", "string", "N261")) + slot("tax-related", "string", "true") + "</act:slots>\n  " + marked[place:]
    place = marked.index("</book:id>") + len("</book:id>")
    marked = marked[:place] + "<book:slots>" + slot("tax_US", "frame", slot("name", "string", "Pat Example") + slot("type", "string", "F1040")) + "</book:slots>" + marked[place:]
    book = home / "marked.gnucash"
    book.write_text(marked)
    for last in ["2026-12-31", "2026-06-30", "2026-09-30"]:
        for day in ["conv-to-tran-date", "conv-to-report-date"]:
            ask(book, "Tax Schedule Report/TXF Export", {"General/From": "2026-01-01", "General/To": last, "Display/Currency conversion date": day})

    for name in ["Alder Mills", "Cedar Tools", "Oak Street"]:
        for word in ["Fee", "Fees"]:
            ask(BOOKS / "average-desktop.gnucash", "IFRS weighted-average cost basis report", {
                "General/Start Date": "2024-01-01", "General/End Date": "2026-12-31", "General/Stock Account": (name,), "General/Proceeds Account": ("Bank",),
                "General/Dividend Account": ("Dividends",), "General/Fees Account": ("Fees",), "General/Cap Gains Account": ("Gains",), FEES: word})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
