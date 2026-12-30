#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 keep some reports with changed options, as "Save Report Configuration" does.

    make-saved-reports.py > Fixtures/reports/saved-reports-2.8

The accounts are those of Fixtures/books/portfolio-desktop.gnucash. The program is only run."""
import os
import pathlib
import subprocess
import tempfile

from gnucash_reports import REPORTS, ROOT, find_reports

BOOK = ROOT / "Fixtures/books/portfolio-desktop.gnucash"


def of(*names):
    return "(list " + " ".join(f'(gnc-account-lookup-by-name (gnc-get-current-root-account) "{name}")' for name in names) + ")"


def unit(space, code):
    return f'(gnc-commodity-table-lookup (gnc-commodity-table-get-table (gnc-get-current-book)) "{space}" "{code}")'


CASES = [
    ("Balance Sheet", 'My \\"sheet\\"', [
        ("Accounts", "Levels of Subaccounts", "'all"), ("Commodities", "Price Source", "'average-cost"), ("General", "Balance Sheet Date", "(cons 'relative 'end-prev-year)"),
        ("Display", "Parent account balances", "'omit-bal"), ("Display", "Parent account subtotals", "'t"), ("Display", "Include equity total", "#f"),
        ("Commodities", "Show Exchange Rates", "#t")]),
    ("Income Statement (Multicolumn)", "Monate", [
        ("General", "Period duration", "'MonthDelta"), ("General", "Start Date", "(cons 'relative 'start-prev-quarter)"), ("General", "End Date", "(cons 'relative 'end-prev-quarter)"),
        ("Accounts", "Levels of Subaccounts", "2")]),
    ("Transaction Report", "Bank", [
        ("Accounts", "Accounts", of("Bank", "Euro bank")), ("General", "Start Date", "(cons 'absolute (gnc-dmy2time64 1 2 2025))"),
        ("General", "End Date", "(cons 'absolute (gnc-dmy2time64-end 30 6 2025))"), ("Sorting", "Primary Key", "'date"), ("Sorting", "Primary Subtotal for Date Key", "'quarterly"),
        ("Filter", "Transaction Filter", '"ought"'), ("Display", "Memo", "#f"), ("Accounts", "Filter Type", "'include"), ("Accounts", "Filter By?", of("Fees"))]),
    ("Net Worth Linechart", "Net worth", [("General", "Step Size", "'QuarterDelta"), ("Display", "Show Asset & Liability", "#f")]),
    ("Advanced Portfolio", "Shares", [("General", "Basis calculation method", "'fifo-basis"), ("Accounts", "Accounts", of("Alder Mills")), ("General", "Date", "(cons 'relative 'today)")]),
    ("Price", "Alder", [("Price", "Price of Commodity", unit("INVENTED", "ALDR")), ("Price", "Price Source", "'pricedb")]),
    ("Balance Forecast", "Ahead", [("Display", "Show reserve line", "#t"), ("Display", "Reserve amount", "250")]),
    ("Balance Sheet (eguile)", "Another", []),
]

with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    saved, guid = home / "gnucash" / "saved-reports-2.8", REPORTS["Sample Report"]
    work = ""
    for template, name, options in CASES:
        sets = "".join(f'(gnc-set-option (gnc:optiondb o) "{page}" "{key}" {value})' for page, key, value in options)
        work += f"""(let ((o (gnc:make-report-options "{REPORTS[template]}")))
          (gnc-set-option (gnc:optiondb o) "General" "Report name" "{name}") {sets}
          (gnc:report-to-template-new (gnc-report-find (gnc:make-report "{REPORTS[template]}" o))))"""
    start = f"""(define is-done #f)
(gnc:define-report 'version 1 'name "Page" 'report-guid "{'1' * 32}" 'parent-type "{guid}"
  'options-generator (lambda () (if (not is-done) (begin (set! is-done #t) {work})) (gnc:make-report-options "{guid}"))
  'renderer (gnc:report-template-renderer/report-guid "{guid}" "Sample Report"))
"""
    saved.write_text(start)
    try:
        subprocess.run(
            ["gnucash-cli", "--report", "run", "--name", "Page", "--output-file", home / "page.html", BOOK], env={**os.environ, "XDG_DATA_HOME": str(home)}, capture_output=True, timeout=60)
    except subprocess.TimeoutExpired:
        pass
    print(saved.read_text().replace(start, "").strip())
