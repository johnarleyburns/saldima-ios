#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its own reports of Fixtures/books/reports-desktop.gnucash, with many sets of options,
and writes down every line.

    report-answers.py > Fixtures/answers/reports.json

The app's reports must say the same. Needs Ubuntu's gnucash. The program is only run, none of its report code is read.
"""
import html
import json
import os
import pathlib
import random
import re
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
BOOK = ROOT / "Fixtures/books/reports-desktop.gnucash"
random.seed(20261227)
# As `gnucash-cli --report show` says them.
REPORTS = {}
for name in ["Balance Sheet", "Income Statement", "Profit & Loss", "Trial Balance", "Account Summary"]:
    shown = subprocess.run(["gnucash-cli", "--report", "show", "--name", name], capture_output=True, text=True).stdout
    REPORTS[name] = re.search(r"guid: (\w{32})", shown)[1]


def scheme(value):
    if isinstance(value, bool):
        return "#t" if value else "#f"
    if re.fullmatch(r"\d{4}-\d\d-\d\d", value):
        year, month, day = (int(part) for part in value.split("-"))
        return f"(cons 'absolute (gnc-dmy2time64 {day} {month} {year}))"
    return value if value.isdigit() else "'" + value


def run(home, name, options):
    guid = REPORTS[name]
    sets = "".join(f'(gnc-set-option (gnc:optiondb o) "{key.split("/", 1)[0]}" "{key.split("/", 1)[1]}" {scheme(value)})' for key, value in options.items())
    (home / "gnucash" / "saved-reports-2.8").write_text(f"""
(gnc:define-report 'version 1 'name "Page" 'report-guid "{'1' * 32}" 'parent-type "{guid}"
  'options-generator (lambda () (let ((o (gnc:make-report-options "{guid}"))) {sets} o))
  'renderer (gnc:report-template-renderer/report-guid "{guid}" "{name}"))""")
    subprocess.run(
        ["gnucash-cli", "--report", "run", "--name", "Page", "--output-file", home / "page.html", BOOK],
        env={**os.environ, "XDG_DATA_HOME": str(home), "LC_ALL": "C.UTF-8"}, check=True, capture_output=True)
    page = (home / "page.html").read_text()
    (home / "page.html").unlink()
    rows = []
    for row in page[page.index("<body"):].replace("\n", "").split("</tr>"):
        cells = []
        for about, cell in re.findall(r"<t[dh]([^>]*)>(.*?)</t[dh]>", row):
            wide = re.search(r'colspan="(\d+)', about)
            cells += [html.unescape(re.sub(r"<[^>]+>", "", cell))] + [""] * (int(wide[1]) - 1 if wide else 0)
        if any(cell.strip() for cell in cells):
            rows.append(cells)
    return rows


def tree(rows):
    """Depth, words, and the amount, wherever its column is. Only the words of a code column come before them."""
    found = []
    for cells in rows:
        words = cells[0]
        depth = (len(words) - len(words.lstrip("\u00a0 "))) // 6
        amounts = [cell.strip() for cell in cells[1:] if cell.strip()]
        assert len(amounts) <= 1, cells
        found.append([depth, words.strip(), amounts[0] if amounts else ""])
    return found


def columns(rows, count):
    """The name and the amounts, without what only makes room between them."""
    return [[cells[0].strip()] + [cell.strip() for cell in cells[-count:]] for cells in rows]


def some(choices, count):
    """The defaults, each choice by itself, and then mixtures."""
    yield {}
    for key, values in choices.items():
        for value in values:
            yield {key: value}
    for _ in range(count):
        yield {key: random.choice(values) for key, values in choices.items() if random.random() < 0.5}


TREE = {
    "Accounts/Levels of Subaccounts": ["all", "1", "2", "4"], "Display/Parent account balances": ["recursive-bal", "omit-bal"],
    "Display/Parent account subtotals": ["t"], "Display/Include accounts with zero total balances": [False], "Display/Omit zero balance figures": [True],
}
FLAT = {"Accounts/Flatten list to depth limit": [True]}
SHEET = {f"Display/{key}": [False] for key in [
    "Label the assets section", "Include assets total", "Label the liabilities section", "Include liabilities total", "Label the equity section", "Include equity total"]}
INCOME = {f"Display/{key}": [False] for key in [
    "Label the revenue section", "Include revenue total", "Label the expense section", "Include expense total", "Display in standard, income first, order"]}
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()

    def add(name, options, read):
        cases.append({"report": name, "options": options, "rows": read(run(home, name, options))})

    for options in some({**TREE, **FLAT, **SHEET, "General/Use standard US layout": [False]}, 30):
        add("Balance Sheet", {"General/Balance Sheet Date": random.choice(["2026-12-31", "2025-12-30", "2025-12-31", "2026-03-09"]), **options}, tree)
    for name, count in [("Income Statement", 30), ("Profit & Loss", 2)]:
        for options in list(some({**TREE, **FLAT, **INCOME}, count))[0 if count > 2 else -4:]:
            start, end = random.choice([("2026-01-01", "2026-12-31"), ("2025-01-01", "2025-12-31"), ("2025-01-01", "2026-12-31"), ("2026-03-01", "2026-03-31")])
            add(name, {"General/Start Date": start, "General/End Date": end, **options}, tree)
    for options in some({**TREE, "Accounts/Depth limit behavior": ["flatten", "truncate"]}, 30):
        # Without the column of codes, the name comes first.
        add("Account Summary", {"General/Date": random.choice(["2026-12-31", "2025-12-30"]), "Display/Account Code": False, **options}, tree)
    for variation in ["current", "pre-adj", "work-sheet"]:
        for start, end in [("2026-01-01", "2026-12-31"), ("2025-01-01", "2025-12-31"), ("2026-07-01", "2026-12-31")]:
            # With more levels, GnuCash moves the first two amounts of the work sheet out of their columns.
            for levels in ["1"] if variation == "work-sheet" else ["1", "2", "all"]:
                add("Trial Balance", {
                    "General/Start of Adjusting/Closing": start, "General/Date of Report": end,
                    "General/Report variation": variation, "Accounts/Levels of Subaccounts": levels}, lambda rows: columns(rows, 10 if variation == "work-sheet" else 2))
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
