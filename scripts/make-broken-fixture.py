#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/broken-desktop.gnucash: close-desktop.gnucash with one fault each in several entries, as a file that was
edited by hand or by another program may have. Everything in it is invented."""
import gzip
import pathlib
import re

BOOKS = pathlib.Path(__file__).resolve().parent.parent / "Fixtures/books"
data = (BOOKS / "close-desktop.gnucash").read_bytes()
text = (gzip.decompress(data) if data[:2] == b"\x1f\x8b" else data).decode()
guid = {name: one for name, one in re.findall(r"<act:name>(.*?)</act:name>\s*<act:id type=\"guid\">(\w+)</act:id>", text)}


def change(words, account, how):
    """Changes the side of one entry that is in this account."""
    global text
    entry = next(one for one in re.findall(r"<gnc:transaction .*?</gnc:transaction>\n", text, re.S) if f"<trn:description>{words}</trn:description>" in one)
    side = next(one for one in re.findall(r"    <trn:split>.*?</trn:split>\n", entry, re.S) if guid[account] in one)
    new = how(side)
    assert new != side, words
    text = text.replace(entry, entry.replace(side, new))


def money(value, quantity=None):
    def how(side):
        side = re.sub(r"(<split:value>).*?(<)", rf"\g<1>{value}\2", side)
        return re.sub(r"(<split:quantity>).*?(<)", rf"\g<1>{quantity or value}\2", side)
    return how


def gone(side):
    return ""


change("Salary", "Bank", gone)  # Only one side is left.
change("Interest", "Bank", money("1134/100"))  # A dollar is missing.
change("Food for a party", "Groceries", lambda side: re.sub(r"\s*<split:account.*?</split:account>", "", side))  # A side without an account.
change("Euro invoice", "Euro bank", money("85000/100"))  # Half a euro is missing.
change("Lunch in Paris", "Bank", money("-2400/100"))  # A dollar too many, in an entry of two currencies.
change("Coat", "Bank", money("-7500/100", "-7000/100"))  # The same currency, and two amounts.
change("First day", "Groceries", lambda side: side.replace(guid["Groceries"], "0123456789abcdef0123456789abcdef"))  # An account that is not there.
change("Noodles", "Yen", gone)
change("Noodles", "Tokyo", gone)  # No side at all.
(BOOKS / "broken-desktop.gnucash").write_bytes(gzip.compress(text.encode(), mtime=0))
