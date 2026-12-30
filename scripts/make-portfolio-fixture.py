#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/portfolio-desktop.gnucash: a book in dollars with shares that were bought, sold, split, merged and
paid dividends, each in its own way. Everything in it is invented. Run it with TZ=America/Chicago and Ubuntu's gnucash and
python3-gnucash."""
import datetime
import pathlib

from gnucash import Account, GncCommodity, GncNumeric, GncPrice, Session, SessionOpenMode, Split, Transaction
from gnucash import gnucash_core_c as c

PATH = pathlib.Path("Fixtures/books/portfolio-desktop.gnucash").resolve()
PATH.unlink(missing_ok=True)
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NEW_STORE)
book = session.book
table, root, known = book.get_table(), book.get_root_account(), {}
unit = {code: table.lookup("CURRENCY", code) for code in ("USD", "EUR")}
SHARES = {
    "ALDR": "Alder Mills", "BRCH": "Birch Rail", "CEDR": "Cedar Tools", "DOGW": "Dogwood Bank", "ELMX": "Elm Export", "FIRR": "Fir Resorts",
    "GINK": "Ginkgo Labs", "HAZL": "Hazel Foods", "IRON": "Ironwood", "JUNI": "Juniper Fund",
    "KELP": "Kelp Works", "LARK": "Larkspur", "MAPL": "Maple Trust", "NUTM": "Nutmeg", "OAKS": "Oak Street", "PINE": "Pine Paper", "QUIN": "Quince",
    "RUSH": "Rushes", "SAGE": "Sage Group", "TANS": "Tansy"}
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


# Day, words, currency, sides: account, value in the currency, and how much of its own unit where that is something else.
for day, words, currency, sides in [
    ("2025-01-02", "Start", "USD", [("Bank", "100000.00"), ("Equity", "-100000.00")]),
    ("2025-01-03", "Euros", "USD", [("Euro bank", "22000.00", "20000.00"), ("Bank", "-22000.00")]),
    # Bought three times with fees, and sold in part without saying what the profit was.
    ("2025-02-03", "Alder bought", "USD", [("Alder Mills", "1000.00", "10"), ("Fees", "5.00"), ("Bank", "-1005.00")]),
    ("2025-05-05", "Alder bought", "USD", [("Alder Mills", "1500.00", "10"), ("Fees", "6.00"), ("Bank", "-1506.00")]),
    ("2025-08-04", "Alder bought", "USD", [("Alder Mills", "1300.00", "10"), ("Bank", "-1300.00")]),
    ("2025-10-06", "Alder sold", "USD", [("Bank", "2393.00"), ("Fees", "7.00"), ("Alder Mills", "-2400.00", "-15")]),
    # Sold with its profit in the same transaction, as the manual shows.
    ("2025-02-04", "Birch bought", "USD", [("Birch Rail", "2000.00", "100"), ("Bank", "-2000.00")]),
    ("2025-06-04", "Birch bought", "USD", [("Birch Rail", "3000.00", "100"), ("Fees", "10.00"), ("Bank", "-3010.00")]),
    ("2025-09-04", "Birch sold", "USD", [("Bank", "3490.00"), ("Fees", "10.00"), ("Birch Rail", "-3500.00", "-100"), ("Birch Rail", "1500.00", "0"), ("Gains", "-1500.00")]),
    # The profit in a transaction of its own, and in the end all of it is gone.
    ("2025-03-03", "Cedar bought", "USD", [("Cedar Tools", "800.00", "40"), ("Bank", "-800.00")]),
    ("2025-04-03", "Cedar sold", "USD", [("Bank", "500.00"), ("Cedar Tools", "-500.00", "-20")]),
    ("2025-04-03", "Cedar gain", "USD", [("Cedar Tools", "100.00", "0"), ("Gains", "-100.00")]),
    ("2025-07-03", "Cedar sold", "USD", [("Bank", "290.00"), ("Fees", "10.00"), ("Cedar Tools", "-300.00", "-20")]),
    # Dividends in cash, with a side of nothing for the shares, and one that bought more of them. Then one becomes three.
    ("2025-02-05", "Dogwood bought", "USD", [("Dogwood Bank", "1200.00", "30"), ("Bank", "-1200.00")]),
    ("2025-04-07", "Dogwood dividend", "USD", [("Bank", "36.00"), ("Dividends", "-36.00"), ("Dogwood Bank", "0.00", "0")]),
    ("2025-07-07", "Dogwood dividend", "USD", [("Dogwood Bank", "39.00", "0.9750"), ("Dividends", "-39.00")]),
    ("2025-08-07", "Dogwood split", "USD", [("Dogwood Bank", "0.00", "61.9500")]),
    ("2025-11-07", "Dogwood sold", "USD", [("Bank", "650.00"), ("Dogwood Bank", "-650.00", "-40")]),
    # In euros.
    ("2025-02-06", "Elm bought", "EUR", [("Elm Export", "1000.00", "50"), ("Euro fees", "8.00"), ("Euro bank", "-1008.00")]),
    ("2025-06-06", "Elm bought", "EUR", [("Elm Export", "1250.00", "50"), ("Euro bank", "-1250.00")]),
    ("2025-07-08", "Elm dividend", "EUR", [("Euro bank", "42.00"), ("Euro dividends", "-42.00"), ("Elm Export", "0.00", "0")]),
    ("2025-10-07", "Elm sold", "EUR", [("Euro bank", "890.00"), ("Euro fees", "10.00"), ("Elm Export", "-900.00", "-30")]),
    # Some of the money comes back, and the shares are merged.
    ("2025-02-07", "Fir bought", "USD", [("Fir Resorts", "1800.00", "60"), ("Bank", "-1800.00")]),
    ("2025-05-07", "Fir gives money back", "USD", [("Bank", "150.00"), ("Fir Resorts", "-150.00", "0")]),
    ("2025-09-08", "Fir merged", "USD", [("Fir Resorts", "0.00", "-40")]),
    # Nothing but transactions tells its price.
    ("2025-03-10", "Ginkgo bought", "USD", [("Ginkgo Labs", "500.00", "25"), ("Bank", "-500.00")]),
    ("2025-09-10", "Ginkgo bought", "USD", [("Ginkgo Labs", "660.00", "30"), ("Fees", "3.50"), ("Bank", "-663.50")]),
    # Hazel gives its owners shares of Ironwood.
    ("2025-02-10", "Hazel bought", "USD", [("Hazel Foods", "2000.00", "80"), ("Bank", "-2000.00")]),
    ("2025-08-11", "Ironwood from Hazel", "USD", [("Hazel Foods", "-400.00", "0"), ("Ironwood", "400.00", "20")]),
    ("2025-10-13", "Ironwood sold", "USD", [("Bank", "260.00"), ("Ironwood", "-260.00", "-10")]),
    # Bought with odd parts, a dividend with tax held back, and sold at a loss.
    ("2025-01-15", "Juniper bought", "USD", [("Juniper Fund", "250.00", "17.3611"), ("Bank", "-250.00")]),
    ("2025-02-14", "Juniper bought", "USD", [("Juniper Fund", "250.00", "16.8919"), ("Bank", "-250.00")]),
    ("2025-03-14", "Juniper bought", "USD", [("Juniper Fund", "250.00", "18.1159"), ("Bank", "-250.00")]),
    ("2025-06-13", "Juniper dividend", "USD", [("Bank", "17.00"), ("Fees", "3.00"), ("Dividends", "-20.00"), ("Juniper Fund", "0.00", "0")]),
    ("2025-12-12", "Juniper sold", "USD", [("Bank", "300.00"), ("Juniper Fund", "-300.00", "-25")]),
    # Money back and a merger while there are two lots.
    ("2025-02-11", "Kelp bought", "USD", [("Kelp Works", "100.00", "10"), ("Bank", "-100.00")]),
    ("2025-03-11", "Kelp bought", "USD", [("Kelp Works", "300.00", "10"), ("Bank", "-300.00")]),
    ("2025-05-12", "Kelp gives money back", "USD", [("Bank", "40.00"), ("Kelp Works", "-40.00", "0")]),
    ("2025-10-14", "Kelp sold", "USD", [("Bank", "125.00"), ("Kelp Works", "-125.00", "-5")]),
    ("2025-02-12", "Larkspur bought", "USD", [("Larkspur", "100.00", "10"), ("Bank", "-100.00")]),
    ("2025-03-12", "Larkspur bought", "USD", [("Larkspur", "300.00", "10"), ("Bank", "-300.00")]),
    ("2025-06-12", "Larkspur merged", "USD", [("Larkspur", "0.00", "-10")]),
    ("2025-10-15", "Larkspur sold", "USD", [("Bank", "240.00"), ("Larkspur", "-240.00", "-6")]),
    # A dividend and some money together.
    ("2025-02-13", "Maple bought", "USD", [("Maple Trust", "1000.00", "40"), ("Bank", "-1000.00")]),
    ("2025-06-16", "Maple dividend and more", "USD", [("Maple Trust", "50.00", "2"), ("Dividends", "-39.00"), ("Fees", "1.00"), ("Bank", "-12.00")]),
    # Sold before it was bought.
    ("2025-04-14", "Nutmeg sold short", "USD", [("Bank", "498.00"), ("Fees", "2.00"), ("Nutmeg", "-500.00", "-10")]),
    ("2025-07-14", "Nutmeg bought back", "USD", [("Nutmeg", "240.00", "6"), ("Bank", "-240.00")]),
    # All sold, and bought again.
    ("2025-02-17", "Oak bought", "USD", [("Oak Street", "600.00", "20"), ("Bank", "-600.00")]),
    ("2025-04-17", "Oak sold", "USD", [("Bank", "700.00"), ("Oak Street", "-700.00", "-20")]),
    ("2025-08-18", "Oak bought", "USD", [("Oak Street", "330.00", "10"), ("Fees", "3.00"), ("Bank", "-333.00")]),
    # Two at once, with one fee.
    ("2025-02-18", "Pine and Quince", "USD", [("Pine Paper", "100.00", "10"), ("Quince", "300.00", "10"), ("Fees", "4.00"), ("Bank", "-404.00")]),
    ("2025-09-18", "Pine for Quince", "USD", [("Quince", "60.00", "2"), ("Pine Paper", "-60.00", "-5")]),
    # A gift, and a sale at a loss.
    ("2025-01-20", "Rushes from before", "USD", [("Rushes", "450.00", "30"), ("Equity", "-450.00")]),
    ("2025-10-20", "Rushes sold", "USD", [("Bank", "95.00"), ("Fees", "5.00"), ("Rushes", "-100.00", "-10"), ("Rushes", "-50.00", "0"), ("Gains", "50.00")]),
    ("2025-02-20", "Sage bought", "USD", [("Sage Group", "200.00", "3"), ("Bank", "-200.00")]),
    ("2025-03-20", "Sage bought", "USD", [("Sage Group", "100.00", "1.7"), ("Fees", "0.99"), ("Bank", "-100.99")]),
    ("2025-04-21", "Sage sold", "USD", [("Bank", "70.00"), ("Sage Group", "-70.00", "-1")]),
    ("2025-05-21", "Sage sold", "USD", [("Bank", "71.00"), ("Sage Group", "-71.00", "-1.1111")]),
    ("2025-06-23", "Sage bought", "USD", [("Sage Group", "77.77", "1.2345"), ("Bank", "-77.77")]),
    ("2025-12-22", "Sage sold", "USD", [("Bank", "199.50"), ("Fees", "0.50"), ("Sage Group", "-200.00", "-3")]),
    # A dividend and a fee that were written without naming the shares belong to nobody.
    ("2025-02-21", "Tansy bought", "USD", [("Tansy", "500.00", "25"), ("Bank", "-500.00")]),
    ("2025-05-22", "Tansy dividend", "USD", [("Bank", "12.00"), ("Dividends", "-12.00")]),
    ("2025-06-24", "Tansy costs", "USD", [("Fees", "9.00"), ("Bank", "-9.00"), ("Tansy", "0.00", "0")]),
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
for code, currency, day, value in [
    ("EUR", "USD", "2025-01-03", "1.10"), ("EUR", "USD", "2025-07-01", "1.17"), ("EUR", "USD", "2025-12-30", "1.175"),
    ("ALDR", "USD", "2025-06-30", "140.00"), ("ALDR", "USD", "2025-12-31", "171.25"), ("BRCH", "USD", "2025-06-30", "31.00"), ("BRCH", "USD", "2025-12-31", "36.40"),
    ("CEDR", "USD", "2025-06-30", "16.00"), ("DOGW", "USD", "2025-06-30", "41.00"), ("DOGW", "USD", "2025-12-31", "15.90"),
    ("ELMX", "EUR", "2025-06-30", "24.00"), ("ELMX", "EUR", "2025-12-31", "31.50"), ("FIRR", "USD", "2025-06-30", "27.00"), ("FIRR", "USD", "2025-12-31", "88.00"),
    ("HAZL", "USD", "2025-12-31", "22.00"), ("IRON", "USD", "2025-12-31", "27.50"), ("JUNI", "USD", "2025-06-30", "13.10"), ("JUNI", "USD", "2025-12-31", "12.345"),
    ("KELP", "USD", "2025-12-31", "26.00"), ("LARK", "USD", "2025-12-31", "45.00"), ("MAPL", "USD", "2025-12-31", "26.10"), ("NUTM", "USD", "2025-12-31", "42.00"),
    ("OAKS", "USD", "2025-12-31", "35.00"), ("PINE", "USD", "2025-12-31", "13.00"), ("QUIN", "USD", "2025-12-31", "31.00"), ("RUSH", "USD", "2025-12-31", "9.50"),
    ("SAGE", "USD", "2025-12-31", "68.00"), ("TANS", "USD", "2025-12-31", "20.00")]:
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
