#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program print every invoice and bill of Fixtures/books/business-desktop.gnucash with its own
"Printable Invoice", for a business with a made-up name, and writes down what each page says.

    print-answers.py > Fixtures/answers/printed.json

The app's pages must say the same. Needs Ubuntu's gnucash. The program is only run, none of its report code is read.
"""
import gzip
import html
import json
import os
import pathlib
import re
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
REPORT = "5123a759ceb9483abf2182d01c140e8d"  # As `gnucash-cli --report show` says it.
OWN = {
    "Company Name": "Juniper & Sons", "Company Address": "5 High St\nSpringfield", "Company Contact Person": "Bo Example",
    "Company Phone Number": "555 0100", "Company Fax Number": "555 0101", "Company Email Address": "bo@example.test",
    "Company Website URL": "https://example.test", "Company ID": "TAX-9",
}

data = (ROOT / "Fixtures/books/business-desktop.gnucash").read_bytes()
book = (gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data).decode()


def slot(key, kind, value):
    return f'<slot><slot:key>{key}</slot:key><slot:value type="{kind}">{value}</slot:value></slot>'


business = "".join(slot(key, "string", html.escape(value)) for key, value in OWN.items())
options = slot("options", "frame", slot("Business", "frame", business))
if "<book:slots>" in book:
    book = book.replace("<book:slots>", "<book:slots>" + options, 1)
else:
    book = re.sub(r'(<book:id type="guid">\w+</book:id>)', lambda found: f"{found[1]}<book:slots>{options}</book:slots>", book, count=1)

documents = re.findall(r"<invoice:guid type=\"guid\">(\w+)</invoice:guid>\s*<invoice:id>([^<]*)</invoice:id>", book)
pages = {}
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    (home / "book.gnucash").write_text(book)
    for guid, number in documents:
        # A saved report, as the program keeps them for a person, with this invoice chosen.
        (home / "gnucash" / "saved-reports-2.8").write_text(f"""
(gnc:define-report 'version 1 'name "Page" 'report-guid "{'1' * 32}" 'parent-type "{REPORT}"
  'options-generator (lambda ()
    (let ((options (gnc:make-report-options "{REPORT}")))
      (gnc-set-option (gnc:optiondb options) "General" "Invoice Number" (gncInvoiceLookupFlip "{guid}" (gnc-get-current-book)))
      options))
  'renderer (gnc:report-template-renderer/report-guid "{REPORT}" "Printable Invoice"))""")
        subprocess.run(
            ["gnucash-cli", "--report", "run", "--name", "Page", "--output-file", home / "page.html", home / "book.gnucash"],
            env={**os.environ, "XDG_DATA_HOME": str(home), "LC_ALL": "C.UTF-8"}, check=True, capture_output=True)
        page = (home / "page.html").read_text()
        page = page[page.index("<body"):].replace("\n", "")
        page = re.sub(r"<br\s*/?>", "\n", re.sub(r"</t[dh]>", "\t", re.sub(r"</tr>", "\v", page)))
        page = re.sub(r"<[^>]+>", "", page)
        rows = [[cell.strip() for cell in row.split("\t") if cell.strip()] for row in page.split("\v")]
        # Today's date stands alone in its row, and would be another one each time.
        pages[number] = [row for row in rows if row and not (len(row) == 1 and re.fullmatch(r"\d\d/\d\d/\d\d", row[0]))]
print(json.dumps({"own": OWN, "pages": pages}, indent=1, ensure_ascii=False))
