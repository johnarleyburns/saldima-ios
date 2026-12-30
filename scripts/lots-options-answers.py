#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw its Investment Lots of Fixtures/books/lots-desktop.gnucash and portfolio-desktop.gnucash with one option after the other.

    lots-options-answers.py > Fixtures/answers/lots-options.json

Each row has the name of its column with every number, because the options change which columns there are. The program is only run."""
import json
import os
import pathlib
import re
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
AGE, GROUP = "Columns/Long term gains age (years)", "Columns/Group gains by age (short term and long term)"
LOOSE, DOUBTFUL = "Validation/Warn if a split is not assigned to a lot", "Validation/Include only accounts with warnings"


def read(page):
    found, head = [], []
    for row in page[page.index("<body"):].replace("\n", "").split("</tr>"):
        cells = [re.sub(r"<[^>]+>", "", cell).replace("&nbsp;", " ").replace("\u00a0", " ").strip() for cell in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", row)]
        if "Sold Splits" in cells:
            head = cells if cells[0] or not head else head
        elif len(cells) == 1 and cells[0]:
            found.append({"text": cells[0]})
        elif any(cells):
            found.append({"text": cells[0], "cells": {name: cell for name, cell in zip(head, cells, strict=True) if cell and name != "Lot Title"}})
    return found


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def ask(book, start, end, options):
        rows = run(home, ROOT / f"Fixtures/books/{book}.gnucash", "Investment Lots", {"General/Start date": start, "General/End date": end, "Chart/Show Chart": False, **options}, read)
        cases.append({"book": book, "from": start, "to": end, "options": options, "rows": rows})

    whole = ("lots-desktop", "2023-01-01", "2025-12-31")
    full = {"Columns/Show ROI columns": True, GROUP: "gains-and-sales", "Display/Show lot split rows": True, LOOSE: "list", "Validation/Warn if a lot has a blank title": True}
    for options in [{}, full, {**full, GROUP: "no"}, {**full, DOUBTFUL: True}, {DOUBTFUL: True, LOOSE: "no"}, {AGE: "0.5"}, {AGE: "2.0"}]:
        ask(*whole, options)
    ask("lots-desktop", "2025-01-01", "2025-12-31", full)
    ask("lots-desktop", "2025-03-04", "2025-08-31", full)
    for years, days in [("0.5", ["2024-08-06", "2024-08-07"]), ("1.0", ["2025-02-05", "2025-02-06"]), ("1.5", ["2025-08-06", "2025-08-07"]), ("2.0", ["2026-02-05", "2026-02-06"])]:
        for day in days:
            ask("lots-desktop", "2023-01-01", day, {AGE: years})
    for unsorted in [True, False]:
        for empty in [True, False]:
            ask("portfolio-desktop", "2023-01-01", "2026-12-31", {"Accounts/Include accounts with no lots": unsorted, "Accounts/Include accounts with no shares": empty})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
