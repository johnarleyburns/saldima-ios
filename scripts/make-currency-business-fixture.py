#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/currency-business-desktop.gnucash with GnuCash itself: a book in dollars with a customer and a vendor
who are billed in euros. Invoice E1 and bill B1 are posted and paid in part, from dollars and from euros. E2 and B2 are the
same, but drafts, for the app to do the same with. Everything in it is invented. Run it with TZ=America/Chicago and
Ubuntu's gnucash and python3-gnucash."""
import datetime
import os

from gnucash import Account, GncNumeric, GncPrice, Session, SessionOpenMode
from gnucash import gnucash_core_c as c
from gnucash.gnucash_business import *

PATH = os.path.abspath("Fixtures/books/currency-business-desktop.gnucash")
if os.path.exists(PATH):
    os.remove(PATH)
session = Session("xml://" + PATH, SessionOpenMode.SESSION_NEW_STORE)
book, table = session.book, session.book.get_table()
usd, eur, root = table.lookup("CURRENCY", "USD"), table.lookup("CURRENCY", "EUR"), book.get_root_account()


def account(name, kind, unit):
    new = Account(book)
    root.append_child(new)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(unit)
    return new


def day(month, number):
    return datetime.datetime(2026, month, number)


def price(unit, currency, num, denom):
    new = GncPrice(book)
    new.begin_edit()
    new.set_commodity(unit)
    new.set_currency(currency)
    new.set_time64(day(3, 1))
    new.set_value(GncNumeric(num, denom))
    new.commit_edit()
    return new


bank, wise = account("Bank", c.ACCT_TYPE_BANK, usd), account("Euro bank", c.ACCT_TYPE_BANK, eur)
sales, abroad = account("Sales", c.ACCT_TYPE_INCOME, usd), account("Euro sales", c.ACCT_TYPE_INCOME, eur)
paper, tax = account("Paper", c.ACCT_TYPE_EXPENSE, usd), account("Sales tax", c.ACCT_TYPE_LIABILITY, usd)
owed, owed_eur = account("Receivable", c.ACCT_TYPE_RECEIVABLE, usd), account("Receivable EUR", c.ACCT_TYPE_RECEIVABLE, eur)
owing_eur = account("Payable EUR", c.ACCT_TYPE_PAYABLE, eur)
rate = TaxTable(book, "Tax", TaxTableEntry(tax, True, GncNumeric(10, 1)))
book.get_price_db().add_price(price(eur, usd, 115, 100))
kunde, haus = Customer(book, "C1", eur, "Kunde"), Vendor(book, "V1", eur, "Papierhaus")
kunde.GetAddr().SetName("Kunde")
haus.GetAddr().SetName("Papierhaus")


def line(document, text, count, cents, where, taxed, is_bill=False):
    new = Entry(book, document)
    new.SetDate(day(3, 1).date())
    new.SetDescription(text)
    new.SetQuantity(GncNumeric(count, 1))
    side = "Bill" if is_bill else "Inv"
    getattr(new, f"Set{side}Account")(where)
    getattr(new, f"Set{side}Price")(GncNumeric(cents, 100))
    getattr(new, f"Set{side}Taxable")(taxed)
    if taxed:
        getattr(new, f"Set{side}TaxTable")(rate)


for number in ["E1", "E2"]:
    invoice = Invoice(book, number, eur, kunde)
    invoice.SetDateOpened(day(3, 1))
    line(invoice, "Here", 1, 10000, abroad, False)
    line(invoice, "There", 3, 3333, sales, True)
    if number == "E1":
        # GnuCash wants to know how many euros a dollar is.
        invoice.AddPrice(price(usd, eur, 100, 115))
        invoice.PostToAccount(owed_eur, day(3, 1), day(3, 31), "", True, False)
        invoice.ApplyPayment(None, bank, GncNumeric(10000, 100), GncNumeric(12, 10), day(3, 20), "In dollars", "1")
        invoice.ApplyPayment(None, wise, GncNumeric(5000, 100), GncNumeric(1, 1), day(3, 21), "In euros", "2")
for number in ["B1", "B2"]:
    bill = Bill(book, number, eur, haus)
    bill.SetDateOpened(day(3, 1))
    line(bill, "Reams", 3, 3333, paper, True, True)
    if number == "B1":
        bill.AddPrice(price(usd, eur, 100, 115))
        bill.PostToAccount(owing_eur, day(3, 1), day(3, 31), "", True, False)
        bill.ApplyPayment(None, bank, GncNumeric(-5000, 100), GncNumeric(12, 10), day(3, 20), "In dollars", "3")
session.save()
session.end()
