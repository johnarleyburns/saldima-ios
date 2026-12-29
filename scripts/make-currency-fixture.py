#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/currency-desktop.gnucash: a book in dollars with euros, yen, Kuwaiti dinars, shares and a fund, and
prices for them. Everything in it is invented. Run it with TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash."""
import datetime
import pathlib

from gnucash import Account, GncCommodity, GncNumeric, GncPrice, Session, SessionOpenMode, Split, Transaction
from gnucash import gnucash_core_c as c

PATH = pathlib.Path("Fixtures/books/currency-desktop.gnucash").resolve()
PATH.unlink(missing_ok=True)
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NEW_STORE)
book = session.book
table, root, known = book.get_table(), book.get_root_account(), {}
unit = {code: table.lookup("CURRENCY", code) for code in ("USD", "EUR", "JPY", "KWD", "GBP")}
for code, name, fraction in [("ACME", "Acme Widgets", 10000), ("FUND", "Example Fund", 1000)]:
    unit[code] = table.insert(GncCommodity(book, name, "INVENTED", code, "", fraction))
for name, kind, parent, code in [
    ("Assets", c.ACCT_TYPE_ASSET, None, "USD"), ("Bank", c.ACCT_TYPE_BANK, "Assets", "USD"), ("Euro bank", c.ACCT_TYPE_BANK, "Assets", "EUR"),
    ("Yen", c.ACCT_TYPE_CASH, "Assets", "JPY"), ("Dinars", c.ACCT_TYPE_CASH, "Assets", "KWD"), ("Broker", c.ACCT_TYPE_ASSET, "Assets", "USD"),
    ("Acme", c.ACCT_TYPE_STOCK, "Broker", "ACME"), ("Fund", c.ACCT_TYPE_MUTUAL, "Broker", "FUND"), ("Pounds", c.ACCT_TYPE_BANK, "Assets", "GBP"),
    ("Euro card", c.ACCT_TYPE_CREDIT, None, "EUR"), ("Equity", c.ACCT_TYPE_EQUITY, None, "USD"),
    ("Income", c.ACCT_TYPE_INCOME, None, "USD"), ("Salary", c.ACCT_TYPE_INCOME, "Income", "USD"), ("Euro sales", c.ACCT_TYPE_INCOME, "Income", "EUR"),
    ("Expenses", c.ACCT_TYPE_EXPENSE, None, "USD"), ("Food", c.ACCT_TYPE_EXPENSE, "Expenses", "USD"), ("Paris", c.ACCT_TYPE_EXPENSE, "Expenses", "EUR"),
    ("Fees", c.ACCT_TYPE_EXPENSE, "Expenses", "USD")]:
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
    ("2026-01-01", "Start", "USD", [("Bank", "20000.00"), ("Equity", "-20000.00")]),
    ("2026-01-10", "Euros bought", "USD", [("Euro bank", "2200.00", "2000.00"), ("Bank", "-2200.00")]),
    ("2026-01-20", "Yen bought", "USD", [("Yen", "340.00", "50000"), ("Bank", "-340.00")]),
    ("2026-02-01", "Dinars bought", "USD", [("Dinars", "326.00", "100.125"), ("Bank", "-326.00")]),
    ("2026-02-10", "Acme bought", "USD", [("Acme", "1000.00", "10.0000"), ("Fees", "7.00"), ("Bank", "-1007.00")]),
    ("2026-03-01", "Salary", "USD", [("Bank", "4000.00"), ("Salary", "-4000.00")]),
    ("2026-03-15", "Hotel", "EUR", [("Paris", "300.00"), ("Euro card", "-300.00")]),
    ("2026-04-01", "Euro invoice", "EUR", [("Euro bank", "850.50"), ("Euro sales", "-850.50")]),
    ("2026-04-10", "Card paid", "EUR", [("Euro card", "300.00"), ("Euro bank", "-300.00")]),
    ("2026-05-05", "More Acme", "USD", [("Acme", "1320.00", "12.0000"), ("Bank", "-1320.00")]),
    ("2026-05-20", "Fund bought", "USD", [("Fund", "500.00", "33.333"), ("Bank", "-500.00")]),
    ("2026-06-01", "Food", "USD", [("Food", "88.10"), ("Bank", "-88.10")]),
    ("2026-07-01", "Lunch in Paris", "USD", [("Paris", "23.00", "20.00"), ("Bank", "-23.00")]),
    ("2026-08-01", "Acme sold", "USD", [("Bank", "650.00"), ("Acme", "-650.00", "-5.0000")]),
    ("2026-09-01", "Euros sold", "USD", [("Bank", "590.00"), ("Euro bank", "-590.00", "-500.00")]),
    ("2026-10-01", "Pounds bought", "USD", [("Pounds", "130.00", "100.00"), ("Bank", "-130.00")]),
    ("2026-12-15", "Euro dinner", "EUR", [("Paris", "45.67"), ("Euro card", "-45.67")]),
]:
    year, month, date = (int(part) for part in day.split("-"))
    entry = Transaction(book)
    entry.BeginEdit()
    entry.SetCurrency(unit[currency])
    entry.SetDate(date, month, year)
    entry.SetDescription(words)
    for name, value, *amount in sides:
        side = Split(book)
        side.SetParent(entry)
        side.SetAccount(known[name])
        side.SetValue(number(value))
        side.SetAmount(number(amount[0] if amount else value))
    entry.CommitEdit()

prices = book.get_price_db()
# There is none for the pounds. The yen and the dinars are also told the other way around, or by way of euros.
for code, currency, day, value in [
    ("EUR", "USD", "2026-01-10", "1.10"), ("EUR", "USD", "2026-03-31", "1.15"), ("EUR", "USD", "2026-06-30", "1.2025"), ("EUR", "USD", "2026-12-20", "1.18"),
    ("USD", "JPY", "2026-02-01", "147.5"), ("USD", "JPY", "2026-11-30", "155.25"), ("KWD", "EUR", "2026-06-15", "2.85"),
    ("ACME", "USD", "2026-02-10", "100.00"), ("ACME", "USD", "2026-06-30", "125.50"), ("ACME", "USD", "2026-11-01", "131.0625"),
    ("FUND", "EUR", "2026-06-30", "13.40"), ("FUND", "USD", "2026-05-20", "15.00")]:
    price = GncPrice(book)
    price.begin_edit()
    price.set_commodity(unit[code])
    price.set_currency(unit[currency])
    price.set_time64(datetime.datetime(*(int(part) for part in day.split("-")), 12))
    price.set_source(c.PRICE_SOURCE_USER_PRICE)
    price.set_typestr("last")
    price.set_value(number(value))
    price.commit_edit()
    prices.add_price(price)
session.save()
session.end()
