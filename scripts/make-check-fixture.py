#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/check-desktop.gnucash: a small book with payments that can be printed on checks. Everything in it is invented. Run it with TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash."""
import pathlib

from gnucash import Account, GncNumeric, Session, SessionOpenMode, Split, Transaction
from gnucash import gnucash_core_c as c

PATH = pathlib.Path("Fixtures/books/check-desktop.gnucash").resolve()
PATH.unlink(missing_ok=True)
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NEW_STORE)
book = session.book
table, root, known = book.get_table(), book.get_root_account(), {}
unit = table.lookup("CURRENCY", "USD")
for name, kind, parent in [
    ("Assets", c.ACCT_TYPE_ASSET, None), ("Bank", c.ACCT_TYPE_BANK, "Assets"), ("Equity", c.ACCT_TYPE_EQUITY, None),
    ("Expenses", c.ACCT_TYPE_EXPENSE, None), ("Office", c.ACCT_TYPE_EXPENSE, "Expenses"), ("Meals", c.ACCT_TYPE_EXPENSE, "Expenses"), ("Rent", c.ACCT_TYPE_EXPENSE, "Expenses")]:
    new = Account(book)
    (known[parent] if parent else root).append_child(new)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(unit)
    known[name] = new

# Day, number, payee, notes, sides: account, cents, memo.
for day, number, payee, notes, sides in [
    ("2026-01-02", "", "Start", "", [("Bank", 5000000, ""), ("Equity", -5000000, "")]),
    ("2026-02-03", "1042", "Juniper Supply Company", "Their invoice 77", [("Bank", -123456, "For the office"), ("Office", 120050, "Paper"), ("Meals", 3406, "Snacks")]),
    ("2026-03-04", "1043", "Alder Lane Homes", "", [("Bank", -90000, "Rent for March"), ("Rent", 90000, "")]),
    ("2026-04-05", "1044", "Birch Bakery", "", [("Bank", -7, ""), ("Meals", 7, "")]),
    ("2026-05-06", "1045", "Cedar Tools", "", [("Bank", -2100, ""), ("Office", 2100, "")]),
]:
    year, month, date = (int(part) for part in day.split("-"))
    entry = Transaction(book)
    entry.BeginEdit()
    entry.SetCurrency(unit)
    entry.SetDate(date, month, year)
    entry.SetNum(number)
    entry.SetDescription(payee)
    entry.SetNotes(notes)
    for name, cents, memo in sides:
        side = Split(book)
        side.SetParent(entry)
        side.SetAccount(known[name])
        side.SetValue(GncNumeric(cents, 100))
        side.SetAmount(GncNumeric(cents, 100))
        side.SetMemo(memo)
    entry.CommitEdit()
session.save()
session.end()
