#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Asks the GnuCash program when invoices are due, and writes down its answers.

    due-days.py > Fixtures/answers/due-days.json

The app's own calculation must give the same. Needs Ubuntu's gnucash and python3-gnucash.
"""
import datetime
import json
import random

import gnucash
from gnucash import gnucash_core_c as program

random.seed(20261227)
session = gnucash.Session()
book = session.book.instance
cases = []
for number in range(400):
    proximo = number % 4 != 0
    posted = datetime.date(random.choice([2024, 2025, 2026, 2100]), 1, 1) + datetime.timedelta(random.randrange(365))
    term = program.gncBillTermCreate(book)
    due = random.randint(1, 31) if proximo else random.choice([0, 1, 10, 30, 45, 60, 90, 365])
    cutoff = random.randint(-12, 31) if proximo else 0
    program.gncBillTermSetType(term, program.GNC_TERM_TYPE_PROXIMO if proximo else program.GNC_TERM_TYPE_DAYS)
    program.gncBillTermSetDueDays(term, due)
    program.gncBillTermSetCutoff(term, cutoff)
    answer = program.gncBillTermComputeDueDate(term, datetime.datetime(posted.year, posted.month, posted.day, 10, 59))
    cases.append({"posted": str(posted), "kind": "proximo" if proximo else "days", "due": due, "cutoff": cutoff, "answer": str(answer)[:10]})
print("[\n" + ",\n".join(json.dumps(one) for one in cases) + "\n]")
