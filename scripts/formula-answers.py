#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash work out many formulas of scheduled transactions, and enter those of Fixtures/books/formula-desktop.gnucash,
and writes down what comes out.

    /opt/gnucash/run-gnucash/gnucash-python "$PWD/scripts/formula-answers.py" > Fixtures/answers/formulas.json

The app must say the same. Needs GnuCash 5.16 (see newer-gnucash.sh). The library is only called, as the program calls it. None of its code is read.
"""
import ctypes as C
import json
import os
import pathlib
import random
import re
import shutil
import tempfile
import uuid

# The library talks on its own, so it gets the other way out.
out = os.fdopen(os.dup(1), "w")
os.dup2(2, 1)
import gnucash  # noqa: E402, it loads the library

random.seed(20270107)
ROOT = pathlib.Path(__file__).resolve().parent.parent
expressions, glib = C.CDLL("libgnc-expressions.so", mode=C.RTLD_GLOBAL), C.CDLL("libglib-2.0.so.0")
engine, guile = C.CDLL("libgnc-engine.so"), C.CDLL("libguile-3.0.so.1")
guile.scm_init_guile()
guile.scm_c_eval_string(b"(use-modules (gnucash app-utils))")
expressions.gnc_exp_parser_init()
ANY = C.c_void_p


class Number(C.Structure):
    _fields_ = [("num", C.c_int64), ("denom", C.c_int64)]


class Day(C.Structure):
    _fields_ = [("count", C.c_uint32), ("parts", C.c_uint32)]


class Plan(C.Structure):
    _fields_ = [("plan", ANY), ("names", ANY), ("parsed", C.c_int), ("next", Day), ("instances", ANY)]


class Instance(C.Structure):
    _fields_ = [("parent", ANY), ("state", ANY), ("original", C.c_int), ("now", C.c_int), ("day", Day), ("values", ANY)]


class Letter(C.Structure):
    _fields_ = [("name", C.c_char_p), ("value", Number), ("asked", C.c_int)]


def of(library, name, result, *arguments):
    found = getattr(library, name)
    found.restype, found.argtypes = result, arguments
    return found


parse = of(expressions, "gnc_exp_parser_parse_separate_vars", C.c_int, C.c_char_p, C.POINTER(Number), C.POINTER(C.c_char_p), ANY)
table, insert = of(glib, "g_hash_table_new", ANY, ANY, ANY), of(glib, "g_hash_table_insert", C.c_int, ANY, ANY, ANY)
keys = of(glib, "g_hash_table_get_keys", ANY, ANY)
clear, set_day = of(glib, "g_date_clear", None, C.POINTER(Day), C.c_uint), of(glib, "g_date_set_dmy", None, C.POINTER(Day), C.c_int, C.c_int, C.c_int)
parts = [of(glib, f"g_date_get_{one}", C.c_int, C.POINTER(Day)) for one in ("year", "month", "day")]


def items(chain):
    while chain:
        pair = C.cast(chain, C.POINTER(ANY))
        yield pair[0]
        chain = pair[1]


def text_of(day):
    return "{:04}-{:02}-{:02}".format(*(one(C.byref(day)) for one in parts))


def work_out(text, letters):
    known, kept = table(C.cast(glib.g_str_hash, ANY), C.cast(glib.g_str_equal, ANY)), []
    for name, (num, denom) in letters.items():
        kept += [C.create_string_buffer(name.encode()), Number(num, denom)]
        insert(known, C.addressof(kept[-2]), C.addressof(kept[-1]))
    result, rest = Number(0, 1), C.c_char_p()
    isRight = parse(text.encode(), C.byref(result), C.byref(rest), known)
    # With something left over it says yes and nothing.
    return [result.num, result.denom] if isRight and rest.value is None and result.denom != 0 else None


LETTERS = {"i": (7, 1), "a": (5, 2), "b": (-3, 1), "rate": (1, 200), "bill": (8025, 100), "hours_2": (31, 4)}


def number():
    return random.choice(["0", "1", "2", "3", "10", "12", "0.5", "1.25", "100", "19.99", "1,200", ".75", "7.125", "360"])


def formula(depth=0):
    kind = random.random()
    if depth > 2 or kind < 0.25:
        return number()
    if kind < 0.45:
        return random.choice(list(LETTERS))
    if kind < 0.8:
        gap = random.choice(["", " "])
        return formula(depth + 1) + gap + random.choice("+-*/") + gap + formula(depth + 1)
    if kind < 0.9:
        return "(" + formula(depth + 1) + ")"
    if kind < 0.95:
        return random.choice("+-") + formula(depth + 1)
    share, times = random.choice(["0.06/12", "rate", "0.01", "1.5 / 100"]), random.choice(["12", "360", "i + 5"])
    owed, left, kind = random.choice(["1200", "250000", "a * 100"]), random.choice(["0", "0", "50"]), random.choice(["0", "0", "1"])
    name = random.choice(["pmt", "ipmt", "ppmt"])
    which = "" if name == "pmt" else random.choice(["1", "i", "12"]) + ":"
    return f"{name}({share} : {which}{times} : {owed} : {left} : {kind})"


ODD = [
    "", " ", "1+", "*3", "()", "(1", "1)", "5 5", "2a", "a b", "2^3", "12.5%", "$5", "'a'", "1..2", "1.2.3", "1e3", "a.b", "3(4)", "--5", "3*-2", "2*(-3)", "x=5",
    "5=x", "a=3+4", "1/0", "1/(2-2)", "unknown", "pmt(0.01:12:1000)", "pmt(0:12:1200:0:0)", "pmt (0.01:12:1000:0:0)", "foo(1)", "100:3", "ä", "+5", "-(2+3)",
    "pmt(-0.01:12:1000:0:0)", "pmt(0.01:0:1000:0:0)", "pmt(0.01:12.5:1000:0:0)", "ipmt(0.01:0:12:1000:0:0)", "ipmt(0.01:13:12:1000:0:0)", "pmt(0.01:12:1000:0:2)",
    "2*pmt(0.01:12:1000:0:0)+1", "1 + 2 ", " 3", "1,234,567.89", "_a", "A", "a+A",
    "(10)", "((10))", "( 1,200 )", "(-10)", "(+10)", "(10+0)", "2*(3)", "5-(2)", "(2.5)+1", "(.5)", "-(3)", "(a)", "2*(3", "1+(2", "19.99+((3)",
    "ipmt(0.01:14:12:1000:0:0)", "ppmt(0.01:100:12:1000:50:1)", "ipmt(0.01:1.5:12:1000:0:0)", "ipmt(0.01:2:1:1000:0:0)"]
texts = list(dict.fromkeys(ODD + [formula() for _ in range(1700)]))
formulas = []
for text in texts:
    formulas.append({"text": text, "is": work_out(text, LETTERS)})

# The plans. Every letter that is asked for gets the same value each time.
names = {uuid.uuid5(uuid.NAMESPACE_URL, "saldima formula plan " + one).hex: one
         for one in re.findall(r'^    \("([^"]+)", \[\(', (ROOT / "scripts/make-formula-fixture.py").read_text(), re.M)}
VALUES = {"bill": (8025, 100), "hours": (15, 2), "extra": (3, 1), "a": (12, 1), "b": (20, 1), "e": (80, 1), "x": (9, 1)}
folder = tempfile.TemporaryDirectory()
copy = pathlib.Path(folder.name) / "book.gnucash"
shutil.copy(ROOT / "Fixtures/books/formula-desktop.gnucash", copy)
session = of(engine, "gnc_get_current_session", ANY)()
of(engine, "qof_session_begin", None, ANY, C.c_char_p, C.c_int)(session, f"xml://{copy}".encode(), int(gnucash.SessionOpenMode.SESSION_READ_ONLY))
of(engine, "qof_session_load", None, ANY, ANY)(session, None)
book = of(engine, "qof_session_get_book", ANY, ANY)(session)
last = Day()
clear(C.byref(last), 1)
set_day(C.byref(last), 30, 4, 2026)
model = of(expressions, "gnc_sx_get_instances", ANY, C.POINTER(Day), C.c_int)(C.byref(last), 0)
guid = of(engine, "qof_instance_get_guid", ANY, ANY)
letters = of(expressions, "gnc_sx_instance_get_variables", ANY, ANY)
give = of(expressions, "gnc_sx_instance_model_set_variable", None, ANY, ANY, ANY, C.POINTER(Number))
asked = []
for one in items(of(expressions, "gnc_sx_instance_model_get_sx_instances_list", ANY, ANY)(model)):
    plan = C.cast(one, C.POINTER(Plan)).contents
    name = names[C.string_at(guid(plan.plan), 16).hex()]
    for each in items(plan.instances):
        instance, asks, count = C.cast(each, C.POINTER(Instance)).contents, [], None
        for letter in items(letters(each)):
            it = C.cast(letter, C.POINTER(Letter)).contents
            if not it.asked:
                count = it.value.num
                continue
            asks.append(it.name.decode())
            if asks[-1] in VALUES:
                give(model, each, letter, C.byref(Number(*VALUES[asks[-1]])))
        asked.append({"plan": name, "day": text_of(instance.day), "count": count, "asks": sorted(asks), "isPostponed": instance.now == 1})
made, trouble = ANY(), ANY()
of(expressions, "gnc_sx_instance_model_effect_change", None, ANY, C.c_int, ANY, ANY)(model, 0, C.byref(made), C.byref(trouble))
find, sides, side = of(engine, "xaccTransLookup", ANY, ANY, ANY), of(engine, "xaccTransCountSplits", C.c_int, ANY), of(engine, "xaccTransGetSplit", ANY, ANY, C.c_int)
says, value = of(engine, "xaccTransGetDescription", C.c_char_p, ANY), of(engine, "xaccSplitGetValue", Number, ANY)
account, called = of(engine, "xaccSplitGetAccount", ANY, ANY), of(engine, "xaccAccountGetName", C.c_char_p, ANY)
posted = of(engine, "xaccTransGetDatePostedGDate", Day, ANY)
entered = []
for one in items(made.value):
    entry = find(one, book)
    rows = [side(entry, index) for index in range(sides(entry))]
    entered.append({
        "plan": says(entry).decode(), "day": text_of(posted(entry)),
        "sides": sorted([called(account(row)).decode(), value(row).num, value(row).denom] for row in rows)})
json.dump({"letters": LETTERS, "formulas": formulas, "values": VALUES, "asked": asked, "entered": entered}, out, ensure_ascii=False, separators=(",", ":"))
print(file=out, flush=True)
# The library ends badly after this.
os._exit(0)
