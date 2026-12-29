#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw its IFRS weighted-average report of Fixtures/books/average-desktop.gnucash.

    average-answers.py > Fixtures/answers/average.json

The program is only run."""
import json
import os
import pathlib
import tempfile

import gnucash_reports
from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
plain = gnucash_reports.scheme


def scheme(value, is_text=False):
    """This report asks for one account at a time, and for a currency."""
    if isinstance(value, tuple):
        return f'(gnc-account-lookup-by-name (gnc-get-current-root-account) "{value[0]}")'
    if value == "EUR":
        return '(gnc-commodity-table-lookup (gnc-commodity-table-get-table (gnc-get-current-book)) "CURRENCY" "EUR")'
    return plain(value, is_text)


gnucash_reports.scheme = scheme
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for name in ["Alder Mills", "Cedar Tools", "Oak Street"]:
        for start, end in [("2024-01-01", "2026-12-31"), ("2025-01-01", "2025-12-31"), ("2024-01-01", "2024-10-15")]:
            for capital in [True, False]:
                rows = run(home, ROOT / "Fixtures/books/average-desktop.gnucash", "IFRS weighted-average cost basis report", {
                    "General/Start Date": start, "General/End Date": end, "General/Stock Account": (name,), "General/Proceeds Account": ("Bank",),
                    "General/Dividend Account": ("Dividends",), "General/Fees Account": ("Fees",), "General/Cap Gains Account": ("Gains",),
                    "General/Capitalise purchase commissions": capital})
                rows = [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]
                cases.append({"account": name, "from": start, "to": end, "capital": capital, "rows": [row for row in rows if row[0] != "date"]})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
