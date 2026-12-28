#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program draw its reports about each customer, vendor, employee and job of
Fixtures/books/party-desktop.gnucash, and its Customer Summary, and writes down every cell.

    party-answers.py > Fixtures/answers/parties.json

The app's reports must say the same. Needs GnuCash 5.16 (see newer-gnucash.sh). The program is only run, none of its report
code is read.
"""
import gzip
import json
import os
import pathlib
import random
import re
import tempfile

import gnucash_reports
from gnucash_reports import ROOT, find_reports, run, scheme, some

os.environ["TZ"] = "UTC"
random.seed(20270101)
BOOK = ROOT / "Fixtures/books/party-desktop.gnucash"
SPANS = [
    ("2025-01-01", "2026-12-31"), ("2026-01-01", "2026-12-31"), ("2026-01-01", "2026-04-10"), ("2026-06-01", "2026-06-01"),
    ("2025-10-05", "2026-01-19"), ("2026-02-10", "2026-05-20"), ("2024-01-01", "2024-12-31"), ("2025-01-01", "2027-12-31")]
gnucash_reports.scheme = lambda value, is_text=False: value["scheme"] if isinstance(value, dict) else scheme(value, is_text)

text = gzip.decompress(BOOK.read_bytes()).decode()
parties = [
    (kind, re.search(rf"<{tag}:guid type=\"guid\">(\w+)", one)[1], re.search(rf"<{tag}:id>(.*?)<", one)[1])
    for kind, tag in [("Customer", "cust"), ("Vendor", "vendor"), ("Employee", "employee"), ("Job", "job")]
    for one in re.findall(rf"<gnc:Gnc{kind} .*?</gnc:Gnc{kind}>", text, re.S)]
parties.sort(key=lambda party: (party[0], party[2]))


def party(kind, guid):
    return {"scheme": f'(let ((o (gncOwnerNew))) (gncOwnerInit{kind} o (gnc{kind}LookupFlip "{guid}" (gnc-get-current-book))) o)'}


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)

    def add(name, options, more={}, number=""):
        # The first line is the day of the drawing.
        rows = [[cell.replace("\u00a0", " ").strip() for cell in row] for row in run(home, BOOK, name, {**options, **more})][1:]
        cases.append({"report": name, "party": number, "options": options, "rows": rows})

    for kind, guid, number in parties:
        for start, end in SPANS:
            for leading in ["duedate", "postdate"]:
                options = {"General/From": start, "General/To": end, "General/Due or Post Date": leading}
                add(f"{kind} Report", options, {
                    f"General/{kind}": party(kind, guid), "Display Columns/Sale": True, "Display Columns/Tax": True,
                    "Display Columns/Transaction Links": "simple"}, number)
    for options in some({
        "Display/Sort Column": ["profit", "markup", "sales", "expense"], "Display/Sort Order": ["descend"], "Display/Show Lines with All Zeros": [True],
        "Display/Show Inactive Customers": [True], "Display/Show Expense Column": [False]}, 30):
        start, end = random.choice(SPANS)
        add("Customer Summary", {"General/From": start, "General/To": end, **options})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
