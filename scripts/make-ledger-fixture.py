#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/ledger-desktop.gnucash with GnuCash itself, for the reports that list transactions: codes and
descriptions of accounts, numbers, memos, notes, cleared and reconciled lines, voided transactions, the same words in
another order, and entries that were made on another day. Everything in it is invented. Run it with TZ=America/Chicago
and Ubuntu's gnucash and python3-gnucash."""
import calendar
import os

from gnucash import *

PATH = os.path.abspath("Fixtures/books/ledger-desktop.gnucash")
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


account("Assets", ACCT_TYPE_ASSET, "1000")
account("Bank", ACCT_TYPE_BANK, "1200", "Assets", "The account at the corner")
account("Cash", ACCT_TYPE_CASH, "1100", "Assets", "In the drawer")
account("Owed to us", ACCT_TYPE_ASSET, "", "Assets")
account("Card", ACCT_TYPE_CREDIT, "2100", None, "Blue card")
account("Loan", ACCT_TYPE_LIABILITY, "2200")
account("Capital", ACCT_TYPE_EQUITY, "3000")
account("Income", ACCT_TYPE_INCOME, "4000")
account("Sales", ACCT_TYPE_INCOME, "4100", "Income")
account("Interest", ACCT_TYPE_INCOME, "4200", "Income")
account("Expenses", ACCT_TYPE_EXPENSE, "5000")
account("Rent", ACCT_TYPE_EXPENSE, "5200", "Expenses", "For the shop")
account("Office", ACCT_TYPE_EXPENSE, "5100", "Expenses")
account("Paper", ACCT_TYPE_EXPENSE, "5110", "Office")

entry("2025-11-28", "Start", ("Bank", 300000, "", "y", "2025-12-31"), ("Capital", -300000))
entry("2025-12-15", "Rent", ("Bank", -80000, "December", "y", "2025-12-31"), ("Rent", 80000), num="101")
entry("2025-12-31", "Closing Entries", ("Rent", -80000), ("Capital", 80000), num="1", closing=True)
entry("2025-12-31", "Closing Entries without the mark", ("Office", -500), ("Capital", 500), num="2")
entry("2026-01-02", "Rent", ("Bank", -80000, "January", "y", "2026-01-31"), ("Rent", 80000, "for January"), num="102")
entry("2026-01-02", "Paper shop", ("Card", -2599), ("Paper", 2599, "two boxes"), notes="Ask for a discount", entered="2026-01-09")
entry("2026-01-05", "Sale to Ann", ("Bank", 45000, "", "y", "2026-01-31"), ("Sales", -45000), num="7")
entry("2026-01-05", "Sale to Bob", ("Owed to us", 12050), ("Sales", -12050), num="10", notes="Pays in February")
entry("2026-01-31", "Interest", ("Bank", 117, "", "y", "2026-01-31"), ("Interest", -117))
entry("2026-02-02", "Rent", ("Bank", -80000, "February", "c"), ("Rent", 80000), num="103", entered="2026-01-30")
entry("2026-02-03", "Bob", ("Bank", 12050, "", "c"), ("Owed to us", -12050))
entry("2026-02-14", "Card", ("Bank", -2599, "", "c"), ("Card", 2599, "all of it", "y", "2026-02-20"))
entry("2026-02-14", "Sale, some in cash", ("Bank", 20000), ("Cash", 5000, "in the drawer"), ("Sales", -25000, "#market"), num="11", notes="The market on Saturday")
entry("2026-02-16", "Sale to Ann", ("Bank", 9900), ("Sales", -9900), num="12", void=True)
entry("2026-03-01", "rent", ("Bank", -82000, "March"), ("Rent", 82000), num="104")
entry("2026-03-03", "Shop and paper", ("Cash", -3010), ("Office", 1000, "pens"), ("Paper", 2010, "#market paper"))
entry("2026-03-08", "Loan", ("Bank", 100000), ("Loan", -100000), notes="From my aunt")
entry("2026-03-09", "Paper given back", ("Card", 799), ("Paper", -799))
entry("2026-04-01", "Rent", ("Bank", -82000, "April"), ("Rent", 82000), num="105")
entry("2026-04-06", "Loan", ("Loan", 10000), ("Bank", -10250), ("Office", 250, "fee"))
entry("2026-06-30", "Between accounts", ("Cash", 4000), ("Bank", -4000))
entry("2026-07-01", "Twice in one account", ("Bank", -3000, "first"), ("Bank", -2000, "second"), ("Paper", 5000))
entry("2026-12-27", "Sale to Zoe", ("Bank", 30000), ("Sales", -30000), num="13")
entry("2027-01-03", "Sale to Zoe", ("Cash", 1000), ("Sales", -1000), num="14")
session.save()
session.end()
