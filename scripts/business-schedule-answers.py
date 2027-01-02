#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/answers/business-schedules.json: what GnuCash 5.18 says in its Tax Schedule Report about three made-up companies
(Fixtures/books/tax-F1120.gnucash, tax-F1120S.gnucash and tax-F1065.gnucash), and the TXF files that it writes, for two years.
It also tries every number from 1000 to 1999 on accounts of each kind, to see which ones a company can use. Only numbers, names of
accounts and amounts are written down. The program is only run, none of its report code is read.

    business-schedule-answers.py            (the first time "business-schedule-answers.py books" makes the books)
"""
import gzip
import html
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile

FORMS = {
    "F1120": {"Sales": 1003, "Returns": 1005, "Interest": 1007, "Wages": 1085, "Meals": 1153, "Gifts": 1101, "Bank": 1172, "Owed": 1174, "Doubtful": 1176, "Machines": 1192, "Payable": 1209, "Loan": 1217, "Stock": 1223, "Paid": 1225, "Kept": 1233, "Prepaid": 1161},
    "F1120S": {"Sales": 1259, "Returns": 1261, "Interest": 1497, "Wages": 1303, "Meals": 1369, "Gifts": 1510, "Bank": 1535, "Owed": 1537, "Doubtful": 1539, "Machines": 1555, "Payable": 1573, "Loan": 1581, "Stock": 1585, "Paid": 1587, "Kept": 1595, "Prepaid": 1530},
    "F1065": {"Sales": 1617, "Returns": 1619, "Interest": 1809, "Wages": 1664, "Meals": 1736, "Gifts": 1829, "Bank": 1864, "Owed": 1865, "Doubtful": 1866, "Machines": 1873, "Payable": 1884, "Loan": 1892, "Stock": 1914, "Paid": 1920, "Kept": 1900, "Prepaid": 1665},
}
NAME = "Tax Schedule Report/TXF Export"


def make(path, codes, entries=True):
    """Runs inside GnuCash's own Python."""
    import gnucash as g
    kinds = {
        "Sales": "INCOME", "Returns": "INCOME", "Interest": "INCOME", "Wages": "EXPENSE", "Meals": "EXPENSE", "Gifts": "EXPENSE", "Prepaid": "EXPENSE", "Bank": "BANK", "Owed": "RECEIVABLE",
        "Doubtful": "ASSET", "Machines": "ASSET", "Payable": "PAYABLE", "Loan": "LIABILITY", "Stock": "EQUITY", "Paid": "EQUITY", "Kept": "EQUITY"}
    if os.path.exists(path):
        os.remove(path)
    session = g.Session("xml://" + path, g.SessionOpenMode.SESSION_NEW_STORE)
    book = session.book
    usd, accounts = book.get_table().lookup("CURRENCY", "USD"), {}
    for name, code in codes:
        one = g.Account(book)
        one.SetName(name)
        one.SetType(getattr(g, "ACCT_TYPE_" + kinds.get(name, name.split(" ")[0])))
        one.SetCommodity(usd)
        book.get_root_account().append_child(one)
        one.SetTaxRelated(True)
        one.SetTaxUSCode(f"N{code}")
        accounts[name] = one
    for day, text, *sides in [
        ((5, 1, 2025), "Start", ("Bank", 5000000), ("Stock", -1000000), ("Paid", -4000000)), ((1, 6, 2025), "Machine", ("Machines", 1200000), ("Loan", -900000), ("Bank", -300000)),
        ((3, 9, 2025), "Work", ("Owed", 250000), ("Sales", -250000)), ((10, 2, 2026), "More work", ("Bank", 812345), ("Sales", -812345)),
        ((11, 2, 2026), "Taken back", ("Returns", 12345), ("Bank", -12345)), ((1, 3, 2026), "Wages", ("Wages", 300000), ("Bank", -300000)),
        ((2, 3, 2026), "Lunch", ("Meals", 4550), ("Payable", -4550)), ((3, 3, 2026), "Gift", ("Gifts", 10000), ("Bank", -10000)),
        ((4, 4, 2026), "Interest", ("Bank", 777), ("Interest", -777)), ((5, 4, 2026), "Loan paid", ("Loan", 100000), ("Bank", -100000)),
        ((15, 4, 2026), "Quarter", ("Prepaid", 50000), ("Bank", -50000)), ((6, 5, 2026), "Doubt", ("Kept", 25000), ("Doubtful", -25000)),
    ] if entries else []:
        entry = g.Transaction(book)
        entry.BeginEdit()
        entry.SetCurrency(usd)
        entry.SetDate(*day)
        entry.SetDescription(text)
        for name, cents in sides:
            side = g.Split(book)
            side.SetParent(entry)
            side.SetAccount(accounts[name])
            side.SetValue(g.GncNumeric(cents, 100))
            side.SetAmount(g.GncNumeric(cents, 100))
        entry.CommitEdit()
    session.save()
    session.end()


if len(sys.argv) > 2:
    make(sys.argv[2], json.loads(sys.argv[3]), sys.argv[1] == "book")
    sys.exit()

import gnucash_reports as gnucash
from gnucash_reports import REPORTS, ROOT, find_reports, scheme


def built(path, codes, form, entries):
    """With who files, which its Python cannot say."""
    subprocess.run(["gnucash-python", str(pathlib.Path(__file__).resolve()), "book" if entries else "list", str(path), json.dumps(codes)], check=True, capture_output=True)
    raw = path.read_bytes()
    text = (gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw).decode()
    slot = '<slot><slot:key>type</slot:key><slot:value type="string">' + form + "</slot:value></slot>"
    return re.sub(r'(<book:id type="guid">\w+</book:id>)', r"\1\n<book:slots><slot><slot:key>tax_US</slot:key><slot:value type=\"frame\">" + slot.replace("\\", "") + "</slot:value></slot></book:slots>", text, count=1).replace('\\"', '"')


def words(page):
    return [line.strip() for line in html.unescape(re.sub(r"<[a-z/!][^>]*>", "\n", page[page.index("<body"):], flags=re.I)).split("\n") if line.strip()]


def read(page):
    """The accounts that do not fit, and for each number its accounts with the balance before, the entries and the sum."""
    lines = words(page)
    start = next(place for place, line in enumerate(lines) if line.startswith("Form or Schedule"))
    wrong = [lines[place - 1] for place in range(start) if lines[place].startswith("Set as tax-related")]
    codes, place, account = [], start, None
    number = r"^-?[\d,]+\.\d\d$"
    while place < len(lines):
        line = lines[place]
        if line == "Total For" and (found := re.search(r"\((\d{4})\)$", lines[place + 1])):
            if not codes or codes[-1]["code"] != found[1]:
                codes.append({"code": found[1], "accounts": []})
            codes[-1]["total"] = lines[place + 2].replace(",", "")
            place += 3
        elif line == "Total For":
            place += 3
        elif (found := re.search(r"\((\d{4})\)$", line)) and lines[place + 2] == "Date":
            codes.append({"code": found[1], "accounts": [{"account": lines[place + 1], "rows": []}]})
            account = codes[-1]["accounts"][-1]
            place += 2
        elif lines[place:place + 2] == ["Date", "Num"]:
            place += 6
        elif line.startswith("Balance on") and line.endswith("For"):
            place += 3
        elif line.startswith("Balance on"):
            account["before"] = lines[place + 1].replace(",", "")
            place += 2
        elif re.fullmatch(number, line):
            account["rows"].append(line.replace(",", ""))
            place += 1
        else:
            place += 1
    return {"wrong": wrong, "codes": codes}


def txf(home, book, options):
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
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    cases, usable = [], []
    for form, codes in FORMS.items():
        book = ROOT / f"Fixtures/books/tax-{form}.gnucash"
        if sys.argv[1:] == ["books"]:
            book.write_text(built(home / "new.gnucash", list(codes.items()), form, True))
        for year in [2025, 2026]:
            options = {"General/From": f"{year}-01-01", "General/To": f"{year}-12-31", "General/Alternate Period": "from-to"}
            cases.append({"form": form, "year": year, **gnucash.run(home, book, NAME, options, read), "txf": txf(home, book, options)})
        for kind in ["INCOME", "EXPENSE", "ASSET", "LIABILITY", "EQUITY"]:
            every = home / "every.gnucash"
            every.write_text(built(home / "new.gnucash", [(f"{kind} {code}", code) for code in range(1000, 2000)], form, False))
            lines = words(gnucash.run(home, every, NAME, {}, lambda page: page))
            start = next(place for place, line in enumerate(lines) if line.startswith("Form or Schedule"))
            usable.append({"form": form, "kind": kind, "codes": re.findall(r"\((\d{4})\)", "\n".join(lines[start:]))})
(ROOT / "Fixtures/answers/business-schedules.json").write_text(json.dumps({"cases": cases, "usable": usable}, ensure_ascii=False, separators=(",", ":")).replace('{"form"', '\n{"form"') + "\n")
