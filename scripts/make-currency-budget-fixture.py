#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/currency-budget-desktop.gnucash: the book of make-currency-fixture.py with a budget, made by GnuCash
itself. Its Python interface has no words for budgets, so its library is called directly. Everything in it is invented.
Run it with TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash."""
import ctypes
import shutil

from gnucash import Session, SessionOpenMode

PATH = "Fixtures/books/currency-budget-desktop.gnucash"
shutil.copy("Fixtures/books/currency-desktop.gnucash", PATH)
engine, glib = ctypes.CDLL("libgnc-engine.so"), ctypes.CDLL("libglib-2.0.so.0")
glib.g_date_new_dmy.restype = ctypes.c_void_p
engine.gnc_budget_new.restype = engine.gnc_budget_get_recurrence.restype = ctypes.c_void_p
WEEK, MONTH = 2, 3


class Numeric(ctypes.Structure):
    _fields_ = [("num", ctypes.c_int64), ("denom", ctypes.c_int64)]


engine.gnc_budget_set_account_period_value.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint, Numeric]
engine.gnc_budget_set_account_period_note.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_uint, ctypes.c_char_p]
session = Session("xml://" + PATH, SessionOpenMode.SESSION_NORMAL_OPEN)
book, known = session.book, {}


def walk(account):
    for one in account.get_children():
        known[one.GetName()] = ctypes.c_void_p(int(one.instance.this if hasattr(one.instance, "this") else one.instance))
        walk(one)


walk(book.get_root_account())
place = ctypes.c_void_p(int(book.instance.this if hasattr(book.instance, "this") else book.instance))


def budget(name, about, periods, every, kind, first, amounts, notes):
    """`amounts` has the periods of each account in cents, None for one that is not set."""
    new = ctypes.c_void_p(engine.gnc_budget_new(place))
    engine.gnc_budget_begin_edit(new)
    engine.gnc_budget_set_name(new, name.encode())
    engine.gnc_budget_set_description(new, about.encode())
    engine.gnc_budget_set_num_periods(new, periods)
    year, month, day = (int(part) for part in first.split("-"))
    start = ctypes.c_void_p(glib.g_date_new_dmy(day, month, year))
    engine.recurrenceSet(ctypes.c_void_p(engine.gnc_budget_get_recurrence(new)), every, kind, start, 0)
    for account, cents in amounts.items():
        for period, amount in enumerate(cents):
            if amount is not None:
                engine.gnc_budget_set_account_period_value(new, known[account], period, Numeric(amount, 100))
    for (account, period), text in notes.items():
        engine.gnc_budget_set_account_period_note(new, known[account], period, text.encode())
    engine.gnc_budget_commit_edit(new)


budget("Year 2026", "In several currencies", 4, 3, MONTH, "2026-01-01", {
    "Paris": [40000, 5000, 5000, 5000], "Food": [10000, 10000, 10000, 10000], "Fees": [1000] * 4, "Salary": [-400000, None, None, None], "Euro sales": [None, -90000, -90000, None],
    "Bank": [100000] * 4, "Euro bank": [200000, 50000, -50000, 0], "Euro card": [-30000, 30000, None, -5000], "Expenses": [None, 1000, None, None]}, {})
# What GnuCash does when a window opens a book: it marks that the amounts have the signs of the accounts.
engine.gnc_maybe_scrub_all_budget_signs(place)
session.save()
session.end()
