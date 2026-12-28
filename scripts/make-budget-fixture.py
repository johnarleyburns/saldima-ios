#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/budget-desktop.gnucash: the book of make-report-fixture.py with three budgets, made by GnuCash
itself. Its Python interface has no words for budgets, so its library is called directly. Everything in it is invented.
Run it with TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash."""
import ctypes
import shutil

from gnucash import Session, SessionOpenMode

PATH = "Fixtures/books/budget-desktop.gnucash"
shutil.copy("Fixtures/books/reports-desktop.gnucash", PATH)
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


budget("Year 2026", "Month by month", 12, 1, MONTH, "2026-01-01", {
    "Rent": [85000] * 12, "Gas": [4000, 4000, None, 4000, 4550, 0, 4000, None, None, 4000, 4000, 4000], "Auto": [None, None, 10000, None, None, None, None, 3000, None, 0],
    "Sales": [-90000, -90000, -95000, -90000, -90000, -90000, -90000, -90000, -90000, -90000, -90000, -120000], "Online": [None, None, None, -5000, -5000, -5000, -5000, -100000],
    "Interest": [-100] * 6, "Bank": [10000] * 12, "Savings": [None, 2000, 2000, None, 2000], "Cash": [0, 0, 5000, -5000], "Loan": [None, -200000, 5000, 5000, 5000, 5000, 5000],
    "Card": [1000, None, 1000, None, 20000], "Drawings": [None, None, None, None, 25000], "Opening": [None, None, None, None, None, None, None, -8000]},
    {("Rent", 0): "Same as last year", ("Gas", 4): "A long drive", ("Sales", 11): "Holidays & gifts"})
# A year of quarters that begins in the middle of one, and has amounts for accounts that others are in.
budget("Quarters", "", 4, 3, MONTH, "2026-02-15", {
    "Expenses": [300000, None, 250000, 250000], "Rent": [255000, 255000, 255000, 255000], "Income": [-300000, -300000, None, -280000], "Current": [None, 50000]}, {})
budget("Two weeks", "Nearly empty", 6, 2, WEEK, "2026-07-27", {"Gas": [1234, None, 777]}, {("Gas", 1): "Nothing"})
# What GnuCash does when a window opens a book: it marks that the amounts have the signs of the accounts.
engine.gnc_maybe_scrub_all_budget_signs(place)
session.save()
session.end()
