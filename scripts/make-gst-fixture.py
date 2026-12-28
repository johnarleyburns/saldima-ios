#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/gst-desktop.gnucash with GnuCash itself, for the statement of sales, purchases and the tax on
them: sales with and without tax, two kinds of tax, purchases, goods that were given back, and both in one entry. Everything in it is invented. Run it with TZ=America/Chicago
and Ubuntu's gnucash and python3-gnucash."""
import calendar
import os

from gnucash import *

PATH = os.path.abspath("Fixtures/books/gst-desktop.gnucash")
if os.path.exists(PATH):
    os.remove(PATH)
session = Session("xml://" + PATH, SessionOpenMode.SESSION_NEW_STORE)
book = session.book
usd, root, known = book.get_table().lookup("CURRENCY", "USD"), book.get_root_account(), {}


def account(name, kind, code, parent=None, text=""):
    new = Account(book)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(usd)
    new.SetCode(code)
    new.SetDescription(text)
    (known[parent] if parent else root).append_child(new)
    known[name] = new


def noon(day):
    return calendar.timegm((*(int(part) for part in day.split("-")), 18, 0, 0))


def entry(day, text, *sides, num="", notes="", entered=None, void=False, closing=False):
    """A side is an account, cents, and if wanted a memo, a state and the day that it was reconciled."""
    assert sum(side[1] for side in sides) == 0, text
    year, month, date = (int(part) for part in day.split("-"))
    new = Transaction(book)
    new.BeginEdit()
    new.SetCurrency(usd)
    new.SetDate(date, month, year)
    new.SetDescription(text)
    new.SetNum(num)
    if notes:
        new.SetNotes(notes)
    for name, cents, *more in sides:
        side = Split(book)
        side.SetParent(new)
        side.SetAccount(known[name])
        side.SetValue(GncNumeric(cents, 100))
        side.SetAmount(GncNumeric(cents, 100))
        if more:
            side.SetMemo(more[0])
        if len(more) > 1:
            side.SetReconcile(more[1])
        if len(more) > 2:
            side.SetDateReconciledSecs(noon(more[2]))
    new.SetDateEnteredSecs(noon(entered or day))
    if closing:
        new.SetIsClosingTxn(True)
    new.CommitEdit()
    if void:
        new.Void("typed twice")


account("Assets", ACCT_TYPE_ASSET, "")
account("Bank", ACCT_TYPE_BANK, "", "Assets")
account("Tools", ACCT_TYPE_ASSET, "", "Assets")
account("Tax on purchases", ACCT_TYPE_ASSET, "", "Assets")
account("Tax on sales", ACCT_TYPE_LIABILITY, "")
account("City tax", ACCT_TYPE_LIABILITY, "")
account("Goods", ACCT_TYPE_INCOME, "")
account("Services", ACCT_TYPE_INCOME, "")
account("Material", ACCT_TYPE_EXPENSE, "")
account("Rent", ACCT_TYPE_EXPENSE, "")
# The words that GnuCash's form for the UK looks for.
account("Tax on goods from the EU", ACCT_TYPE_LIABILITY, "", None, "*EUVAT*")
account("Tax back on goods from the EU", ACCT_TYPE_ASSET, "", "Assets", "*EUVAT*")
account("Goods from the EU", ACCT_TYPE_EXPENSE, "", None, "Bought *EUGOODS*")
account("Goods to the EU", ACCT_TYPE_INCOME, "", None, "*EUGOODS*")

entry("2026-01-05", "Sale with tax", ("Bank", 11000), ("Goods", -10000, "chairs"), ("Tax on sales", -1000), num="1")
entry("2026-01-06", "Sale without tax", ("Bank", 7000), ("Services", -7000), notes="Abroad")
entry("2026-01-10", "Two kinds of sales", ("Bank", 23100), ("Goods", -8000), ("Services", -13000), ("Tax on sales", -2100), num="2")
entry("2026-01-12", "Two taxes", ("Bank", 11300), ("Goods", -10000), ("Tax on sales", -1000), ("City tax", -300))
entry("2026-01-15", "Material", ("Bank", -5500), ("Material", 5000, "wood"), ("Tax on purchases", 500))
entry("2026-01-20", "Rent", ("Bank", -80000), ("Rent", 80000))
entry("2026-02-02", "Goods given back", ("Bank", -1100), ("Goods", 1000), ("Tax on sales", 100))
entry("2026-02-03", "Material given back", ("Bank", 550), ("Material", -500), ("Tax on purchases", -50))
entry("2026-02-10", "Sale paid partly with material", ("Bank", 5500), ("Material", 5000), ("Tax on purchases", 500), ("Goods", -10000), ("Tax on sales", -1000))
entry("2026-02-11", "Tools", ("Bank", -3300), ("Tools", 3000), ("Tax on purchases", 300))
entry("2026-02-20", "Tax for January", ("Bank", -3600), ("Tax on sales", 4100), ("Tax on purchases", -500))
entry("2026-03-01", "Two lines of one kind", ("Bank", -2200), ("Material", 1500, "nails"), ("Material", 500, "glue"), ("Tax on purchases", 200))
entry("2026-03-01", "Material, on the account of the sales tax", ("Bank", -3300), ("Material", 3000), ("Tax on sales", 300))
entry("2026-03-01", "Sale, on the account of the purchase tax", ("Bank", 1650), ("Goods", -1500), ("Tax on purchases", -150))
entry("2026-04-01", "Wine", ("Bank", -20000), ("Goods from the EU", 20000), ("Tax on goods from the EU", -4000), ("Tax back on goods from the EU", 4000))
entry("2026-04-02", "Cheese to France", ("Bank", 9000), ("Goods to the EU", -9000))
entry("2026-04-03", "Cheese at home", ("Bank", 6000), ("Goods to the EU", -5000), ("Tax on sales", -1000))
entry("2026-04-04", "Wine given back", ("Bank", 5000), ("Goods from the EU", -5000), ("Tax on goods from the EU", 1000), ("Tax back on goods from the EU", -1000))
entry("2026-03-02", "Typed twice", ("Bank", 2200), ("Goods", -2000), ("Tax on sales", -200), void=True)
session.save()
session.end()
