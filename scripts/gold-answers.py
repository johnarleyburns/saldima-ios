#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Works out the right answers for the Gronewald books, for the tests to compare with.

It shares no code with the app: it reads the raw XML and adds whole cents. Run it
again only when a book in Fixtures/books changes, never to make a test pass.

    python3 scripts/gold-answers.py
"""
import gzip
import json
import xml.etree.ElementTree as ET
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BOOKS = ["gronewald-gl-2023-01", "gronewald-gl-2023-07", "gronewald-gl-2024-12", "gronewald-gl-full"]
NS = {
    "gnc": "http://www.gnucash.org/XML/gnc", "act": "http://www.gnucash.org/XML/act",
    "trn": "http://www.gnucash.org/XML/trn", "split": "http://www.gnucash.org/XML/split",
    "ts": "http://www.gnucash.org/XML/ts",
}
ASSETS = {"ASSET", "BANK", "CASH", "RECEIVABLE"}
LIABILITIES = {"LIABILITY", "CREDIT", "PAYABLE"}
PAGE = 50


def tag(prefix, name):
    return f"{{{NS[prefix]}}}{name}"


def text(node, path):
    found = node.find(path, NS)
    return (found.text or "").strip() if found is not None else ""


def fingerprint(lines):
    """64-bit FNV-1a, which is short enough to write again in the test."""
    value = 0xCBF29CE484222325
    for line in lines:
        for byte in line.encode():
            value = ((value ^ byte) * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return f"{value:016x}"


def answers(name):
    accounts, transactions = {}, []
    with gzip.open(ROOT / f"Fixtures/books/{name}.gnucash") as file:
        for _, node in ET.iterparse(file):
            if node.tag == tag("gnc", "account"):
                accounts[text(node, "act:id")] = (text(node, "act:name"), text(node, "act:type"))
                node.clear()
            elif node.tag == tag("gnc", "transaction"):
                splits = []
                for split in node.iterfind("trn:splits/trn:split", NS):
                    number, unit = text(split, "split:value").split("/")
                    assert unit == "100" and text(split, "split:quantity") == f"{number}/{unit}"
                    splits.append((
                        text(split, "split:id"), text(split, "split:account"), int(number),
                        text(split, "split:reconciled-state"), text(split, "split:memo")))
                assert sum(s[2] for s in splits) == 0
                transactions.append((
                    text(node, "trn:id"), text(node, "trn:date-posted/ts:date")[:10], text(node, "trn:description"),
                    splits))
                node.clear()

    balance, count, months = defaultdict(int), defaultdict(int), defaultdict(lambda: defaultdict(int))
    entries, years = defaultdict(list), defaultdict(lambda: {"income": 0, "expenses": 0})
    for guid, date, description, splits in transactions:
        for split, account, cents, _, _ in splits:
            balance[account] += cents
            count[account] += 1
            months[account][date[:7]] += cents
            entries[account].append((f"{date}.{guid}.{split}", cents))
            kind = accounts[account][1]
            if kind == "INCOME":
                years[date[:4]]["income"] -= cents
            elif kind == "EXPENSE":
                years[date[:4]]["expenses"] += cents

    def page(account):
        """The newest entries: which split, and the balance after it."""
        running, rows = balance[account], []
        for key, cents in sorted(entries[account], reverse=True)[:PAGE]:
            rows.append([key.split(".")[2], cents, running])
            running -= cents
        return rows

    lines = (
        f"{guid}|{date}|{description}|"
        + "".join(f"{s},{a},{c}/100,{state},{memo};" for s, a, c, state, memo in splits) + "\n"
        for guid, date, description, splits in sorted(transactions))
    used = sorted(count)
    return {
        "transactions": len(transactions),
        "splits": sum(count.values()),
        "fingerprint": fingerprint(lines),
        "assets": sum(balance[a] for a in used if accounts[a][1] in ASSETS),
        "liabilities": -sum(balance[a] for a in used if accounts[a][1] in LIABILITIES),
        "years": dict(sorted(years.items())),
        "wageTax": sum("wage tax" in t[2].lower() for t in transactions),
        "accounts": {
            a: {
                "name": accounts[a][0], "balance": balance[a], "splits": count[a],
                "months": dict(sorted(months[a].items())), "page": page(a),
            } for a in used
        },
    }


if __name__ == "__main__":
    for name in BOOKS:
        found = answers(name)
        (ROOT / f"Fixtures/gold/{name}.json").write_text(json.dumps(found, separators=(",", ":"), ensure_ascii=False) + "\n")
        print(name, found["transactions"], found["splits"], found["fingerprint"], found["years"])
