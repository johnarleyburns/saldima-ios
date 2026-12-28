#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/tax-desktop.gnucash: a small book of an invented person whose accounts are marked for the American
tax return. Run it with TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash. GnuCash itself makes the book; the
name and kind of who files, for which its Python interface has no call, are put in the way the program stores them, and it
reads and saves the book once more."""
import gzip
import pathlib
import re

from gnucash import Account, GncNumeric, Session, SessionOpenMode, Split, Transaction
from gnucash import gnucash_core_c as c

PATH = pathlib.Path("Fixtures/books/tax-desktop.gnucash").resolve()
PATH.unlink(missing_ok=True)
BANK, CARD, INCOME, EXPENSE = c.ACCT_TYPE_BANK, c.ACCT_TYPE_CREDIT, c.ACCT_TYPE_INCOME, c.ACCT_TYPE_EXPENSE
# Name, kind, parent, code of the tax line, which copy of the form, whose name is the payer's, marked as tax related.
ACCOUNTS = [
    ("Assets", c.ACCT_TYPE_ASSET, None), ("Bank", BANK, "Assets"), ("Savings", BANK, "Assets"), ("Retirement", c.ACCT_TYPE_ASSET, "Assets", "N262"),
    ("Card", CARD, None), ("Loan", c.ACCT_TYPE_LIABILITY, None), ("Equity", c.ACCT_TYPE_EQUITY, None),
    ("Income", INCOME, None), ("Shop", INCOME, "Income", "N293"), ("Lessons", INCOME, "Income", "N293", 2), ("Tips", INCOME, "Income", "N293"),
    ("Salary", INCOME, "Income", "N460"), ("Interest", INCOME, "Income"), ("First Bank", INCOME, "Interest", "N287", 1, "current"),
    ("Second Bank", INCOME, "Interest", "N287", 1, "current"), ("Dividends", INCOME, "Income", "N286", 1, "parent"), ("Gifts", INCOME, "Income"),
    ("Third Bank", INCOME, "Interest"), ("Checking there", INCOME, "Third Bank", "N287", 1, "parent"), ("Savings there", INCOME, "Third Bank", "N287", 1, "parent"),
    ("A bond", INCOME, "Interest", "N287"), ("Wrong side", INCOME, "Income", "N304"),
    ("Prizes", INCOME, "Income", "N257"), ("Marked only", INCOME, "Income", None), ("Gains", INCOME, "Income", "N323"),
    ("Expenses", EXPENSE, None), ("Ads", EXPENSE, "Expenses", "N304"), ("Magazines", EXPENSE, "Ads", "N304"), ("Rent", EXPENSE, "Expenses", "N300"),
    ("Bank fees", EXPENSE, "Expenses", "N302", 1, "current"), ("Software", EXPENSE, "Expenses", "N302", 1, "current"), ("Lesson room", EXPENSE, "Expenses", "N300", 2),
    ("Donations", EXPENSE, "Expenses", "N280"), ("Property tax", EXPENSE, "Expenses", "N276"), ("Withheld", EXPENSE, "Expenses", "N461"),
    ("Quarterly", EXPENSE, "Expenses", "N521"), ("State quarterly", EXPENSE, "Expenses", "N522"), ("Texas", EXPENSE, "State quarterly", "N522", 1, "current"),
    ("Unused", EXPENSE, "Expenses", "N301"), ("Food", EXPENSE, "Expenses"), ("Not on a form", EXPENSE, "Expenses", "N000"), ("Switched off", EXPENSE, "Expenses", "N298", 1, None, False),
]
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NEW_STORE)
book = session.book
usd, root, known = book.get_table().lookup("CURRENCY", "USD"), book.get_root_account(), {}
for name, kind, parent, *tax in ACCOUNTS:
    new = Account(book)
    (known[parent] if parent else root).append_child(new)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(usd)
    known[name] = new
    if tax:
        code, copy, payer, related = (tax + [1, None, True][len(tax) - 1:])[:4]
        new.SetTaxRelated(related)
        if code:
            new.SetTaxUSCode(code)
        if payer:
            new.SetTaxUSPayerNameSource(payer)
        if copy != 1:
            new.SetTaxUSCopyNumber(copy)

# Day, words, number, notes, sides (account, cents, memo, action).
ENTRIES = [
    ("2025-11-20", "Shop, last year", "", "", [("Bank", 50000), ("Shop", -50000)]),
    ("2025-12-31", "Interest, last year", "", "", [("Savings", 300), ("First Bank", -300)]),
    ("2026-01-10", "Shop sales", "101", "", [("Bank", 120000), ("Shop", -120000, "January")]),
    ("2026-01-15", "IRS 2025", "102", "Fourth of last year", [("Quarterly", 40000), ("Bank", -40000)]),
    ("2026-01-31", "Pay", "", "", [("Bank", 210000), ("Withheld", 45000, "Federal"), ("Food", 5000, "Canteen"), ("Salary", -260000)]),
    ("2026-02-03", "Lesson", "", "", [("Bank", 8000), ("Lessons", -8000)]),
    ("2026-02-14", "Ad in the paper", "103", "Half page", [("Ads", 25000, "Spring", "Buy"), ("Bank", -25000)]),
    ("2026-03-01", "Rent", "", "", [("Rent", 90000), ("Bank", -90000)]),
    ("2026-03-31", "Interest", "", "", [("Savings", 1234), ("First Bank", -1234)]),
    ("2026-04-02", "Returned goods", "", "", [("Shop", 4500), ("Bank", -4500)]),
    ("2026-04-15", "IRS first quarter", "104", "", [("Quarterly", 50000), ("Bank", -50000)]),
    ("2026-04-20", "State first quarter", "105", "", [("Texas", 12000), ("Bank", -12000)]),
    ("2026-05-05", "Magazine", "", "", [("Magazines", 9900), ("Card", -9900)]),
    ("2026-05-20", "Shop and tip", "", "", [("Bank", 30500), ("Shop", -30000), ("Tips", -500)]),
    ("2026-06-15", "IRS second quarter", "", "", [("Quarterly", 50000), ("Bank", -50000)]),
    ("2026-06-30", "Interest", "", "", [("Savings", 877), ("Second Bank", -877)]),
    ("2026-07-07", "Red Cross", "", "", [("Donations", 15000), ("Card", -15000)]),
    ("2026-07-30", "Fees", "", "", [("Bank fees", 1200), ("Software", 6000), ("Bank", -7200)]),
    ("2026-08-08", "Dividend", "", "", [("Bank", 4321), ("Dividends", -4321)]),
    ("2026-08-10", "Interest there", "", "", [("Bank", 300), ("Checking there", -100), ("Savings there", -200)]),
    ("2026-08-11", "Coupon", "", "", [("Bank", 400), ("A bond", -400)]),
    ("2026-08-12", "On the wrong side", "", "", [("Bank", 500), ("Wrong side", -500)]),
    ("2026-08-20", "Into retirement", "", "", [("Retirement", 100000), ("Bank", -100000)]),
    ("2026-09-15", "IRS third quarter", "", "", [("Quarterly", 50000), ("Bank", -50000)]),
    ("2026-09-20", "Raffle", "", "", [("Bank", 2500), ("Prizes", -2500)]),
    ("2026-10-01", "County", "", "", [("Property tax", 180000), ("Bank", -180000)]),
    ("2026-10-10", "Room", "", "", [("Lesson room", 3000), ("Bank", -3000)]),
    ("2026-10-11", "A bit off", "", "", [("Not on a form", 700), ("Bank", -700)]),
    ("2026-10-12", "Lawyer", "", "", [("Switched off", 5500), ("Bank", -5500)]),
    ("2026-10-13", "From aunt", "", "", [("Bank", 1000), ("Gifts", -1000)]),
    ("2026-10-14", "Odd", "", "", [("Bank", 1100), ("Marked only", -1100)]),
    ("2026-11-02", "Sold something", "", "", [("Bank", 20000), ("Gains", -20000)]),
    ("2026-12-31", "Year's end", "", "closing", [("Shop", 145500), ("Rent", -90000), ("Equity", -55500)]),
    ("2027-01-05", "State fourth quarter", "", "", [("Texas", 13000), ("Bank", -13000)]),
    ("2027-01-15", "IRS fourth quarter", "106", "", [("Quarterly", 60000), ("Bank", -60000)]),
    ("2027-02-01", "Shop, next year", "", "", [("Bank", 7000), ("Shop", -7000)]),
]
for day, words, number, notes, sides in ENTRIES:
    year, month, date = (int(part) for part in day.split("-"))
    entry = Transaction(book)
    entry.BeginEdit()
    entry.SetCurrency(usd)
    entry.SetDate(date, month, year)
    entry.SetDescription(words)
    entry.SetNum(number)
    if notes == "closing":
        entry.SetIsClosingTxn(True)
    elif notes:
        entry.SetNotes(notes)
    assert sum(side[1] for side in sides) == 0, words
    for name, cents, *more in sides:
        side = Split(book)
        side.SetParent(entry)
        side.SetAccount(known[name])
        side.SetValue(GncNumeric(cents, 100))
        side.SetAmount(GncNumeric(cents, 100))
        if more:
            side.SetMemo(more[0])
        if len(more) > 1:
            side.SetAction(more[1])
    entry.CommitEdit()
session.save()
session.end()


def slot(key, kind, value):
    return f'<slot><slot:key>{key}</slot:key><slot:value type="{kind}">{value}</slot:value></slot>'


text = gzip.decompress(PATH.read_bytes()).decode() if PATH.read_bytes()[:2] == b"\x1f\x8b" else PATH.read_text()
who = slot("tax_US", "frame", slot("name", "string", "Pat Example") + slot("type", "string", "F1040"))
text = re.sub(r'(<book:id type="guid">\w+</book:id>)', lambda found: f"{found[1]}<book:slots>{who}</book:slots>", text, count=1)
assert who in text
PATH.write_text(text)
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NORMAL_OPEN)
session.book.get_root_account().get_descendants()[0].SetNotes("Everything here is invented")
session.save()
session.end()
