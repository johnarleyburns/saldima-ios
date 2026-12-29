#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw its Advanced Portfolio and its Investment Portfolio of Fixtures/books/portfolio-desktop.gnucash.

    portfolio-answers.py > Fixtures/answers/portfolios.json

The program is only run. Where it is mistaken (docs/UPSTREAM.md), the test says so."""
import json
import os
import pathlib
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
BOOK = ROOT / "Fixtures/books/portfolio-desktop.gnucash"
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def ask(report, day, basis="", fees="", source="pricedb-nearest", listed=True):
        options = {"General/Date": day, "Accounts/Include accounts with no shares": True, "General/Price Source": source}
        options["Display/Share decimal places" if basis else "General/Share decimal places"] = "4.0"
        if basis:
            options |= {"General/Basis calculation method": basis, "General/How to report brokerage fees": fees, "General/Set preference for price list data": listed}
        rows = [[cell.replace("\u00a0", " ").strip() for cell in row] for row in run(home, BOOK, report, options)]
        cases.append({"report": report, "day": day, "basis": basis, "fees": fees, "source": source, "listed": listed, "rows": rows})

    for day in ["2025-04-10", "2025-07-01", "2025-10-01", "2025-12-31"]:
        for basis in ["average-basis", "fifo-basis", "filo-basis"]:
            for fees in ["include-in-basis", "include-in-gain", "ignore-brokerage"]:
                ask("Advanced Portfolio", day, basis, fees)
        ask("Advanced Portfolio", day, "average-basis", "include-in-basis", "pricedb-latest")
        ask("Advanced Portfolio", day, "average-basis", "include-in-basis", listed=False)
        for source in ["pricedb-nearest", "pricedb-before", "pricedb-latest"]:
            ask("Investment Portfolio", day, source=source)
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
