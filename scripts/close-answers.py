#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/answers/close.json: what "Close Book" of the newest GnuCash writes into Fixtures/books/close-desktop.gnucash.
GnuCash offers that only in its window, so this moves the mouse on a screen that nobody sees. It needs Xvfb, xdotool, and GnuCash
unpacked in /tmp/sid (scripts/newer-gnucash.sh)."""
import gzip
import json
import os
import pathlib
import shutil
import subprocess
import time
import xml.etree.ElementTree as xml

ROOT = pathlib.Path(__file__).resolve().parent.parent
BOOK = pathlib.Path("/tmp/closing-book.gnucash")
SCREEN = {**os.environ, "DISPLAY": ":7"}
# Each goes on where the one before ended: the day, where income and expenses go, and the words.
STEPS = [
    ("2025-03-15", "Equity:Earned in euros", "Equity:Spent", "Only dollars, into euros"),
    ("2025-12-31", "Equity:Earned", "Equity:Spent", "Year closed"),
    ("2026-01-31", "Equity:Earned", "Equity:Earned", "Only dollars, into dollars"),
    ("2026-02-28", "Equity:Earned", "Equity:Spent", "Two currencies again"),
]


def ns(kind, name):
    return "{http://www.gnucash.org/XML/%s}%s" % (kind, name)


def read():
    data = BOOK.read_bytes()
    book = xml.fromstring(gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data).find(ns("gnc", "book"))
    accounts = {one.findtext(ns("act", "id")): one for one in book.findall(ns("gnc", "account"))}

    def path(guid):
        one = accounts[guid]
        return "" if one.findtext(ns("act", "type")) == "ROOT" else (path(one.findtext(ns("act", "parent"))) + ":" + one.findtext(ns("act", "name"))).lstrip(":")

    entries = {}
    for one in book.findall(ns("gnc", "transaction")):
        marks = {slot.findtext(ns("slot", "key")): slot.findtext(ns("slot", "value")) for slot in one.iter("slot")}
        entries[one.findtext(ns("trn", "id"))] = {
            "day": one.find(ns("trn", "date-posted")).findtext(ns("ts", "date"))[:10], "words": one.findtext(ns("trn", "description")) or "",
            "currency": one.find(ns("trn", "currency")).findtext(ns("cmdty", "id")), "closing": marks.get("book_closing"),
            "sides": sorted([path(side.findtext(ns("split", "account"))), side.findtext(ns("split", "value")), side.findtext(ns("split", "quantity"))] for side in one.iter(ns("trn", "split")))}
    return {guid: [path(guid), one.findtext(ns("act", "type")), one.findtext(ns("act", "description")) or "", one.find(ns("act", "commodity")).findtext(ns("cmdty", "id"))]
            for guid, one in accounts.items() if one.findtext(ns("act", "type")) != "ROOT"}, entries


def click(x, y, wait=1.0):
    subprocess.run(["xdotool", "mousemove", str(x), str(y), "click", "1"], env=SCREEN, check=True)
    time.sleep(wait)


def write(x, y, text):
    click(x, y, 0.3)
    subprocess.run(["xdotool", "key", "ctrl+a"], env=SCREEN, check=True)
    subprocess.run(["xdotool", "type", text], env=SCREEN, check=True)
    time.sleep(0.7)
    subprocess.run(["xdotool", "key", "Tab"], env=SCREEN, check=True)


shutil.copy(ROOT / "Fixtures/books/close-desktop.gnucash", BOOK)
screen = subprocess.Popen(["Xvfb", ":7", "-screen", "0", "1400x1000x24"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
pathlib.Path("/tmp/guihome").mkdir(exist_ok=True)
answers = []
try:
    time.sleep(2)
    for day, income, expense, words in STEPS:
        accounts, entries = read()
        program = subprocess.Popen(
            ["chroot", "/tmp/sid", "/usr/bin/env", "HOME=/tmp/guihome", "XDG_RUNTIME_DIR=/tmp/guihome", "DISPLAY=:7", "TZ=UTC", "GSETTINGS_BACKEND=memory", "LANG=C.UTF-8",
             "PATH=/usr/bin:/bin", "/usr/bin/gnucash", str(BOOK)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(15)
        click(842, 623)  # The tip of the day.
        click(356, 12)
        click(405, 137, 2)
        write(430, 227, f"{day[5:7]}/{day[8:]}/{day[2:4]}")
        write(370, 264, income)
        write(370, 301, expense)
        write(440, 338, words)
        click(543, 372, 2)
        click(41, 56, 3)
        program.terminate()
        program.wait()
        now, after = read()
        for name in BOOK.parent.glob(BOOK.name + ".*"):
            name.unlink()
        answers.append({
            "day": day, "income": income, "expense": expense, "words": words, "accounts": sorted(one for guid, one in now.items() if guid not in accounts),
            "entries": sorted((one for guid, one in after.items() if guid not in entries), key=lambda one: (one["currency"], one["sides"]))})
        assert answers[-1]["entries"], day
finally:
    screen.terminate()
(ROOT / "Fixtures/answers/close.json").write_text(json.dumps(answers, indent=1, ensure_ascii=False) + "\n")
