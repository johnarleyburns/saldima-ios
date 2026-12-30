#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw its multicolumn Income Statement and Balance Sheet of Fixtures/books/currency-desktop.gnucash without a common currency.

    each-currency-answers.py > Fixtures/answers/each-currency.json

The program is only run."""
import html
import json
import os
import pathlib
import random
import re
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
random.seed(20270105)
SPANS = [("2026-01-01", "2026-12-31"), ("2026-01-15", "2026-08-31"), ("2026-03-01", "2026-10-15")]
MORE = {
    "Display/Parent account amounts include children": [False], "Display/Include accounts with zero total balances": [False], "Accounts/Levels of Subaccounts": ["1", "2"],
    "General/Period order is most recent first": [False]}


def read(page):
    """Each line: how deep it is, its name, and for every column the amounts in it."""
    found, count = [], 1
    for row in page[page.index("<body"):].replace("\n", "").split("</tr>"):
        cells = []
        for about, cell in re.findall(r"<t[dh]([^>]*)>(.*?)</t[dh]>", row):
            wide = re.search(r'colspan="(\d+)', about)
            parts = [html.unescape(re.sub(r"<[^>]+>", "", part)).replace("\u00a0", " ").strip() for part in re.split(r"<br ?/?>", cell)]
            cells += [[part for part in parts if part]] + [[]] * (int(wide[1]) - 1 if wide else 0)
        if not any(cells):
            continue
        place = next(place for place, cell in enumerate(cells) if cell)
        if cells[place] == ["Date"] or not found and cells[place][0].startswith(("Date", "Period")):
            count = sum(1 for cell in cells[place + 1:] if cell)
            continue
        found.append({"depth": place, "name": cells[place][0], "amounts": cells[len(cells) - count:]})
    return found


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for report in ["Income Statement (Multicolumn)", "Balance Sheet (Multicolumn)"]:
        for index in range(14):
            start, end = SPANS[0] if index < 2 else random.choice(SPANS)
            options = {"General/Start Date": start, "General/End Date": end, "General/Period duration": random.choice(["QuarterDelta", "MonthDelta", "HalfYearDelta"])}
            if index:
                options.update((key, random.choice(values)) for key, values in MORE.items() if random.random() < 0.5)
            rows = run(home, ROOT / "Fixtures/books/currency-desktop.gnucash", report, {**options, "Commodities/Common Currency": False}, read)
            cases.append({"report": report, "options": options, "rows": rows})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
