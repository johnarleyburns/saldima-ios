#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/reports-desktop.gnucash with GnuCash itself, for the reports: accounts five levels deep, some
that are never used, a year that was closed and one that was not. Everything in it is invented. Run it with
TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash."""
import os

from gnucash import *

PATH = os.path.abspath("Fixtures/books/reports-desktop.gnucash")
if os.path.exists(PATH):
    os.remove(PATH)
session = Session("xml://" + PATH, SessionOpenMode.SESSION_NEW_STORE)
book = session.book
usd, root, known = book.get_table().lookup("CURRENCY", "USD"), book.get_root_account(), {}


def account(name, kind, parent=None, placeholder=False):
    new = Account(book)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(usd)
    new.SetPlaceholder(placeholder)
    (known[parent] if parent else root).append_child(new)
    known[name] = new


def entry(day, text, *sides):
    assert sum(cents for _, cents in sides) == 0, text
    year, month, date = (int(part) for part in day.split("-"))
    new = Transaction(book)
    new.BeginEdit()
    new.SetCurrency(usd)
    new.SetDate(date, month, year)
    new.SetDescription(text)
    for name, cents in sides:
        side = Split(book)
        side.SetParent(new)
        side.SetAccount(known[name])
        side.SetValue(GncNumeric(cents, 100))
        side.SetAmount(GncNumeric(cents, 100))
    new.CommitEdit()


account("Assets", ACCT_TYPE_ASSET, placeholder=True)
account("Current", ACCT_TYPE_ASSET, "Assets")
account("Bank", ACCT_TYPE_BANK, "Current")
account("Savings", ACCT_TYPE_BANK, "Bank")
account("Deep", ACCT_TYPE_BANK, "Savings")
account("Cash", ACCT_TYPE_CASH, "Current")
account("Empty", ACCT_TYPE_ASSET, "Assets")
account("Liabilities", ACCT_TYPE_LIABILITY, placeholder=True)
account("Card", ACCT_TYPE_CREDIT, "Liabilities")
account("Loan", ACCT_TYPE_LIABILITY, "Liabilities")
account("Equity", ACCT_TYPE_EQUITY, placeholder=True)
account("Opening", ACCT_TYPE_EQUITY, "Equity")
account("Retained", ACCT_TYPE_EQUITY, "Equity")
account("Drawings", ACCT_TYPE_EQUITY, "Equity")
account("Income", ACCT_TYPE_INCOME, placeholder=True)
account("Sales", ACCT_TYPE_INCOME, "Income")
account("Online", ACCT_TYPE_INCOME, "Sales")
account("Interest", ACCT_TYPE_INCOME, "Income")
account("Expenses", ACCT_TYPE_EXPENSE, placeholder=True)
account("Auto", ACCT_TYPE_EXPENSE, "Expenses")
account("Gas", ACCT_TYPE_EXPENSE, "Auto")
account("Rent", ACCT_TYPE_EXPENSE, "Expenses")
account("Unused", ACCT_TYPE_EXPENSE, "Expenses")

entry("2025-01-02", "Opening", ("Bank", 500000), ("Opening", -500000))
entry("2025-03-05", "Sale", ("Bank", 120000), ("Sales", -120000))
entry("2025-04-05", "Online sale", ("Savings", 30050), ("Online", -30050))
entry("2025-05-01", "Gas", ("Card", -4510), ("Gas", 4510))
entry("2025-06-01", "Rent", ("Bank", -80000), ("Rent", 80000))
entry("2025-12-31", "Closing Entries", ("Sales", 120000), ("Online", 30050), ("Gas", -4510), ("Rent", -80000), ("Retained", -65540))
entry("2026-02-03", "Sale", ("Bank", 90000), ("Sales", -90000))
entry("2026-02-09", "Loan", ("Bank", 200000), ("Loan", -200000))
entry("2026-03-01", "Rent", ("Bank", -85000), ("Rent", 85000))
entry("2026-03-09", "Service", ("Auto", 10025), ("Cash", -10025))
entry("2026-04-01", "Interest", ("Deep", 123), ("Interest", -123))
entry("2026-04-02", "Withdraw", ("Cash", 20000), ("Bank", -20000))
entry("2026-05-02", "To me", ("Drawings", 25000), ("Bank", -25000))
entry("2026-06-30", "Adjusting Entries accrued rent", ("Rent", 5000), ("Loan", -5000))
entry("2026-07-01", "Refund of gas", ("Gas", -1000), ("Bank", 1000))
# More than two sides, and some that only move money about.
entry("2026-08-03", "Sale with a fee", ("Bank", 97000), ("Auto", 3000), ("Online", -100000))
entry("2026-08-10", "Card and rent", ("Bank", -25000), ("Card", 20000), ("Rent", 5000))
entry("2026-08-12", "Sale, some of it for the till", ("Bank", 5000), ("Cash", -2000), ("Sales", -3000))
entry("2026-08-20", "Between two capital accounts", ("Opening", -10000), ("Retained", 10000))
entry("2026-09-01", "Capital in and out", ("Bank", 3000), ("Drawings", 5000), ("Opening", -8000))
entry("2026-09-02", "Drawings given back", ("Bank", 1000), ("Drawings", -1000))
entry("2026-09-03", "Not paid yet", ("Rent", 7000), ("Loan", -7000))
entry("2026-09-04", "To savings", ("Savings", 40000), ("Bank", -40000))
session.save()
session.end()
