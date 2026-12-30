#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/average-desktop.gnucash: a book in dollars with shares written down as the stock assistant of
GnuCash does it: costs of buying and profits have sides of their own in the account of the shares. Everything in it is invented. Run it with TZ=America/Chicago and Ubuntu's gnucash and
python3-gnucash."""
import datetime
import pathlib

from gnucash import Account, GncCommodity, GncNumeric, GncPrice, Session, SessionOpenMode, Split, Transaction
from gnucash import gnucash_core_c as c

PATH = pathlib.Path("Fixtures/books/average-desktop.gnucash").resolve()
PATH.unlink(missing_ok=True)
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NEW_STORE)
book = session.book
table, root, known = book.get_table(), book.get_root_account(), {}
unit = {code: table.lookup("CURRENCY", code) for code in ("USD", "EUR")}
SHARES = {"ALDR": "Alder Mills", "BRCH": "Birch Rail", "CEDR": "Cedar Tools", "ELMX": "Elm Export", "NUTM": "Nutmeg", "OAKS": "Oak Street"}
for code, name in SHARES.items():
    unit[code] = table.insert(GncCommodity(book, name, "INVENTED", code, "", 10000))
for name, kind, parent, code in [
    ("Assets", c.ACCT_TYPE_ASSET, None, "USD"), ("Bank", c.ACCT_TYPE_BANK, "Assets", "USD"), ("Euro bank", c.ACCT_TYPE_BANK, "Assets", "EUR"),
    ("Broker", c.ACCT_TYPE_ASSET, "Assets", "USD"), ("Equity", c.ACCT_TYPE_EQUITY, None, "USD"),
    ("Income", c.ACCT_TYPE_INCOME, None, "USD"), ("Dividends", c.ACCT_TYPE_INCOME, "Income", "USD"), ("Gains", c.ACCT_TYPE_INCOME, "Income", "USD"),
    ("Euro dividends", c.ACCT_TYPE_INCOME, "Income", "EUR"), ("Euro gains", c.ACCT_TYPE_INCOME, "Income", "EUR"),
    ("Expenses", c.ACCT_TYPE_EXPENSE, None, "USD"), ("Fees", c.ACCT_TYPE_EXPENSE, "Expenses", "USD"), ("Euro fees", c.ACCT_TYPE_EXPENSE, "Expenses", "EUR"),
    ] + [(name, c.ACCT_TYPE_MUTUAL if "Fund" in name else c.ACCT_TYPE_STOCK, "Broker", code) for code, name in SHARES.items()]:
    new = Account(book)
    (known[parent] if parent else root).append_child(new)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(unit[code])
    known[name] = new


def number(text):
    whole, _, rest = text.partition(".")
    return GncNumeric(int(whole + rest), 10 ** len(rest))


# Day, words, currency, sides: account, value in the currency, how much of its own unit where that is something else, and its action.
for day, words, currency, sides in [
    ("2024-01-02", "Start", "USD", [("Bank", "100000.00"), ("Equity", "-100000.00")]),
    ("2024-01-03", "Euros", "USD", [("Euro bank", "22000.00", "20000.00"), ("Bank", "-22000.00")]),
    # Everything that can happen to shares.
    ("2024-02-01", "Alder bought", "USD", [("Alder Mills", "1000.00", "100", "Buy"), ("Alder Mills", "10.00", "0", "Fee"), ("Bank", "-1010.00")]),
    ("2024-04-01", "Alder bought", "USD", [("Alder Mills", "1500.00", "100", "Buy"), ("Alder Mills", "5.00", "0", "Fee"), ("Bank", "-1505.00")]),
    ("2024-06-03", "Alder sold", "USD", [("Bank", "893.00"), ("Fees", "7.00"), ("Alder Mills", "-900.00", "-50", "Sell"), ("Alder Mills", "271.25", "0", "Gain"), ("Gains", "-271.25")]),
    ("2024-07-01", "Alder dividend", "USD", [("Bank", "30.00"), ("Dividends", "-30.00"), ("Alder Mills", "0.00", "0", "Dividend")]),
    ("2024-09-02", "Alder gives money back", "USD", [("Bank", "150.00"), ("Alder Mills", "-150.00", "0", "ROC")]),
    ("2024-10-01", "Alder counts as paid out", "USD", [("Alder Mills", "60.00", "0", "Dist"), ("Gains", "-60.00")]),
    ("2024-11-01", "Alder split", "USD", [("Alder Mills", "0.00", "150", "Split")]),
    ("2025-01-02", "Alder merged", "USD", [("Alder Mills", "0.00", "-200", "Split")]),
    ("2025-02-03", "Alder dividend in shares", "USD", [("Alder Mills", "45.00", "3", "Buy"), ("Dividends", "-45.00")]),
    ("2025-03-03", "Alder sold", "USD", [("Bank", "1988.00"), ("Fees", "12.00"), ("Alder Mills", "-2000.00", "-103", "Sell"), ("Alder Mills", "158.75", "0", "Gain"), ("Gains", "-158.75")]),
    ("2025-05-05", "Alder bought", "USD", [("Alder Mills", "700.00", "35", "Buy"), ("Bank", "-700.00")]),
    # The cost of buying is an expense.
    ("2024-02-05", "Birch bought", "USD", [("Birch Rail", "2000.00", "100", "Buy"), ("Fees", "8.00"), ("Bank", "-2008.00")]),
    ("2024-08-05", "Birch sold", "USD", [("Bank", "690.00"), ("Fees", "10.00"), ("Birch Rail", "-700.00", "-40", "Sell"), ("Birch Rail", "-100.00", "0", "Gain"), ("Gains", "100.00")]),
    ("2025-04-07", "Birch sold", "USD", [("Bank", "1500.00"), ("Birch Rail", "-1500.00", "-60", "Sell"), ("Birch Rail", "300.00", "0", "Gain"), ("Gains", "-300.00")]),
    # Nobody wrote down the profit.
    ("2024-03-04", "Cedar bought", "USD", [("Cedar Tools", "300.00", "30", "Buy"), ("Bank", "-300.00")]),
    ("2024-05-06", "Cedar bought", "USD", [("Cedar Tools", "500.00", "40", "Buy"), ("Bank", "-500.00")]),
    ("2025-01-13", "Cedar sold", "USD", [("Bank", "450.00"), ("Cedar Tools", "-450.00", "-33", "Sell")]),
    # In euros.
    ("2024-02-06", "Elm bought", "EUR", [("Elm Export", "1000.00", "50", "Buy"), ("Elm Export", "8.00", "0", "Fee"), ("Euro bank", "-1008.00")]),
    ("2024-07-08", "Elm dividend", "EUR", [("Euro bank", "42.00"), ("Euro dividends", "-42.00"), ("Elm Export", "0.00", "0", "Dividend")]),
    ("2025-01-07", "Elm sold", "EUR", [("Euro bank", "640.00"), ("Euro fees", "10.00"), ("Elm Export", "-650.00", "-20", "Sell"), ("Elm Export", "246.80", "0", "Gain"), ("Euro gains", "-246.80")]),
    # Sold before it was bought, without any fees, and with a sale that goes past nothing.
    ("2024-04-09", "Oak sold short", "USD", [("Bank", "1000.00"), ("Oak Street", "-1000.00", "-20", "Sell")]),
    ("2024-06-11", "Oak dividend owed", "USD", [("Dividends", "12.00"), ("Bank", "-12.00"), ("Oak Street", "0.00", "0", "Dividend")]),
    ("2024-08-13", "Oak sold short", "USD", [("Bank", "620.00"), ("Oak Street", "-620.00", "-10", "Sell")]),
    ("2025-02-11", "Oak bought back", "USD", [("Oak Street", "450.00", "10", "Buy"), ("Bank", "-450.00"), ("Oak Street", "90.00", "0", "Gain"), ("Gains", "-90.00")]),
    ("2025-06-10", "Oak bought back", "USD", [("Oak Street", "1100.00", "20", "Buy"), ("Bank", "-1100.00"), ("Oak Street", "-20.00", "0", "Gain"), ("Gains", "20.00")]),
    # Sold before it was bought, with fees.
    ("2024-04-08", "Nutmeg sold short", "USD", [("Bank", "995.00"), ("Fees", "5.00"), ("Nutmeg", "-1000.00", "-20", "Sell")]),
    ("2024-06-10", "Nutmeg dividend owed", "USD", [("Dividends", "12.00"), ("Bank", "-12.00"), ("Nutmeg", "0.00", "0", "Dividend")]),
    ("2024-08-12", "Nutmeg sold short", "USD", [("Bank", "594.00"), ("Fees", "6.00"), ("Nutmeg", "-600.00", "-10", "Sell")]),
    ("2025-02-10", "Nutmeg bought back", "USD", [("Nutmeg", "450.00", "10", "Buy"), ("Fees", "3.00"), ("Bank", "-453.00"), ("Nutmeg", "83.33", "0", "Gain"), ("Gains", "-83.33")]),
    ("2025-06-09", "Nutmeg bought back", "USD", [("Nutmeg", "1100.00", "20", "Buy"), ("Bank", "-1100.00"), ("Nutmeg", "-33.33", "0", "Gain"), ("Gains", "33.33")]),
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
        if len(more) > 1:
            side.SetAction(more[1])
    entry.CommitEdit()

prices = book.get_price_db()
for code, currency, day, value in [("EUR", "USD", "2024-01-03", "1.10"), ("EUR", "USD", "2024-06-28", "1.07"), ("EUR", "USD", "2025-01-06", "1.04")]:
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
