#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program print the invoices of a made-up book with everything that its "Printable Invoice" can show, and
as its "Tax Invoice" and its "Receipt", and writes down what each page says.

    style-answers.py > Fixtures/answers/styles.json

The app's pages must say the same. Needs GnuCash 5.16 (see newer-gnucash.sh). The program is only run, none of its report
code is read.
"""
import gzip
import html
import json
import os
import pathlib
import re
import tempfile

import gnucash_reports
from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
usual, INVOICES = gnucash_reports.scheme, {}
gnucash_reports.scheme = lambda value, is_text=False: (
    f'(gncInvoiceLookupFlip "{INVOICES[value]}" (gnc-get-current-book))' if value in INVOICES else usual(value, is_text))
ALL = {f"Display/{one}": True for one in ["Use Detailed Tax Summary", "Invoice owner ID", "Invoice Notes", "Job Details"]} | {"Display Columns/Tax Amount": True}


def text(page):
    """The cells of each row, or a line that stands alone."""
    if "<body" not in page:
        return []
    body = re.sub(r"<style.*?</style>", "", page[page.index("<body"):], flags=re.S).replace("\n", " ")
    body = re.sub(r"<br\s*/?>", " / ", re.sub(r"</(tr|p|h\d|table)>", "\n", re.sub(r"</t[dh]>", "\t", body)))
    rows = [[re.sub(r'\s+|^"> ', " ", cell.replace("\u00a0", " ")).strip(" /") for cell in html.unescape(re.sub(r"<[^>]+>", " ", row)).split("\t")] for row in body.split("\n")]
    # Today's date stands alone in its row, and would be another one each time.
    rows = [row for row in rows if not (len([cell for cell in row if cell]) == 1 and re.fullmatch(r"\d\d/\d\d/\d\d", "".join(row)))]
    return [[cell.removeprefix('"> ') for cell in row if cell] for row in rows if any(row)]


pages = {}
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for path in [ROOT / "Fixtures/books/business-desktop.gnucash", ROOT / "Fixtures/books/party-desktop.gnucash"]:
        data = path.read_bytes()
        book = (gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data).decode()
        INVOICES.clear()
        for guid, number in re.findall(r"<invoice:guid type=\"guid\">(\w+)</invoice:guid>\s*<invoice:id>([^<]*)</invoice:id>", book):
            INVOICES["#" + number] = guid
        for one in sorted(INVOICES):
            if not re.match(r"#(1|CN)", one):
                continue
            chosen = {"General/Invoice Number": one}
            pages[f"{path.stem} {one[1:]}"] = {
                "all": run(home, path, "Printable Invoice", chosen | ALL, text),
                "tax": run(home, path, "Tax Invoice", chosen | {"Elements/Show net price": True, "Elements/Show Job number": True}, text)}
print(json.dumps(pages, indent=1, ensure_ascii=False))
