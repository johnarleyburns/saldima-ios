#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/schedule-desktop.gnucash: a small book with transactions that repeat in every way that GnuCash
knows. Its Python interface cannot make those, so they are written in its file format, and then GnuCash itself reads the
book and saves it again. Everything in it is invented. Run it with TZ=America/Chicago and Ubuntu's gnucash and
python3-gnucash."""
import gzip
import pathlib
import uuid

from gnucash import Account, GncNumeric, Session, SessionOpenMode, Split, Transaction
from gnucash import gnucash_core_c as c

PATH = pathlib.Path("Fixtures/books/schedule-desktop.gnucash").resolve()
PATH.unlink(missing_ok=True)
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NEW_STORE)
book = session.book
usd, root, known = book.get_table().lookup("CURRENCY", "USD"), book.get_root_account(), {}
for name, kind, parent in [
    ("Assets", c.ACCT_TYPE_ASSET, None), ("Bank", c.ACCT_TYPE_BANK, "Assets"), ("Savings", c.ACCT_TYPE_BANK, "Assets"), ("Card", c.ACCT_TYPE_CREDIT, None),
    ("Income", c.ACCT_TYPE_INCOME, None), ("Salary", c.ACCT_TYPE_INCOME, "Income"), ("Expenses", c.ACCT_TYPE_EXPENSE, None),
    ("Rent", c.ACCT_TYPE_EXPENSE, "Expenses"), ("Power", c.ACCT_TYPE_EXPENSE, "Expenses"), ("Club", c.ACCT_TYPE_EXPENSE, "Expenses"),
    ("Opening", c.ACCT_TYPE_EQUITY, None)]:
    new = Account(book)
    (known[parent] if parent else root).append_child(new)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(usd)
    known[name] = new
for (day, month), text, to, out, cents in [
    ((1, 1), "Start", "Bank", "Opening", 500000), ((2, 1), "Rent", "Rent", "Bank", 120000), ((15, 1), "Pay", "Bank", "Salary", 210000),
    ((20, 2), "Dinner", "Club", "Card", 4550), ((10, 3), "Aside", "Savings", "Bank", 30000), ((30, 6), "Bonus", "Bank", "Salary", 50000)]:
    entry = Transaction(book)
    entry.BeginEdit()
    entry.SetCurrency(usd)
    entry.SetDate(day, month, 2026)
    entry.SetDescription(text)
    for name, amount in [(to, cents), (out, -cents)]:
        side = Split(book)
        side.SetParent(entry)
        side.SetAccount(known[name])
        side.SetValue(GncNumeric(amount, 100))
        side.SetAmount(GncNumeric(amount, 100))
    entry.CommitEdit()
ids = {name: one.GetGUID().to_string() for name, one in known.items()}
session.save()
session.end()

# Words, sides, periods (kind, every, first day, what a weekend does), and more.
PLANS = [
    ("Rent", [("Rent", 120000), ("Bank", -120000)], [("month", 1, "2026-02-01", "none")], {"last": "2026-03-01", "count": 3}),
    ("Pay on the 31st", [("Bank", 210000), ("Salary", -210000)], [("month", 1, "2026-01-31", "back")], {}),
    ("Power, end of the month", [("Power", 8025), ("Card", -8025)], [("end of month", 1, "2026-01-31", "none")], {}),
    ("Card, twice a month", [("Card", 5000), ("Bank", -5000)], [("month", 1, "2026-01-05", "none"), ("month", 1, "2026-01-20", "none")], {}),
    ("Club, two days a week", [("Club", 700), ("Bank", -700)], [("week", 1, "2026-01-05", "none"), ("week", 1, "2026-01-08", "none")], {"end": "2026-05-31"}),
    ("Every other week", [("Savings", 2500), ("Bank", -2500)], [("week", 2, "2026-01-02", "none")], {}),
    ("Every ten days, six times", [("Club", 333), ("Bank", -333)], [("day", 10, "2026-04-01", "none")], {"times": 6}),
    ("The second Tuesday", [("Club", 1111), ("Bank", -1111)], [("nth weekday", 1, "2026-01-13", "none")], {}),
    ("The last Friday, each quarter", [("Savings", 10000), ("Bank", -10000)], [("last weekday", 3, "2026-01-30", "none")], {}),
    ("Once a year", [("Club", 9900), ("Card", -9900)], [("year", 1, "2025-08-15", "forward")], {}),
    ("Only once", [("Bank", 77700), ("Salary", -77700)], [("once", 1, "2026-09-09", "none")], {}),
    ("The first, or the Monday after", [("Power", 1234), ("Bank", -1234)], [("month", 1, "2026-01-01", "forward")], {}),
    ("Switched off", [("Rent", 999900), ("Bank", -999900)], [("month", 1, "2026-01-10", "none")], {"enabled": "n"}),
    ("In three parts", [("Rent", 1000), ("Power", 2000), ("Bank", -3000)], [("month", 2, "2026-02-28", "none")], {}),
]


def guid(text):
    return uuid.uuid5(uuid.NAMESPACE_URL, "saldima " + text).hex


def slot(key, kind, value):
    return f'<slot><slot:key>{key}</slot:key><slot:value type="{kind}">{value}</slot:value></slot>'


def date(tag, day):
    return f"<{tag}><gdate>{day}</gdate></{tag}>"


accounts, transactions, plans = [], [], []
accounts.append(f'<gnc:account version="2.0.0"><act:name>Template Root</act:name><act:id type="guid">{guid("root")}</act:id><act:type>ROOT</act:type></gnc:account>')
for name, sides, periods, more in PLANS:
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
        "<cmdty:id>USD</cmdty:id></trn:currency><trn:date-posted><ts:date>2026-01-01 10:59:00 +0000</ts:date></trn:date-posted>"
        f"<trn:date-entered><ts:date>2026-01-01 10:59:00 +0000</ts:date></trn:date-entered><trn:description>{name}</trn:description>"
        f"<trn:splits>{splits}</trn:splits></gnc:transaction>")
    ending = date("sx:end", more["end"]) if "end" in more else ""
    if "times" in more:
        ending = f'<sx:num-occur>{more["times"]}</sx:num-occur><sx:rem-occur>{more["times"]}</sx:rem-occur>'
    schedule = "".join(
        f'<gnc:recurrence version="1.0.0"><recurrence:mult>{every}</recurrence:mult><recurrence:period_type>{kind}</recurrence:period_type>'
        + date("recurrence:start", first) + (f"<recurrence:weekend_adj>{weekend}</recurrence:weekend_adj>" if weekend != "none" else "") + "</gnc:recurrence>"
        for kind, every, first, weekend in periods)
    plans.append(
        f'<gnc:schedxaction version="2.0.0"><sx:id type="guid">{guid("plan " + name)}</sx:id><sx:name>{name}</sx:name><sx:enabled>{more.get("enabled", "y")}</sx:enabled>'
        "<sx:autoCreate>n</sx:autoCreate><sx:autoCreateNotify>n</sx:autoCreateNotify><sx:advanceCreateDays>0</sx:advanceCreateDays>"
        f'<sx:advanceRemindDays>0</sx:advanceRemindDays><sx:instanceCount>{more.get("count", 1)}</sx:instanceCount>'
        + date("sx:start", min(period[2] for period in periods)) + (date("sx:last", more["last"]) if "last" in more else "") + ending
        + f'<sx:templ-acct type="guid">{account}</sx:templ-acct><sx:schedule>{schedule}</sx:schedule></gnc:schedxaction>')

text = gzip.decompress(PATH.read_bytes()).decode()
text = text.replace("</gnc:book>", "<gnc:template-transactions>" + "".join(accounts + transactions) + "</gnc:template-transactions>" + "".join(plans) + "</gnc:book>")
for line in [f'<gnc:count-data cd:type="schedxaction">{len(PLANS)}</gnc:count-data>']:
    text = text.replace("<gnc:count-data cd:type=\"account\">", line + "\n<gnc:count-data cd:type=\"account\">", 1)
for tag, address in [("sx", "sx"), ("recurrence", "recurrence"), ("slot", "slot"), ("cmdty", "cmdty"), ("ts", "ts")]:
    if f"xmlns:{tag}=" not in text:
        text = text.replace("<gnc-v2", f'<gnc-v2\n     xmlns:{tag}="http://www.gnucash.org/XML/{address}"', 1)
PATH.write_text(text)

session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NORMAL_OPEN)
note = session.book.get_root_account().get_children()[0]
note.SetDescription("What we have")
session.save()
session.end()
