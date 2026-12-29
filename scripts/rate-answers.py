#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/answers/rates.json: which exchange rate GnuCash 5.16 finds in random lists of prices, straight, the other way
around, or by way of a third currency. Its library is asked through its own Python interface."""
import datetime
import json
import random

from gnucash import GncCommodity, GncNumeric, GncPrice, Session
from gnucash import gnucash_core_c as c

random.seed(20261229)
session = Session()
UNITS = ["USD", "EUR", "JPY", "GBP", "ACME"]


def moment(day, hour=12):
    return datetime.datetime(*(int(part) for part in day.split("-")), hour)


def day():
    return f"2026-{random.randint(1, 6):02d}-{random.randint(1, 28):02d}"


def said(number):
    return f"{number.num()}/{number.denom()}" if number.denom() > 0 else "?"


books = []
for index in range(60):
    book = session.book if index == 0 else Session().book
    table, prices = book.get_table(), book.get_price_db()
    unit = {code: table.lookup("CURRENCY", code) for code in UNITS[:4]}
    unit["ACME"] = table.insert(GncCommodity(book, "Acme", "INVENTED", "ACME", "", 10000))
    known, listed = set(), []
    for _ in range(random.choice([1, 2, 3, 5, 8, 14])):
        what = random.choice(UNITS)
        currency = random.choice([code for code in UNITS[:4] if code != what])
        on = day()
        if (what, currency, on) in known or (currency, what, on) in known:
            continue
        known.add((what, currency, on))
        value = GncNumeric(random.randint(1, 30000), random.choice([1, 10, 100, 1000, 10000]))
        price = GncPrice(book)
        price.begin_edit()
        price.set_commodity(unit[what])
        price.set_currency(unit[currency])
        price.set_time64(moment(on))
        price.set_source(c.PRICE_SOURCE_USER_PRICE)
        price.set_typestr("last")
        price.set_value(value)
        price.commit_edit()
        prices.add_price(price)
        listed.append([what, currency, on, said(value)])
    answers = []
    # Asked at the end of the day, as the reports do.
    for _ in range(16):
        what, currency, on = random.choice(UNITS), random.choice(UNITS[:4]), day()
        if what != currency:
            answers.append([what, currency, on] + [said(found) for found in [
                prices.get_nearest_price(unit[what], unit[currency], moment(on, 23)), prices.get_nearest_before_price(unit[what], unit[currency], moment(on, 23)),
                prices.get_latest_price(unit[what], unit[currency])]])
    books.append({"prices": listed, "answers": answers})
print("[\n" + ",\n".join(json.dumps(book, separators=(",", ":")) for book in books) + "\n]")
