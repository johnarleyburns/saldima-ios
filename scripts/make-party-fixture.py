#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/party-desktop.gnucash with GnuCash itself, for the reports about customers, vendors, employees and
jobs: invoices of two years, with tax and without, paid at once, in parts, late, too much, before there was an invoice, or
never; credit notes, bills, vouchers, and a customer without anything. Everything in it is invented. Run it with
TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash."""
import datetime
import os

from gnucash import Account, GncNumeric, Session, SessionOpenMode
from gnucash import gnucash_core_c as c
from gnucash.gnucash_business import *

PATH = os.path.abspath("Fixtures/books/party-desktop.gnucash")
if os.path.exists(PATH):
    os.remove(PATH)
session = Session("xml://" + PATH, SessionOpenMode.SESSION_NEW_STORE)
book = session.book
usd, root = book.get_table().lookup("CURRENCY", "USD"), book.get_root_account()


def account(name, kind):
    new = Account(book)
    root.append_child(new)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(usd)
    return new


def day(text):
    return datetime.datetime(*(int(part) for part in text.split("-")))


def cents(number):
    return GncNumeric(number, 100)


owed, owing = account("Receivable", c.ACCT_TYPE_RECEIVABLE), account("Payable", c.ACCT_TYPE_PAYABLE)
bank, till = account("Bank", c.ACCT_TYPE_BANK), account("Till", c.ACCT_TYPE_CASH)
sales, advice = account("Sales", c.ACCT_TYPE_INCOME), account("Advice", c.ACCT_TYPE_INCOME)
paper, travel = account("Paper", c.ACCT_TYPE_EXPENSE), account("Travel", c.ACCT_TYPE_EXPENSE)
tax = account("Sales tax", c.ACCT_TYPE_LIABILITY)
rate = TaxTable(book, "Tax", TaxTableEntry(tax, True, GncNumeric(825, 100)))


def named(owner, name):
    address = owner.GetAddr()
    address.SetName(name)
    address.SetAddr1("1 Hill Rd")
    return owner


ann = named(Customer(book, "C1", usd, "Ann's Shop"), "Ann Example")
bob = named(Customer(book, "C2", usd, "Bob & Sons"), "Bob Example")
cleo = named(Customer(book, "C3", usd, "Cleo"), "Cleo Example")
nobody = named(Customer(book, "C4", usd, "Nothing Yet"), "Dan Example")
gone = named(Customer(book, "C5", usd, "Gone"), "Eve Example")
gone.SetActive(False)
house, trip = named(Vendor(book, "V1", usd, "Paper House"), "Paul Example"), named(Vendor(book, "V2", usd, "Trips"), "Tina Example")
flo = Employee(book, "E1", usd, "flo")
flo.GetAddr().SetName("Flo Example")
roof, wall = Job(book, "J1", ann, "New roof"), Job(book, "J2", ann, "Wall")
supply = Job(book, "J3", house, "Yearly supply")


def document(number, owner, on, due, lines, credit=False, kind=Invoice, memo=""):
    """A line is words, hundredths of a piece, cents, an account and whether it is taxed. Without a due day it is a draft."""
    new = kind(book, number, usd, owner, day(on))
    if credit:
        new.SetIsCreditNote(True)
    for words, count, price, where, is_taxed in lines:
        line = Entry(book, new, day(on))
        line.SetDescription(words)
        line.SetQuantity(cents(-count if credit else count))
        if kind is Invoice:
            line.SetInvAccount(where)
            line.SetInvPrice(cents(price))
            line.SetInvTaxable(is_taxed)
            if is_taxed:
                line.SetInvTaxTable(rate)
                line.SetInvTaxIncluded(False)
        else:
            line.SetBillAccount(where)
            line.SetBillPrice(cents(price))
            line.SetBillTaxable(is_taxed)
            if is_taxed:
                line.SetBillTaxTable(rate)
                line.SetBillTaxIncluded(False)
    if due:
        new.PostToAccount(owed if kind is Invoice else owing, day(on), day(due), memo, True, False)
    return new


def pay(what, amount, on, memo="", number="", out_of=bank):
    what.ApplyPayment(None, out_of, cents(amount), GncNumeric(1), day(on), memo, number)


# Ann: two years, jobs, paid in parts, a credit note.
a1 = document("1001", ann, "2025-10-05", "2025-11-04", [("Boxes", 200, 10000, sales, True)])
pay(a1, 21650, "2025-11-20", "All of it", "51")
a2 = document("1002", ann, "2025-12-20", "2026-01-19", [("Advice", 150, 20000, advice, False)], memo="Before the year")
pay(a2, 10000, "2026-01-10", "First part")
pay(a2, 20000, "2026-02-15", "The rest", "52")
a3 = document("1003", roof, "2026-03-01", "2026-03-31", [("Tiles", 1000, 1250, sales, True), ("Work", 300, 5000, advice, False)])
pay(a3, 5000, "2026-04-02", "On account", "", till)
document("1004", wall, "2026-05-10", "2026-05-10", [("Bricks", 100, 8000, sales, False)])
document("CN1", ann, "2026-05-20", "2026-05-20", [("Two boxes back", 100, 2500, sales, True)], credit=True)
document("1005", ann, "2026-08-01", "2026-08-31", [("Draft of August", 100, 100, sales, False)])
document("1006", ann, "2026-11-30", "2026-12-30", [("Advice again", 50, 20000, advice, False), ("Free sample", 100, 0, sales, False)])
# Bob: paid too much, and before there was an invoice.
b1 = document("1101", bob, "2026-02-01", "2026-03-03", [("Boxes", 100, 10000, sales, False)])
pay(b1, 15000, "2026-02-20", "Too much")
b2 = document("1102", bob, "2026-06-01", "2026-07-01", [("Boxes", 300, 10000, sales, True)])
pay(b2, 32475, "2026-06-01", "The same day", "53")
document("1103", bob, "2027-02-01", "2027-03-03", [("Next year", 100, 7000, sales, False)])
# Cleo: never pays, and a draft.
document("1201", cleo, "2025-06-01", "2025-07-01", [("Old", 100, 3000, sales, False)])
document("1202", cleo, "2026-07-15", "2026-08-14", [("New", 100, 4000, sales, False)])
document("1203", cleo, "2026-09-01", None, [("Not sent", 100, 9900, sales, False)])
g1 = document("1301", gone, "2026-01-15", "2026-02-14", [("Last", 100, 6000, sales, False)])
pay(g1, 6000, "2026-01-31")
# Dora: a credit note that was set against an invoice. No money moved.
dora = named(Customer(book, "C6", usd, "Dora"), "Dora Example")
d1 = document("1401", dora, "2026-03-10", "2026-04-09", [("Boxes", 100, 9000, sales, False)])
d2 = document("CN2", dora, "2026-04-15", "2026-04-15", [("One back", 100, 4000, sales, False)], credit=True)
c.gncInvoiceAutoApplyPayments(d1.get_instance())
# Vendors: bills, a job, a credit note.
v1 = document("B1", house, "2025-12-01", "2025-12-31", [("Paper", 1000, 1200, paper, False)], kind=Bill)
pay(v1, -12000, "2026-01-05", "Paid", "61")
v2 = document("B2", supply, "2026-04-01", "2026-05-01", [("More paper", 200, 1250, paper, True)], kind=Bill)
pay(v2, -1000, "2026-04-20", "A part")
document("BC1", house, "2026-04-25", "2026-04-25", [("Wet paper back", 100, 500, paper, False)], credit=True, kind=Bill)
document("B3", trip, "2026-10-01", "2026-10-31", [("A trip", 100, 45000, travel, False)], kind=Bill)
# Flo's vouchers.
e1 = document("X1", flo, "2026-03-03", "2026-03-03", [("Train", 200, 1900, travel, False), ("Pens", 300, 150, paper, False)], kind=ExpenseVoucher if "ExpenseVoucher" in globals() else Bill)
pay(e1, -4250, "2026-03-31", "Given back")
document("X2", flo, "2026-12-01", "2026-12-15", [("Bus", 100, 300, travel, False)], kind=ExpenseVoucher if "ExpenseVoucher" in globals() else Bill)
session.save()
session.end()
