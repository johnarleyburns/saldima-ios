#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/trading-*-desktop.gnucash: what "Check & Repair All" of GnuCash 5.16 makes of two books in several currencies once their
option "Use Trading Accounts" is set. It works like scripts/repair-answers.py."""
import gzip
import os
import pathlib
import re
import subprocess
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCREEN = {**os.environ, "DISPLAY": ":7"}
OPTION = """<book:slots>
  <slot>
    <slot:key>options</slot:key>
    <slot:value type="frame">
      <slot>
        <slot:key>Accounts</slot:key>
        <slot:value type="frame">
          <slot>
            <slot:key>Use Trading Accounts</slot:key>
            <slot:value type="string">t</slot:value>
          </slot>
        </slot:value>
      </slot>
    </slot:value>
  </slot>
</book:slots>
"""


def text(path):
    data = path.read_bytes()
    return (gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data).decode()


def click(x, y, wait):
    subprocess.run(["xdotool", "mousemove", str(x), str(y), "click", "1"], env=SCREEN, check=True)
    time.sleep(wait)


screen = subprocess.Popen(["Xvfb", ":7", "-screen", "0", "1400x1000x24"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
pathlib.Path("/tmp/guihome").mkdir(exist_ok=True)
try:
    time.sleep(2)
    for name in ("currency", "assistant"):
        book = pathlib.Path(f"/tmp/trading-{name}.gnucash")
        old = text(ROOT / f"Fixtures/books/{name}-desktop.gnucash")
        # What it writes there itself is about the time of its last save.
        old = re.sub(r"<book:slots>.*?</book:slots>\n", "", old, count=1, flags=re.S)
        book.write_text(old.replace("</book:id>\n", "</book:id>\n" + OPTION, 1))
        program = subprocess.Popen(
            ["chroot", "/tmp/sid", "/usr/bin/env", "HOME=/tmp/guihome", "XDG_RUNTIME_DIR=/tmp/guihome", "DISPLAY=:7", "TZ=UTC", "GSETTINGS_BACKEND=memory", "LANG=C.UTF-8",
             "PATH=/usr/bin:/bin", "/usr/bin/gnucash", str(book)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(15)
        for step in [(842, 623, 1), (159, 12, 1.5), (246, 315, 1.5), (502, 366, 6), (41, 56, 5)]:
            click(*step)
        subprocess.run(["import", "-window", "root", f"/tmp/trading-{name}.png"], env=SCREEN)
        program.terminate()
        program.wait()
        (ROOT / f"Fixtures/books/trading-{name}-desktop.gnucash").write_bytes(gzip.compress(text(book).encode(), mtime=0))
        for extra in book.parent.glob(book.name + ".*"):
            extra.unlink()
finally:
    screen.terminate()
