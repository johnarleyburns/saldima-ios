#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its multicolumn Income Statement and Balance Sheet of Fixtures/books/reports-desktop.gnucash,
with several periods side by side, and writes down each line.

    column-answers.py > Fixtures/answers/columns.json

The app must say the same. Needs GnuCash 5.16 (see newer-gnucash.sh). The program is only run, none of its report code is
read.
"""
import json
import os
import pathlib
import random
import tempfile

from gnucash_reports import ROOT, find_reports, run, some

os.environ["TZ"] = "UTC"
random.seed(20270105)
BOOK = ROOT / "Fixtures/books/reports-desktop.gnucash"
YES = [True, False]
SPANS = [("2026-01-01", "2026-12-31"), ("2025-01-01", "2026-12-31"), ("2026-02-15", "2026-08-20"), ("2025-11-01", "2026-04-30"),
         ("2025-12-31", "2026-08-30"), ("2025-10-30", "2026-03-31")]
STEPS = ["YearDelta", "HalfYearDelta", "QuarterDelta", "MonthDelta", "TwoWeekDelta", "WeekDelta"]
CHOICES = {
    "Accounts/Levels of Subaccounts": ["all", "1", "2", "3", "4"], "Display/Include accounts with zero total balances": YES, "Display/Omit zero balance figures": YES,
    "Display/Parent account amounts include children": YES, "Display/Label sections": YES, "Display/Include totals": YES, "General/Period order is most recent first": YES}
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for report, more in [("Income Statement (Multicolumn)", {"General/If more than 1 period column, include overall period?": YES}), ("Balance Sheet (Multicolumn)", {})]:
        for index, options in enumerate(some(CHOICES | more, 90)):
            start, end = SPANS[0] if index < 20 else random.choice(SPANS)
            options = {"General/Start Date": start, "General/End Date": end, "General/Period duration": "QuarterDelta" if index < 20 else random.choice(STEPS), **options}
            def ask(options):
                return [[cell.replace("\u00a0", " ").strip() for cell in row] for row in run(home, BOOK, report, options)]
            rows, isTitled = ask(options), options.get("Display/Label sections", True)
            # Without titles GnuCash leaves out the days too.
            days = [cell for cell in (rows if isTitled else ask({**options, "Display/Label sections": True}))[0][1:] if cell]
            lines = []
            # The names come first, each level in a column of its own, and then a column for each period.
            for row in rows[1 if isTitled else 0:]:
                depth = next((index for index, cell in enumerate(row) if cell), 0)
                names, amounts = row[:depth + 1], row[len(row) - len(days):]
                # One period alone has its amounts in columns of their own, a deeper one further to the left.
                if len(days) == 1:
                    amounts = ["".join(row[depth + 1:])]
                lines.append([depth, names[depth], *amounts])
            cases.append({"report": report, "options": options, "days": days, "rows": lines})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
