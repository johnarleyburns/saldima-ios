#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/answers/germany.json: what the German tax report of GnuCash 5.16 says about Fixtures/books/germany-desktop.gnucash,
and the fields of the file that it writes. The program shows that report only with LC_ALL=de_DE.UTF-8. It is only run, none of
its report code is read. Its report leaves out accounts that are neither income nor expenses."""
import html
import json
import os
import pathlib
import re
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
GUID = "758b125c05e54531a7dec5f1ef0ef9c8"


def run(home, start, end, kind=None):
    def day(text):
        year, month, day = (int(part) for part in text.split("-"))
        return f"(cons 'absolute (gnc-dmy2time64 {day} {month} {year}))"
    (home / "gnucash" / "saved-reports-2.8").write_text(f"""
(gnc:define-report 'version 1 'name "Page" 'report-guid "{'1' * 32}" 'parent-type "{GUID}"
  'options-generator (lambda () (let ((o (gnc:make-report-options "{GUID}")))
    (gnc-set-option (gnc:optiondb o) "General" "From" {day(start)}) (gnc-set-option (gnc:optiondb o) "General" "To" {day(end)})
    (gnc-set-option (gnc:optiondb o) "General" "Alternate Period" 'from-to) o))
  'export-types (gnc:report-template-export-types (gnc:find-report-template "{GUID}"))
  'export-thunk (gnc:report-template-export-thunk (gnc:find-report-template "{GUID}"))
  'renderer (gnc:report-template-renderer/report-guid "{GUID}" "Page"))""")
    out = home / "out"
    subprocess.run(
        ["gnucash-cli", "--report", "run", "--name", "Page", *(["--export-type", kind] if kind else []), "--output-file", out, ROOT / "Fixtures/books/germany-desktop.gnucash"],
        env={**os.environ, "XDG_DATA_HOME": str(home), "TZ": "UTC", "LC_ALL": "de_DE.UTF-8", "LANGUAGE": "en"}, check=True, capture_output=True)
    return out.read_text()


answers = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    for start, end in [("2025-12-01", "2025-12-31"), ("2026-01-01", "2026-01-31"), ("2026-02-01", "2026-02-28"), ("2026-01-01", "2026-03-31"), ("2026-04-01", "2026-06-30"), ("2026-01-01", "2026-12-31")]:
        page, accounts = run(home, start, end), {}
        for row in re.findall(r"<tr.*?</tr>", page[page.index("<body"):], re.S):
            cells = [html.unescape(re.sub(r"<[^>]+>", "", cell)).strip() for cell in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", row, re.S)]
            if len(cells) == 3 and cells[1] not in ("", "Sub-1"):
                accounts[cells[0]] = cells[1].replace(".", "").replace(",", ".")
        answers.append({"from": start, "to": end, "accounts": accounts, "fields": re.findall(r'Nr="(\d+)">(-?[\d.]+)<', run(home, start, end, "XML"))})
(ROOT / "Fixtures/answers/germany.json").write_text("[\n" + ",\n".join(json.dumps(one, ensure_ascii=False) for one in answers) + "\n]\n")
