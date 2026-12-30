#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Lets GnuCash 5.16 draw statements of only some accounts, chosen by chance.

    chosen-answers.py > Fixtures/answers/chosen.json

The program is only run."""
import gzip
import json
import os
import pathlib
import random
import re
import tempfile

from gnucash_reports import ROOT, find_reports, run

os.environ["TZ"] = "UTC"
random.seed(20261230)
MORE = {
    "Accounts/Levels of Subaccounts": ["all", "1", "2"], "Display/Parent account balances": ["recursive-bal", "omit-bal"], "Display/Parent account subtotals": ["t"],
    "Display/Include accounts with zero total balances": [False], "Accounts/Flatten list to depth limit": [True]}


def tree(rows):
    """Depth, words, and the amount."""
    found = []
    for cells in rows:
        amounts = [cell.strip() for cell in cells[1:] if cell.strip()]
        assert len(amounts) <= 1, cells
        found.append([(len(cells[0]) - len(cells[0].lstrip("\u00a0 "))) // 6, cells[0].strip(), amounts[0] if amounts else ""])
    return found


cases = []
with tempfile.TemporaryDirectory() as home:
    home = pathlib.Path(home)
    (home / "gnucash").mkdir()
    find_reports(home)
    for book, count in [("reports", 24), ("currency", 12)]:
        path = ROOT / f"Fixtures/books/{book}-desktop.gnucash"
        raw = path.read_bytes()
        text = (gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw).decode()
        names = [name for name, kind in re.findall(r"<act:name>(.*?)</act:name>.*?<act:type>(.*?)</act:type>", text, re.S) if kind != "ROOT"]
        names = [name for name in names if names.count(name) == 1]
        for index in range(count):
            chosen = random.sample(names, random.randint(1, len(names) - 1))
            days = {"General/Start Date": "2026-01-01", "General/End Date": random.choice(["2026-12-31", "2026-08-31"])}
            for name in ["Balance Sheet", "Account Summary", "Income Statement"]:
                options = {"Commodities/Show Foreign Currencies": False, "Accounts/Accounts": chosen}
                options.update((key, random.choice(values)) for key, values in MORE.items() if random.random() < 0.25)
                if name == "Balance Sheet":
                    options["General/Balance Sheet Date"] = days["General/End Date"]
                elif name == "Account Summary":
                    options.pop("Accounts/Flatten list to depth limit", None)
                    options.update({"General/Date": days["General/End Date"], "Display/Account Code": False})
                else:
                    options.update(days)
                cases.append({"book": book, "report": name, "options": options, "rows": tree(run(home, path, name, options))})
print("[\n" + ",\n".join(json.dumps(case, ensure_ascii=False, separators=(",", ":")) for case in cases) + "\n]")
