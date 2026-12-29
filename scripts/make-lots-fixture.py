#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/lots-desktop.gnucash: a book in dollars with shares in lots, as the lot viewer of GnuCash
makes them. Everything in it is invented. Run it with TZ=America/Chicago and Ubuntu's gnucash and
python3-gnucash."""
import datetime
import pathlib

from gnucash import Account, GncCommodity, GncLot, GncNumeric, GncPrice, Session, SessionOpenMode, Split, Transaction
from gnucash import gnucash_core_c as c

PATH = pathlib.Path("Fixtures/books/lots-desktop.gnucash").resolve()
PATH.unlink(missing_ok=True)
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NEW_STORE)
book = session.book
table, root, known = book.get_table(), book.get_root_account(), {}
unit = {code: table.lookup("CURRENCY", code) for code in ("USD", "EUR")}
SHARES = {"ALDR": "Alder Mills", "BRCH": "Birch Rail", "CEDR": "Cedar Tools", "ELMX": "Elm Export", "HAZL": "Hazel Foods"}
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


LOTS = {}
# Day, words, currency, sides: account, value in the currency, how much of its own unit where that is something else, and its lot.
for day, words, currency, sides in [
    ("2023-01-02", "Start", "USD", [("Bank", "100000.00"), ("Equity", "-100000.00")]),
    ("2023-01-03", "Euros", "USD", [("Euro bank", "11000.00", "10000.00"), ("Bank", "-11000.00")]),
    # Two purchases, and a sale that takes all of the first and some of the second. One is held for more than a year.
    ("2023-02-01", "Alder bought", "USD", [("Alder Mills", "1000.00", "10", "Alder 1"), ("Fees", "5.00"), ("Bank", "-1005.00")]),
    ("2024-11-01", "Alder bought", "USD", [("Alder Mills", "1500.00", "10", "Alder 2"), ("Bank", "-1500.00")]),
    ("2025-03-03", "Alder sold", "USD", [("Bank", "2400.00"), ("Alder Mills", "-1600.00", "-10", "Alder 1"), ("Alder Mills", "-800.00", "-5", "Alder 2")]),
    ("2025-03-03", "Realized gain", "USD", [("Alder Mills", "600.00", "0", "Alder 1"), ("Gains", "-600.00")]),
    ("2025-03-03", "Realized gain", "USD", [("Alder Mills", "50.00", "0", "Alder 2"), ("Gains", "-50.00")]),
    # Sold in two parts, without saying what the profit was, and one purchase that is in no lot.
    ("2024-01-10", "Birch bought", "USD", [("Birch Rail", "2000.00", "100", "Birch 1"), ("Bank", "-2000.00")]),
    ("2024-06-10", "Birch sold", "USD", [("Bank", "900.00"), ("Birch Rail", "-900.00", "-40", "Birch 1")]),
    ("2025-02-10", "Birch sold", "USD", [("Bank", "750.00"), ("Birch Rail", "-750.00", "-30", "Birch 1")]),
    ("2025-05-12", "Birch bought", "USD", [("Birch Rail", "520.00", "20"), ("Bank", "-520.00")]),
    # Two purchases in one lot, and more sold than there was.
    ("2024-03-04", "Cedar bought", "USD", [("Cedar Tools", "400.00", "20", "Cedar 1"), ("Bank", "-400.00")]),
    ("2024-09-04", "Cedar bought", "USD", [("Cedar Tools", "600.00", "20", "Cedar 1"), ("Bank", "-600.00")]),
    ("2025-04-04", "Cedar sold", "USD", [("Bank", "500.00"), ("Cedar Tools", "-500.00", "-20", "Cedar 1")]),
    ("2024-02-05", "Elm bought", "EUR", [("Elm Export", "1000.00", "50", "Elm 1"), ("Euro bank", "-1000.00")]),
    ("2025-04-07", "Elm sold", "EUR", [("Euro bank", "620.00"), ("Elm Export", "-620.00", "-20", "Elm 1")]),
    ("2025-01-15", "Hazel bought", "USD", [("Hazel Foods", "300.00", "15", "Hazel 1"), ("Bank", "-300.00")]),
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
            if more[1] not in LOTS:
                LOTS[more[1]] = GncLot(book)
                LOTS[more[1]].set_title(more[1])
                known[name].InsertLot(LOTS[more[1]])
            LOTS[more[1]].add_split(side)
    entry.CommitEdit()

prices = book.get_price_db()
for code, currency, day, value in [
    ("EUR", "USD", "2023-01-03", "1.10"), ("EUR", "USD", "2025-06-30", "1.17"), ("ALDR", "USD", "2025-06-30", "170.00"), ("BRCH", "USD", "2025-06-30", "27.00"),
    ("CEDR", "USD", "2025-06-30", "24.00"), ("ELMX", "EUR", "2025-06-30", "33.00"), ("HAZL", "USD", "2025-06-30", "18.00"), ("ALDR", "USD", "2024-12-31", "155.00"),
    ("BRCH", "USD", "2024-12-31", "24.00"), ("CEDR", "USD", "2024-12-31", "28.00"), ("ELMX", "EUR", "2024-12-31", "29.00")]:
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
