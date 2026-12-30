# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its own reports, for the scripts that write down what it says. Needs
gnucash-cli, 5.16 for the answers in the repo (see newer-gnucash.sh).
The program is only run, none of its report code is read."""
import html
import json
import os
import pathlib
import random
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
REPORTS = {}
TEXTS = {"Filter/Account Name Filter", "Filter/Transaction Filter"}


def find_reports(home):
    """The program tells the number of each of its reports."""
    (home / "gnucash" / "saved-reports-2.8").write_text(
        '(gnc:report-templates-for-each (lambda (guid one) (format #t "@@~a|~a~%" guid (gnc:report-template-name one))))')
    told = subprocess.run(["gnucash-cli", "--report", "list"], env={**os.environ, "XDG_DATA_HOME": str(home)}, check=True, capture_output=True, text=True).stdout
    REPORTS.update((name, guid) for guid, name in re.findall(r"@@(\w{32})\|(.*)", told))


# The ids of the budgets in the book, by name.
BUDGETS = {}


def scheme(value, is_text=False):
    if is_text:
        return json.dumps(value)
    if isinstance(value, list):
        return "(list " + " ".join(f'(gnc-account-lookup-by-name (gnc-get-current-root-account) "{name}")' for name in value) + ")"
    if isinstance(value, bool):
        return "#t" if value else "#f"
    if value in BUDGETS:
        return f'(gnc-budget-lookup "{BUDGETS[value]}" (gnc-get-current-book))'
    if re.fullmatch(r"\d{4}-\d\d-\d\d", value):
        year, month, day = (int(part) for part in value.split("-"))
        return f"(cons 'absolute (gnc-dmy2time64 {day} {month} {year}))"
    return value if re.fullmatch(r"\d+(\.\d)?", value) else "'" + value


def run(home, book, name, options, read=None):
    guid = REPORTS[name]
    sets = "".join(f'(gnc-set-option (gnc:optiondb o) "{key.split("/", 1)[0]}" "{key.split("/", 1)[1]}" {scheme(value, key in TEXTS)})' for key, value in options.items())
    (home / "gnucash" / "saved-reports-2.8").write_text(f"""
(gnc:define-report 'version 1 'name "Page" 'report-guid "{'1' * 32}" 'parent-type "{guid}"
  'options-generator (lambda () (let ((o (gnc:make-report-options "{guid}"))) {sets} o))
  'renderer (gnc:report-template-renderer/report-guid "{guid}" "{name}"))""")
    subprocess.run(
        ["gnucash-cli", "--report", "run", "--name", "Page", "--output-file", home / "page.html", book],
        env={**os.environ, "XDG_DATA_HOME": str(home), "LC_ALL": "C.UTF-8"}, check=True, capture_output=True)
    page = (home / "page.html").read_text()
    (home / "page.html").unlink()
    if read:
        return read(page)
    rows = []
    for row in page[page.index("<body"):].replace("\n", "").split("</tr>"):
        cells = []
        for about, cell in re.findall(r"<t[dh]([^>]*)>(.*?)</t[dh]>", row):
            wide = re.search(r'colspan="(\d+)', about)
            cells += [html.unescape(re.sub(r"<[^>]+>", "", cell))] + [""] * (int(wide[1]) - 1 if wide else 0)
        if any(cell.strip() for cell in cells):
            rows.append(cells)
    return rows


def some(choices, count):
    """The defaults, each choice by itself, and then mixtures."""
    yield {}
    for key, values in choices.items():
        for value in values:
            yield {key: value}
    for _ in range(count):
        yield {key: random.choice(values) for key, values in choices.items() if random.random() < 0.5}
