#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 keep a "Multicolumn View" with two reports in it, as "Save Report Configuration" does.

    make-columns-fixture.py > Fixtures/reports/saved-columns-2.8

The accounts are those of Fixtures/books/portfolio-desktop.gnucash. The program is only run."""
import os
import pathlib
import subprocess
import tempfile

from gnucash_reports import REPORTS, ROOT, find_reports

BOOK = ROOT / "Fixtures/books/portfolio-desktop.gnucash"

with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    saved, page, columns = home / "gnucash" / "saved-reports-2.8", REPORTS["Sample Report"], REPORTS["Multicolumn View"]

    def one(name, options):
        sets = "".join(f'(gnc-set-option (gnc:optiondb p) "{part}" "{key}" {value})' for part, key, value in options)
        return f'(let ((p (gnc:make-report-options "{REPORTS[name]}"))) {sets} (gnc:make-report "{REPORTS[name]}" p))'

    sheet = one("Balance Sheet", [
        ("General", "Report name", '"End of last year"'), ("General", "Balance Sheet Date", "(cons 'relative 'end-prev-year)"), ("Accounts", "Levels of Subaccounts", "'all")])
    price = one("Net Worth Linechart", [("General", "Step Size", "'QuarterDelta")])
    other = one("Sample Graphs", [])
    work = f"""(let ((o (gnc:make-report-options "{columns}")))
      (gnc-set-option (gnc:optiondb o) "General" "Report name" "Everything")
      (gnc-set-option (gnc:optiondb o) "General" "Number of columns" 2)
      (gnc-set-option (gnc:optiondb o) "__general" "report-list" (list (list {sheet} 1 1 #f) (list {price} 1 1 #f) (list {other} 2 1 #f)))
      (gnc:report-to-template-new (gnc-report-find (gnc:make-report "{columns}" o))))"""
    start = f"""(define is-done #f)
(gnc:define-report 'version 1 'name "Page" 'report-guid "{'1' * 32}" 'parent-type "{page}"
  'options-generator (lambda () (if (not is-done) (begin (set! is-done #t) {work})) (gnc:make-report-options "{page}"))
  'renderer (gnc:report-template-renderer/report-guid "{page}" "Sample Report"))
"""
    saved.write_text(start)
    try:
        subprocess.run(
            ["gnucash-cli", "--report", "run", "--name", "Page", "--output-file", home / "page.html", BOOK], env={**os.environ, "XDG_DATA_HOME": str(home)}, capture_output=True, timeout=60)
    except subprocess.TimeoutExpired:
        pass
    print(saved.read_text().replace(start, "").strip())
