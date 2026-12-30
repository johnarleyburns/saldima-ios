#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/answers/repair.json: what "Check & Repair All" of the newest GnuCash makes of Fixtures/books/broken-desktop.gnucash,
and of the same book when two entries that it mended are changed again. It works like scripts/close-answers.py."""
import gzip
import json
import os
import pathlib
import subprocess
import time
import xml.etree.ElementTree as xml

ROOT = pathlib.Path(__file__).resolve().parent.parent
BOOK = pathlib.Path("/tmp/broken-book.gnucash")
SCREEN = {**os.environ, "DISPLAY": ":7"}
# Of an entry that has 4000.00 in Imbalance already, and of one that would not need it any more.
AGAIN = [(">400000/100<", ">390000/100<"), (">1134/100<", ">1234/100<")]


def ns(kind, name):
    return "{http://www.gnucash.org/XML/%s}%s" % (kind, name)


def text():
    data = BOOK.read_bytes()
    return (gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data).decode()


def entries():
    book = xml.fromstring(text()).find(ns("gnc", "book"))
    names = {one.findtext(ns("act", "id")): one.findtext(ns("act", "name")) for one in book.findall(ns("gnc", "account"))}
    return {one.findtext(ns("trn", "description")): sorted(
        [names[side.findtext(ns("split", "account"))], side.findtext(ns("split", "value")), side.findtext(ns("split", "quantity"))] for side in one.iter(ns("trn", "split")))
        for one in book.findall(ns("gnc", "transaction"))}


def click(x, y, wait):
    subprocess.run(["xdotool", "mousemove", str(x), str(y), "click", "1"], env=SCREEN, check=True)
    time.sleep(wait)


BOOK.write_bytes((ROOT / "Fixtures/books/broken-desktop.gnucash").read_bytes())
screen = subprocess.Popen(["Xvfb", ":7", "-screen", "0", "1400x1000x24"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
pathlib.Path("/tmp/guihome").mkdir(exist_ok=True)
answers = []
try:
    time.sleep(2)
    for changes in ([], AGAIN):
        if changes:
            changed = text()
            for old, new in changes:
                changed = changed.replace(old, new)
            BOOK.write_text(changed)
        program = subprocess.Popen(
            ["chroot", "/tmp/sid", "/usr/bin/env", "HOME=/tmp/guihome", "XDG_RUNTIME_DIR=/tmp/guihome", "DISPLAY=:7", "TZ=UTC", "GSETTINGS_BACKEND=memory", "LANG=C.UTF-8",
             "PATH=/usr/bin:/bin", "/usr/bin/gnucash", str(BOOK)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(15)
        for step in [(842, 623, 1), (159, 12, 1.5), (246, 315, 1.5), (502, 366, 4), (41, 56, 4)]:
            click(*step)
        program.terminate()
        program.wait()
        for name in BOOK.parent.glob(BOOK.name + ".*"):
            name.unlink()
        answers.append({"changes": changes, "entries": entries()})
finally:
    screen.terminate()
(ROOT / "Fixtures/answers/repair.json").write_text(json.dumps(answers, indent=1, ensure_ascii=False) + "\n")
