#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/currency-schedule-desktop.gnucash: the book of make-currency-fixture.py with two scheduled
transactions, one in euros and one in dollars that fills an account in euros. Python cannot make those, so they are written
in GnuCash's file format, and then GnuCash itself reads the book and saves it again. Everything in it is invented. Run it
with TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash."""
import gzip
import pathlib
import re
import uuid

from gnucash import Session, SessionOpenMode

SOURCE, PATH = pathlib.Path("Fixtures/books/currency-desktop.gnucash"), pathlib.Path("Fixtures/books/currency-schedule-desktop.gnucash").resolve()
raw = SOURCE.read_bytes()
text = (gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw).decode()
ids = {name: guid for name, guid in re.findall(r'<act:name>(.*?)</act:name>\s*<act:id type="guid">(\w+)', text)}
PLANS = [
    ("Paris rent", "EUR", [("Paris", 5000), ("Euro bank", -5000)], "2026-02-15"), ("Euros each month", "USD", [("Euro bank", 11000), ("Bank", -11000)], "2026-05-20")]


def guid(text):
    return uuid.uuid5(uuid.NAMESPACE_URL, "saldima currency " + text).hex


def slot(key, kind, value):
    return f'<slot><slot:key>{key}</slot:key><slot:value type="{kind}">{value}</slot:value></slot>'


accounts = [f'<gnc:account version="2.0.0"><act:name>Template Root</act:name><act:id type="guid">{guid("root")}</act:id><act:type>ROOT</act:type></gnc:account>']
transactions, plans = [], []
for name, unit, sides, first in PLANS:
    # GnuCash finds the account of a plan by its name, which is the id of the plan.
    account = guid("account " + name)
    accounts.append(
        f'<gnc:account version="2.0.0"><act:name>{guid("plan " + name)}</act:name><act:id type="guid">{account}</act:id><act:type>BANK</act:type>'
        "<act:commodity><cmdty:space>template</cmdty:space><cmdty:id>template</cmdty:id></act:commodity><act:commodity-scu>1</act:commodity-scu>"
        f'<act:parent type="guid">{guid("root")}</act:parent></gnc:account>')
    splits = ""
    for index, (where, cents) in enumerate(sides):
        amount, plain = f"{abs(cents)}/100", f"{abs(cents) // 100}.{abs(cents) % 100:02d}"
        frame = slot("account", "guid", ids[where]) + slot("credit-formula", "string", "" if cents > 0 else plain) + slot(
            "credit-numeric", "numeric", "0/1" if cents > 0 else amount) + slot("debit-formula", "string", plain if cents > 0 else "") + slot(
            "debit-numeric", "numeric", amount if cents > 0 else "0/1")
        splits += (
            f'<trn:split><split:id type="guid">{guid(f"split {name} {index}")}</split:id><split:reconciled-state>n</split:reconciled-state>'
            f'<split:value>0/100</split:value><split:quantity>0/1</split:quantity><split:account type="guid">{account}</split:account>'
            f'<split:slots><slot><slot:key>sched-xaction</slot:key><slot:value type="frame">{frame}</slot:value></slot></split:slots></trn:split>')
    transactions.append(
        f'<gnc:transaction version="2.0.0"><trn:id type="guid">{guid("transaction " + name)}</trn:id><trn:currency><cmdty:space>CURRENCY</cmdty:space>'
        f"<cmdty:id>{unit}</cmdty:id></trn:currency><trn:date-posted><ts:date>2026-01-01 10:59:00 +0000</ts:date></trn:date-posted>"
        f"<trn:date-entered><ts:date>2026-01-01 10:59:00 +0000</ts:date></trn:date-entered><trn:description>{name}</trn:description>"
        f"<trn:splits>{splits}</trn:splits></gnc:transaction>")
    plans.append(
        f'<gnc:schedxaction version="2.0.0"><sx:id type="guid">{guid("plan " + name)}</sx:id><sx:name>{name}</sx:name><sx:enabled>y</sx:enabled>'
        "<sx:autoCreate>n</sx:autoCreate><sx:autoCreateNotify>n</sx:autoCreateNotify><sx:advanceCreateDays>0</sx:advanceCreateDays>"
        f"<sx:advanceRemindDays>0</sx:advanceRemindDays><sx:instanceCount>1</sx:instanceCount><sx:start><gdate>{first}</gdate></sx:start>"
        f'<sx:templ-acct type="guid">{account}</sx:templ-acct><sx:schedule><gnc:recurrence version="1.0.0"><recurrence:mult>1</recurrence:mult>'
        f"<recurrence:period_type>month</recurrence:period_type><recurrence:start><gdate>{first}</gdate></recurrence:start></gnc:recurrence></sx:schedule></gnc:schedxaction>")
text = text.replace("</gnc:book>", "<gnc:template-transactions>" + "".join(accounts + transactions) + "</gnc:template-transactions>" + "".join(plans) + "</gnc:book>")
text = text.replace('<gnc:count-data cd:type="account">', f'<gnc:count-data cd:type="schedxaction">{len(PLANS)}</gnc:count-data>\n<gnc:count-data cd:type="account">', 1)
for tag in ["sx", "recurrence", "slot", "cmdty", "ts"]:
    if f"xmlns:{tag}=" not in text:
        text = text.replace("<gnc-v2", f'<gnc-v2\n     xmlns:{tag}="http://www.gnucash.org/XML/{tag}"', 1)
PATH.write_text(text)
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NORMAL_OPEN)
session.book.get_root_account().get_children()[0].SetDescription("What we have")
session.save()
session.end()
