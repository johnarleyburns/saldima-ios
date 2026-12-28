#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/answers/tax-schedules.json: what GnuCash 5.16 says in its Tax Schedule Report about
Fixtures/books/tax-desktop.gnucash, and the TXF files that it writes. The program is only run, none of its report code is
read. It counts entries that close a year, which leaves nothing to tax, so the book is asked without that entry; and it
finds payments for estimated taxes on March 1 in no year at all, so there is none on that day."""
import gzip
import json
import os
import pathlib
import re
import subprocess
import tempfile

import gnucash_reports as gnucash
from gnucash_reports import REPORTS, ROOT, find_reports, scheme

NAME = "Tax Schedule Report/TXF Export"
YEAR = {"General/From": "2026-01-01", "General/To": "2026-12-31"}


def days(start, end):
    return {"General/From": start, "General/To": end}


CASES = [
    YEAR, days("2025-01-01", "2025-12-31"), days("2027-01-01", "2027-12-31"), days("2026-01-01", "2026-06-30"), days("2026-04-01", "2026-12-31"),
    days("2025-07-01", "2026-06-30"), days("2026-01-01", "2026-03-31"), days("2026-04-01", "2026-05-31"), days("2026-06-01", "2026-08-31"), days("2026-09-01", "2026-12-31"),
    {**YEAR, "Display/Do not use special date processing": True}, {**days("2027-01-01", "2027-12-31"), "Display/Do not use special date processing": True},
    {**YEAR, "Display/Suppress $0.00 values": True}, {**days("2025-01-01", "2025-12-31"), "Display/Suppress $0.00 values": True},
    {**YEAR, "Accounts/Select Accounts (none = all)": ["Tips", "Rent", "Food", "Quarterly"]},
    {**YEAR, "Accounts/Select Accounts (none = all)": ["Interest"]}, {**YEAR, "Accounts/Select Accounts (none = all)": ["Third Bank", "Ads", "Marked only"]},
    {**YEAR, "Accounts/Select Accounts (none = all)": ["Texas", "Unused", "Gains"], "Display/Suppress $0.00 values": True},
]


def read(page):
    """The accounts with trouble, and every code with its accounts and their transactions."""
    page = page[page.index("<body"):].replace("\n", "")
    # Every cell holds a table of its own.
    page = re.sub(r"<table[^>]*><tbody><tr><td[^>]*>((?:(?!</?t[adhr]).)*)</td></tr></tbody></table>", r"\1", page)
    troubles, codes, account, copy, is_form = [], [], None, 1, False
    for row in re.findall(r"<tr[^>]*>(.*?)</tr>", page):
        cells = [re.sub(r"\s+", " ", gnucash.html.unescape(re.sub(r"<[^>]+>", "", cell)).replace("\u00a0", " ")).strip() for cell in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", row)]
        first, last = cells[0], cells[-1].replace(",", "")
        if len(cells) == 5 and cells[1].startswith("Set as tax-related"):
            troubles.append([first, None if cells[2] == "None" else cells[2]])
        elif first.startswith("Form or Schedule /"):
            is_form = True
        elif found := re.search(r"\((\d{3})\), Item (\d+): (.*)$", first):
            for one in codes[-1]["accounts"]:
                if "item" not in one:
                    one["item"], one["payer"] = int(found[2]), found[3]
        elif found := re.search(r"^Total For .*\((\d{3})\)$", first):
            if not codes or codes[-1]["code"] != found[1] or codes[-1]["total"]:
                # Without any transaction there is only its total.
                codes.append({"code": found[1], "copy": copy, "accounts": []})
            codes[-1]["total"] = last
        elif first.startswith("Total For Account:"):
            account["total"] = last
        elif first.startswith("Total For"):
            pass
        elif len(cells) == 1 and (found := re.search(r"\((\d{3})\)$", first)):
            copy = 1 if is_form else copy
            is_form = False
            codes.append({"code": found[1], "copy": copy, "accounts": [], "total": None})
        elif len(cells) == 1 and is_form:
            found = re.search(r"\((\d+)\)$", first)
            copy, is_form = int(found[1]) if found else 1, False
        elif len(cells) == 1:
            account = {"account": first, "rows": [], "total": None}
            codes[-1]["accounts"].append(account)
        elif len(cells) == 6 and first != "Date":
            account["rows"].append(cells[:5] + [last])
        else:
            assert cells[0] in ("Date", "Account"), cells
    return {"troubles": troubles, "codes": codes}


def txf(home, book, options):
    """The records of the file, without their free text."""
    guid = REPORTS[NAME]
    sets = "".join(f'(gnc-set-option (gnc:optiondb o) "{key.split("/", 1)[0]}" "{key.split("/", 1)[1]}" {scheme(value)})' for key, value in options.items())
    (home / "gnucash" / "saved-reports-2.8").write_text(f"""
(gnc:define-report 'version 1 'name "Page" 'report-guid "{'1' * 32}" 'parent-type "{guid}"
  'options-generator (lambda () (let ((o (gnc:make-report-options "{guid}"))) {sets} o))
  'export-types (gnc:report-template-export-types (gnc:find-report-template "{guid}"))
  'export-thunk (gnc:report-template-export-thunk (gnc:find-report-template "{guid}"))
  'renderer (gnc:report-template-renderer/report-guid "{guid}" "{NAME}"))""")
    subprocess.run(
        ["gnucash-cli", "--report", "run", "--name", "Page", "--export-type", "TXF", "--output-file", home / "out.txf", book],
        env={**os.environ, "XDG_DATA_HOME": str(home), "LC_ALL": "C.UTF-8"}, check=True, capture_output=True)
    records = [record.strip("\n").split("\n") for record in (home / "out.txf").read_text().split("\n^")]
    (home / "out.txf").unlink()
    return [[line for line in record if line[0] != "X"] for record in records[1:] if record != [""]]


os.environ["TZ"] = "UTC"
cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    raw = (ROOT / "Fixtures/books/tax-desktop.gnucash").read_bytes()
    text = (gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw).decode()
    book, closing = home / "book.gnucash", re.compile(r"<gnc:transaction version=\"2.0.0\">(?:(?!</gnc:transaction>).)*book_closing.*?</gnc:transaction>\n", re.S)
    assert len(closing.findall(text)) == 1
    book.write_text(closing.sub("", text))
    for options in CASES:
        said = gnucash.run(home, book, NAME, options, read)
        cases.append({"options": options, **said, "txf": txf(home, book, options)})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
