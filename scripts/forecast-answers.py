#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its Balance Forecast and its Future Scheduled Transactions Summary of
Fixtures/books/schedule-desktop.gnucash, for many times and accounts, and writes down the numbers.

    forecast-answers.py > Fixtures/answers/forecasts.json

The app must say the same. Needs GnuCash 5.16 (see newer-gnucash.sh). The program is only run, none of its report code is
read.
"""
import json
import os
import pathlib
import random
import re
import tempfile

from gnucash_reports import ROOT, find_reports, run, some

os.environ["TZ"] = "UTC"
random.seed(20270102)
BOOK = ROOT / "Fixtures/books/schedule-desktop.gnucash"
STEPS = ["DayDelta", "WeekDelta", "TwoWeekDelta", "MonthDelta", "QuarterDelta", "HalfYearDelta", "YearDelta"]
SPANS = [
    ("2026-01-01", "2026-03-31"), ("2026-03-15", "2026-06-30"), ("2026-07-01", "2026-12-31"), ("2027-01-01", "2027-02-28"), ("2026-02-28", "2026-02-28"),
    ("2026-04-01", "2026-05-31"), ("2028-02-01", "2028-03-31")]
ACCOUNTS = [["Bank"], ["Bank", "Savings"], ["Card"], ["Bank", "Savings", "Card"], ["Rent"]]


def lines(page):
    """The name of each line of the chart with its numbers, below its days."""
    if '"datasets"' not in page:
        return []
    labels = json.loads(re.search(r'"labels" : (\[.*?\])', page, re.S)[1])
    names = re.findall(r'"label" : "(.*?)"', page)
    numbers = [json.loads(one) for one in re.findall(r'"data" : (\[.*?\])', page, re.S)]
    return [["Date"] + labels] + [[name] + one for name, one in zip(names, numbers, strict=True)]


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    for options in some({"General/Interval": STEPS, "Display/Show future minimum": [True]}, 50):
        start, end = random.choice(SPANS)
        options = {"General/Start Date": start, "General/End Date": end, "Accounts/Accounts": random.choice(ACCOUNTS), **options}
        cases.append({"report": "Balance Forecast", "options": options, "rows": run(home, BOOK, "Balance Forecast", options, lines)})
    # Each day by itself tells on which days something happens.
    for start, end in SPANS + [(f"{year}-{month:02d}-{day:02d}",) * 2 for year, month in [(2026, 1), (2026, 2), (2026, 5), (2026, 8), (2027, 2)] for day in range(1, 29)]:
        options = {"General/Start Date": start, "General/End Date": end, "Accounts/Levels of Subaccounts": "all"}
        rows = run(home, BOOK, "Future Scheduled Transactions Summary", options)
        cases.append({"report": "Future Scheduled Transactions Summary", "options": options, "rows": [[cell.replace("\u00a0", " ").strip() for cell in row] for row in rows]})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
