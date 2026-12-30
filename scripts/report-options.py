#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Asks GnuCash 5.16 for the options of each of its reports, and what they are at first.

    report-options.py > Fixtures/reports/options.json

The program is only run, none of its report code is read."""
import json
import os
import pathlib
import re
import subprocess
import tempfile

from gnucash_reports import REPORTS, ROOT, find_reports

BOOK = ROOT / "Fixtures/books/budget-desktop.gnucash"

with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    page = REPORTS["Sample Report"]
    asked = "\n".join(
        f"""(catch #t (lambda () (gnc:options-for-each (lambda (x)
          (format #t "@@~s ~s ~s ~s~%" "{guid}" (GncOption-get-section x) (GncOption-get-name x) (format #f "~s" (GncOption-get-value x)))) (gnc:make-report-options "{guid}")))
          (lambda x (format #t "@!~s ~s~%" "{name}" x)))""" for name, guid in REPORTS.items())
    (home / "gnucash" / "saved-reports-2.8").write_text(f"""(define is-done #f)
(gnc:define-report 'version 1 'name "Page" 'report-guid "{'1' * 32}" 'parent-type "{page}"
  'options-generator (lambda () (if (not is-done) (begin (set! is-done #t) {asked})) (gnc:make-report-options "{page}"))
  'renderer (gnc:report-template-renderer/report-guid "{page}" "Sample Report"))""")
    said = subprocess.run(
        ["gnucash-cli", "--report", "run", "--name", "Page", "--output-file", home / "page.html", BOOK], env={**os.environ, "XDG_DATA_HOME": str(home)},
        check=True, capture_output=True, text=True, timeout=120).stdout
    names, found = {guid: name for name, guid in REPORTS.items()}, {}
    for guid, section, name, value in re.findall(r'^@@"(\w{32})" ("(?:[^"\\]|\\.)*") ("(?:[^"\\]|\\.)*") ("(?:[^"\\]|\\.)*")$', said, re.M):
        value = re.sub(r"#<swig-pointer (\S+) \* \w+>", r"#<\1>", json.loads(value))
        found.setdefault(names[guid], {})[json.loads(section) + "/" + json.loads(name)] = re.sub(r"\b[0-9a-f]{12}\b", "", value)
    for line in re.findall(r"^@!.*", said, re.M):
        raise SystemExit(line)
    print(json.dumps(dict(sorted(found.items())), ensure_ascii=False, indent=1))
