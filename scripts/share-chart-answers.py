#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw its Securities and its Price of two books in Fixtures/books.

    share-chart-answers.py > Fixtures/answers/share-charts.json

The program is only run. A price is told by its day, counted from the first one, and as a number."""
import json
import os
import pathlib
import re
import tempfile

import gnucash_reports
from gnucash_reports import REPORTS, ROOT, find_reports, run

os.environ["TZ"] = "UTC"
usual = gnucash_reports.scheme


def scheme(value, is_text=False):
    if isinstance(value, str) and value.startswith("@"):
        space, code = value[1:].split(":")
        return f'(gnc-commodity-table-lookup (gnc-commodity-table-get-table (gnc-get-current-book)) "{space}" "{code}")'
    return usual(value, is_text)


gnucash_reports.scheme = scheme


def read(page):
    if '"datasets"' not in page:
        return []
    data = json.loads(re.search(r'"data" : (\[.*?\])[,\s]*\n', page, re.S)[1])
    if isinstance(data[0], dict):
        return [[round(point["x"] * 365), point["y"]] for point in data]
    return [[label.split(" - ")[0], number] for label, number in zip(json.loads(re.search(r'"labels" : (\[.*?\])', page, re.S)[1]), data, strict=True)]


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for name, year, units in [("portfolio-desktop", 2025, ["INVENTED:ALDR", "INVENTED:SAGE", "INVENTED:DOGW", "INVENTED:ELMX", "INVENTED:BRCH", "CURRENCY:EUR"]),
                              ("currency-desktop", 2026, ["INVENTED:ACME", "INVENTED:FUND", "CURRENCY:EUR", "CURRENCY:JPY", "CURRENCY:KWD"])]:
        book = ROOT / f"Fixtures/books/{name}.gnucash"
        for day in [f"{year}-06-30", f"{year}-12-31"]:
            for source in ["pricedb-nearest", "pricedb-before", "pricedb-latest", "average-cost", "weighted-average"]:
                for most in ["7.0", "24.0"]:
                    rows = run(home, book, "Securities", {"General/End Date": day, "General/Price Source": source, "Display/Maximum Slices": most}, read)
                    cases.append({"book": name, "report": "Securities", "day": day, "source": source, "most": int(float(most)), "rows": rows})
        for unit in units:
            for other in ["USD", "EUR"]:
                for source in ["weighted-average", "actual-transactions", "pricedb"]:
                    if unit != "CURRENCY:" + other:
                        rows = run(home, book, "Price" if "Price" in REPORTS else "Price Scatterplot", {
                            "General/Start Date": f"{year}-01-01", "General/End Date": f"{year}-12-31", "General/Step Size": "YearDelta", "Price/Report's currency": "@CURRENCY:" + other,
                            "Price/Price of Commodity": "@" + unit, "Price/Price Source": source}, read)
                        cases.append({"book": name, "report": "Price", "unit": unit, "in": other, "source": source, "rows": rows})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
