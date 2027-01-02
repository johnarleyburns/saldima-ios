#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/answers/german-vat.json: what GnuCash 5.18 writes into its file for German tax programs, for an account with each of the
numbers 1 to 99 that has taken in, or cost, 1,234.57 euros. Null is a number that it does not know for that kind of account.
Its report only exists in German, so the program in gnucash-cli has to start with LC_ALL=de_DE.UTF-8. It is only run, and none of its
report code is read. (1,234.50 would come out as 2469: it writes the top of the reduced fraction.)"""
import concurrent.futures
import gzip
import json
import os
import pathlib
import re
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
GUID = "758b125c05e54531a7dec5f1ef0ef9c8"
MAKE = """
import json, sys
import gnucash as g
for path, kind, code in json.loads(sys.argv[1]):
    session = g.Session("xml://" + path, g.SessionOpenMode.SESSION_NEW_STORE); book = session.book
    euro = book.get_table().lookup("CURRENCY", "EUR"); made = {}
    for name, type in [("Bank", g.ACCT_TYPE_BANK), ("It", g.ACCT_TYPE_INCOME if kind == "income" else g.ACCT_TYPE_EXPENSE)]:
        one = made[name] = g.Account(book); one.SetName(name); one.SetType(type); one.SetCommodity(euro); book.get_root_account().append_child(one)
    made["It"].SetTaxRelated(True); made["It"].SetTaxUSCode("K%02d" % code)
    entry = g.Transaction(book); entry.BeginEdit(); entry.SetCurrency(euro); entry.SetDate(15, 2, 2026)
    for name, cents in [("It", -123457 if kind == "income" else 123457), ("Bank", 123457 if kind == "income" else -123457)]:
        side = g.Split(book); side.SetParent(entry); side.SetAccount(made[name]); side.SetValue(g.GncNumeric(cents, 100)); side.SetAmount(g.GncNumeric(cents, 100))
    entry.CommitEdit(); session.save(); session.end()
"""


def ask(home, path):
    home.joinpath("gnucash").mkdir(parents=True)
    day = lambda month, day: f"(cons 'absolute (gnc-dmy2time64 {day} {month} 2026))"
    sets = f"""(gnc-set-option (gnc:optiondb o) "General" "From" {day(1, 1)}) (gnc-set-option (gnc:optiondb o) "General" "To" {day(3, 31)}) (gnc-set-option (gnc:optiondb o) "General" "Alternate Period" 'from-to)"""
    (home / "gnucash" / "saved-reports-2.8").write_text(f"""
(gnc:define-report 'version 1 'name "Page" 'report-guid "{'1' * 32}" 'parent-type "{GUID}" 'options-generator (lambda () (let ((o (gnc:make-report-options "{GUID}"))) {sets} o))
  'export-types (gnc:report-template-export-types (gnc:find-report-template "{GUID}")) 'export-thunk (gnc:report-template-export-thunk (gnc:find-report-template "{GUID}"))
  'renderer (gnc:report-template-renderer/report-guid "{GUID}" "Page"))""")
    out = home / "out.xml"
    subprocess.run(["gnucash-german", "--report", "run", "--name", "Page", "--export-type", "XML f\u00fcr Elster", "--output-file", out, path], env={**os.environ, "XDG_DATA_HOME": str(home)}, capture_output=True)
    found = re.search(r'<Kennzahl Nr="(\d+)">(-?\d+)<', out.read_text()) if out.exists() else None
    return int(found[2]) if found else None


with tempfile.TemporaryDirectory() as folder:
    folder = pathlib.Path(folder)
    books = [(str(folder / f"{kind}{code}.gnucash"), kind, code) for kind in ("income", "expense") for code in range(1, 100)]
    (folder / "make.py").write_text(MAKE)
    subprocess.run(["gnucash-python", str(folder / "make.py"), json.dumps(books)], check=True, capture_output=True)
    answers = {"income": {}, "expense": {}}
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        for (path, kind, code), value in zip(books, pool.map(lambda book: ask(folder / f"home{book[1]}{book[2]}", book[0]), books)):
            answers[kind][str(code)] = value
(ROOT / "Fixtures/answers/german-vat.json").write_text(json.dumps(answers, separators=(",", ":")) + "\n")
