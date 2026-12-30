#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets the GnuCash program post made-up invoices and bills with sales tax and discounts,
and writes down what it put into which account.

    tax-answers.py > Fixtures/answers/taxes.json
    tax-answers.py JPY > Fixtures/answers/taxes-yen.json
    tax-answers.py KWD > Fixtures/answers/taxes-dinar.json

The amounts are in the smallest coin: cents, whole yen, thousandths of a dinar.

The app must come to the same. Needs Ubuntu's gnucash and python3-gnucash.
"""
import datetime
import json
import random
import sys

import gnucash
from gnucash import Account, GncNumeric, gnucash_core_c as program
from gnucash.gnucash_business import Bill, Customer, Entry, Invoice, TaxTable, TaxTableEntry, Vendor

random.seed(20261228)
book = gnucash.Session().book
usd = book.get_table().lookup("CURRENCY", sys.argv[1] if len(sys.argv) > 1 else "USD")
COINS = usd.get_fraction()


def cents(value):
    top, bottom = (value.num(), value.denom()) if callable(value.num) else (value.num, value.denom)
    assert bottom > 0 and COINS % bottom == 0, (top, bottom)
    return top * (COINS // bottom)


def account(name, kind):
    new = Account(book)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(usd)
    book.get_root_account().append_child(new)
    return new


accounts = {
    "R": account("R", gnucash.ACCT_TYPE_RECEIVABLE), "P": account("P", gnucash.ACCT_TYPE_PAYABLE),
    "I1": account("I1", gnucash.ACCT_TYPE_INCOME), "I2": account("I2", gnucash.ACCT_TYPE_INCOME),
    "E1": account("E1", gnucash.ACCT_TYPE_EXPENSE), "E2": account("E2", gnucash.ACCT_TYPE_EXPENSE),
    "T1": account("T1", gnucash.ACCT_TYPE_LIABILITY), "T2": account("T2", gnucash.ACCT_TYPE_LIABILITY),
}
# Percent or not, how much of it in hundredths or thousandths, and into which account.
kinds = {
    "none": [], "one": [(True, 8250, "T1")], "two": [(True, 5000, "T1"), (True, 9975, "T2")], "same": [(True, 6250, "T1"), (True, 1000, "T1")],
    "fixed": [(False, 1500, "T1")], "both": [(True, 19000, "T1"), (False, 330, "T2")],
}
tables = {}
for name, entries in kinds.items():
    if entries:
        made = [TaxTableEntry(accounts[into], percent, GncNumeric(amount, 1000)) for percent, amount, into in entries]
        tables[name] = TaxTable(book, name, made[0])
        for one in made[1:]:
            tables[name].AddEntry(one)

customer, vendor = Customer(book, "1", usd, "C"), Vendor(book, "1", usd, "V")
day = datetime.datetime(2026, 5, 1, 10, 59)
cases = []
for number in range(420):
    is_bill, is_credit = number % 3 == 0, number % 7 == 0
    document = (Bill if is_bill else Invoice)(book, str(number), usd, vendor if is_bill else customer, day)
    document.SetIsCreditNote(is_credit)
    lines = []
    for index in range(random.choice([1, 1, 2, 3, 6])):
        quantity = random.choice([1, 1, 2, 3, 7]) * 1000 if random.random() < 0.6 else random.randrange(1, 9000)
        price = random.randrange(1, 60000) if random.random() < 0.8 else -random.randrange(1, 6000)
        places = random.choice([100, 100, 1000])
        line = {
            "quantity": f"{quantity}/1000", "price": f"{price}/{places}", "account": random.choice(["E1", "E2"] if is_bill else ["I1", "I2"]),
            "tax": random.choice(list(kinds)), "included": random.random() < 0.35,
        }
        entry = Entry(book, document, day)
        entry.SetDateEntered(day + datetime.timedelta(seconds=index))
        entry.SetDocQuantity(GncNumeric(quantity, 1000), is_credit)
        side = "Bill" if is_bill else "Inv"
        getattr(entry, f"Set{side}Account")(accounts[line["account"]])
        getattr(entry, f"Set{side}Price")(GncNumeric(price, places))
        getattr(entry, f"Set{side}Taxable")(line["tax"] != "none")
        getattr(entry, f"Set{side}TaxIncluded")(line["included"])
        if line["tax"] != "none":
            getattr(entry, f"Set{side}TaxTable")(tables[line["tax"]])
        if not is_bill and random.random() < 0.6:
            line["discount"] = random.choice([10000, 2000, 33333, 7500, 100000])
            line["isPercent"] = random.random() < 0.6
            line["how"] = random.choice(["PRETAX", "SAMETIME", "POSTTAX"])
            entry.SetInvDiscount(GncNumeric(line["discount"], 1000))
            entry.SetInvDiscountType(program.GNC_AMT_TYPE_PERCENT if line["isPercent"] else program.GNC_AMT_TYPE_VALUE)
            entry.SetInvDiscountHow(getattr(program, "GNC_DISC_" + line["how"]))

        line["net"] = cents(entry.GetDocValue(True, not is_bill, is_credit))
        lines.append(line)
    case = {"bill": is_bill, "credit": is_credit, "total": cents(document.GetTotal()), "lines": lines}
    transaction = document.PostToAccount(accounts["P" if is_bill else "R"], day, day, "", True, False)
    case["posted"] = sorted([split.GetAccount().GetName(), cents(split.GetValue())] for split in transaction.GetSplitList())
    cases.append(case)
print(json.dumps({"tables": kinds, "cases": cases}, separators=(",", ":")).replace('{"bill"', '\n{"bill"'))
