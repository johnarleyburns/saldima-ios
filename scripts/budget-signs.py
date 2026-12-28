#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Asks GnuCash what it makes of budgets from before 3.8, whose amounts may have other signs, and writes down its answers.

    budget-signs.py > Fixtures/answers/budget-signs.json

Its library is called directly, as its Python interface has no words for budgets. None of its code is read. Run it with
TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash.
"""
import ctypes
import json
import pathlib
import random
import shutil
import tempfile

from gnucash import Session, SessionOpenMode

random.seed(20270104)
engine = ctypes.CDLL("libgnc-engine.so")
engine.gnc_budget_new.restype = ctypes.c_void_p


class Numeric(ctypes.Structure):
    _fields_ = [("num", ctypes.c_int64), ("denom", ctypes.c_int64)]


engine.gnc_budget_set_account_period_value.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint, Numeric]
engine.gnc_budget_get_account_period_value.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint]
engine.gnc_budget_get_account_period_value.restype = Numeric
NAMES = ["Rent", "Gas", "Auto", "Expenses", "Sales", "Online", "Income", "Interest", "Bank", "Cash", "Current", "Card", "Loan", "Liabilities", "Opening", "Drawings"]


def pointer(one):
    return ctypes.c_void_p(int(getattr(one.instance, "this", one.instance)))


def ask(budget, folder):
    path = folder / "book.gnucash"
    shutil.copy("Fixtures/books/reports-desktop.gnucash", path)
    session = Session(f"xml://{path}", SessionOpenMode.SESSION_NORMAL_OPEN)
    known = {}

    def walk(account):
        for one in account.get_children():
            known[one.GetName()] = pointer(one)
            walk(one)

    walk(session.book.get_root_account())
    new = ctypes.c_void_p(engine.gnc_budget_new(pointer(session.book)))
    engine.gnc_budget_begin_edit(new)
    engine.gnc_budget_set_num_periods(new, 3)
    for name, amounts in budget.items():
        for period, cents in enumerate(amounts):
            engine.gnc_budget_set_account_period_value(new, known[name], period, Numeric(cents, 100))
    engine.gnc_budget_commit_edit(new)
    engine.gnc_maybe_scrub_all_budget_signs(pointer(session.book))
    after = {name: [engine.gnc_budget_get_account_period_value(new, known[name], period).num for period in range(len(amounts))] for name, amounts in budget.items()}
    session.end()
    return after


cases = []
with tempfile.TemporaryDirectory() as folder:
    for _ in range(250):
        before = {name: [random.choice([-300, -100, -50, 0, 20, 100, 250]) for _ in range(random.randint(1, 3))] for name in random.sample(NAMES, random.randint(1, 6))}
        cases.append({"before": before, "after": ask(before, pathlib.Path(folder))})
print("[\n" + ",\n".join(json.dumps(case, separators=(",", ":")) for case in cases) + "\n]")
