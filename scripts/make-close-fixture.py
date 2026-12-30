#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/close-desktop.gnucash: a book in dollars with income and expenses in euros and yen too, for closing a
year. Everything in it is invented. Run it with TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash."""
import pathlib

from gnucash import Account, GncNumeric, Session, SessionOpenMode, Split, Transaction
from gnucash import gnucash_core_c as c

PATH = pathlib.Path("Fixtures/books/close-desktop.gnucash").resolve()
PATH.unlink(missing_ok=True)
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NEW_STORE)
book = session.book
table, root, known = book.get_table(), book.get_root_account(), {}
unit = {code: table.lookup("CURRENCY", code) for code in ("USD", "EUR", "JPY")}
for name, kind, parent, code in [
    ("Assets", c.ACCT_TYPE_ASSET, None, "USD"), ("Bank", c.ACCT_TYPE_BANK, "Assets", "USD"), ("Euro bank", c.ACCT_TYPE_BANK, "Assets", "EUR"),
    ("Yen", c.ACCT_TYPE_CASH, "Assets", "JPY"),
    ("Equity", c.ACCT_TYPE_EQUITY, None, "USD"), ("Earned", c.ACCT_TYPE_EQUITY, "Equity", "USD"), ("Spent", c.ACCT_TYPE_EQUITY, "Equity", "USD"),
    ("Earned in euros", c.ACCT_TYPE_EQUITY, "Equity", "EUR"),
    ("Income", c.ACCT_TYPE_INCOME, None, "USD"), ("Salary", c.ACCT_TYPE_INCOME, "Income", "USD"), ("Interest", c.ACCT_TYPE_INCOME, "Income", "USD"),
    ("Euro sales", c.ACCT_TYPE_INCOME, "Income", "EUR"), ("Never used", c.ACCT_TYPE_INCOME, "Income", "USD"),
    ("Expenses", c.ACCT_TYPE_EXPENSE, None, "USD"), ("Food", c.ACCT_TYPE_EXPENSE, "Expenses", "USD"), ("Groceries", c.ACCT_TYPE_EXPENSE, "Food", "USD"),
    ("Paris", c.ACCT_TYPE_EXPENSE, "Expenses", "EUR"), ("Tokyo", c.ACCT_TYPE_EXPENSE, "Expenses", "JPY"),
    ("Taken back", c.ACCT_TYPE_EXPENSE, "Expenses", "USD"), ("Only later", c.ACCT_TYPE_EXPENSE, "Expenses", "USD")]:
    new = Account(book)
    (known[parent] if parent else root).append_child(new)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(unit[code])
    known[name] = new


def number(text):
    whole, _, rest = text.partition(".")
    return GncNumeric(int(whole + rest), 10 ** len(rest))


# Day, words, currency, sides: account, value in the currency, and how much of its own unit where that is something else.
for day, words, currency, sides in [
    ("2024-12-01", "Start", "USD", [("Bank", "20000.00"), ("Equity", "-20000.00")]),
    ("2024-12-02", "Salary of the year before", "USD", [("Bank", "1000.00"), ("Salary", "-1000.00")]),
    ("2025-01-10", "Euros bought", "USD", [("Euro bank", "2200.00", "2000.00"), ("Bank", "-2200.00")]),
    ("2025-01-20", "Yen bought", "USD", [("Yen", "340.00", "50000"), ("Bank", "-340.00")]),
    ("2025-02-01", "Salary", "USD", [("Bank", "4000.00"), ("Salary", "-4000.00")]),
    ("2025-03-01", "Interest", "USD", [("Bank", "12.34"), ("Interest", "-12.34")]),
    ("2025-04-01", "Euro invoice", "EUR", [("Euro bank", "850.50"), ("Euro sales", "-850.50")]),
    ("2025-05-01", "Hotel", "EUR", [("Paris", "300.00"), ("Euro bank", "-300.00")]),
    ("2025-05-02", "Lunch in Paris", "USD", [("Paris", "23.00", "20.00"), ("Bank", "-23.00")]),
    ("2025-06-01", "Food for a party", "USD", [("Food", "88.10"), ("Groceries", "11.90"), ("Bank", "-100.00")]),
    ("2025-07-01", "Noodles", "JPY", [("Tokyo", "1200"), ("Yen", "-1200")]),
    ("2025-08-01", "Coat", "USD", [("Taken back", "75.00"), ("Bank", "-75.00")]),
    ("2025-08-09", "Coat taken back", "USD", [("Taken back", "-75.00"), ("Bank", "75.00")]),
    ("2025-10-01", "A mistake", "USD", [("Food", "44.00"), ("Bank", "-44.00")]),
    ("2025-12-31", "Last day", "USD", [("Expenses", "5.00"), ("Bank", "-5.00")]),
    ("2026-01-01", "First day", "USD", [("Only later", "9.00"), ("Groceries", "7.00"), ("Bank", "-16.00")]),
    ("2026-02-01", "Taxi in Paris", "EUR", [("Paris", "10.00"), ("Euro bank", "-10.00")]),
    ("2026-02-02", "Noodles in Paris", "USD", [("Groceries", "3.00"), ("Bank", "-3.00")]),
]:
    year, month, date = (int(part) for part in day.split("-"))
    entry = Transaction(book)
    entry.BeginEdit()
    entry.SetCurrency(unit[currency])
    entry.SetDate(date, month, year)
    entry.SetDescription(words)
    for name, value, *more in sides:
        side = Split(book)
        side.SetParent(entry)
        side.SetAccount(known[name])
        side.SetValue(number(value))
        side.SetAmount(number(more[0] if more else value))
    entry.CommitEdit()
    if words == "A mistake":
        entry.Void("Entered twice")
session.save()
session.end()
