#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/books/formula-desktop.gnucash: a small book with scheduled transactions whose amounts are formulas, are
asked for each time, are in two currencies, or were postponed. Its Python interface cannot make those, so they are written
in its file format, and then GnuCash itself reads the book and saves it again. Everything in it is invented. Run it with
TZ=America/Chicago and Ubuntu's gnucash and python3-gnucash."""
import gzip
import pathlib
import uuid

from gnucash import Account, GncNumeric, Session, SessionOpenMode, Split, Transaction
from gnucash import gnucash_core_c as c

PATH = pathlib.Path("Fixtures/books/formula-desktop.gnucash").resolve()
PATH.unlink(missing_ok=True)
session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NEW_STORE)
book = session.book
table = book.get_table()
usd, eur, root, known = table.lookup("CURRENCY", "USD"), table.lookup("CURRENCY", "EUR"), book.get_root_account(), {}
for name, kind, parent in [
    ("Assets", c.ACCT_TYPE_ASSET, None), ("Bank", c.ACCT_TYPE_BANK, "Assets"), ("Euros", c.ACCT_TYPE_BANK, "Assets"), ("Loan", c.ACCT_TYPE_LIABILITY, None),
    ("Income", c.ACCT_TYPE_INCOME, None), ("Expenses", c.ACCT_TYPE_EXPENSE, None), ("Interest", c.ACCT_TYPE_EXPENSE, "Expenses"),
    ("Power", c.ACCT_TYPE_EXPENSE, "Expenses"), ("Opening", c.ACCT_TYPE_EQUITY, None)]:
    new = Account(book)
    (known[parent] if parent else root).append_child(new)
    new.SetName(name)
    new.SetType(kind)
    new.SetCommodity(eur if name == "Euros" else usd)
    known[name] = new
entry = Transaction(book)
entry.BeginEdit()
entry.SetCurrency(usd)
entry.SetDate(1, 1, 2026)
entry.SetDescription("Start")
for name, amount in [("Bank", 500000), ("Loan", -120000), ("Opening", -380000)]:
    side = Split(book)
    side.SetParent(entry)
    side.SetAccount(known[name])
    side.SetValue(GncNumeric(amount, 100))
    side.SetAmount(GncNumeric(amount, 100))
entry.CommitEdit()
ids = {name: one.GetGUID().to_string() for name, one in known.items()}
session.save()
session.end()

LOAN = "0.06 / 12 : {}12 : 1200 : 0 : 0"
# Words, sides (account, debit, credit), and more. All happen on the 5th of each month from January 2026 on.
PLANS = [
    ("Loan", [("Loan", f"ppmt( {LOAN.format('i : ')} )", ""), ("Interest", f"ipmt( {LOAN.format('i : ')} )", ""), ("Bank", "", f"pmt( {LOAN.format('')} )")], {}),
    ("Power", [("Power", "bill", ""), ("Bank", "", "bill")], {}),
    ("Hours", [("Bank", "hours * 25.50 + extra", ""), ("Income", "", "hours * 25.50 + extra")], {"count": 4}),
    ("Growing", [("Power", "100 + i * 2.5", ""), ("Bank", "", "100 + i * 2.5")], {"count": 3, "last": "2026-02-05"}),
    ("In thirds", [("Power", "100 / 3", ""), ("Interest", "100 / 3", ""), ("Loan", "100 / 3", ""), ("Bank", "", "100")], {}),
    ("Itself", [("Power", "(20 + 5) * 2", ""), ("Bank", "", "50")], {"auto": "y"}),
    ("Itself, but asks", [("Power", "bill", ""), ("Bank", "", "bill")], {"auto": "y"}),
    ("Does not add up", [("Power", "10", ""), ("Bank", "", "a")], {}),
    ("Euros", [("Euros", "80", ""), ("Bank", "", "100")], {}),
    ("Both sides of one", [("Power", "b", "3"), ("Bank", "3", "b")], {}),
    ("Thousands", [("Power", "1,234.56", ""), ("Bank", "", "1,234.56")], {}),
    ("Set inside", [("Power", "x = 12 * 3", ""), ("Interest", "x", ""), ("Bank", "", "72")], {}),
    ("Broken", [("Power", "2 ^ 3", ""), ("Bank", "", "8")], {}),
    ("Never yet", [("Power", "i * 10", ""), ("Bank", "", "i * 10")], {"count": 0}),
    ("Cents", [("Power", "0.125", ""), ("Interest", "0.375", ""), ("Bank", "", "0.125"), ("Bank", "", "0.375")], {}),
    ("Less than nothing", [("Power", "0 - 5", ""), ("Bank", "", "0 - 5")], {}),
    ("Nothing", [("Power", "", ""), ("Bank", "", "")], {}),
    ("Euros with a letter", [("Euros", "e", ""), ("Bank", "", "e * 1.1")], {}),
    ("Postponed", [("Power", "i * 1.25", ""), ("Bank", "", "i * 1.25")], {"count": 5, "last": "2026-04-05", "postponed": [("2026-02-05", 3)]}),
]


def guid(text):
    return uuid.uuid5(uuid.NAMESPACE_URL, "saldima formula " + text).hex


def slot(key, kind, value):
    return f'<slot><slot:key>{key}</slot:key><slot:value type="{kind}">{value}</slot:value></slot>'


def date(tag, day):
    return f"<{tag}><gdate>{day}</gdate></{tag}>"


accounts, transactions, plans = [], [], []
accounts.append(f'<gnc:account version="2.0.0"><act:name>Template Root</act:name><act:id type="guid">{guid("root")}</act:id><act:type>ROOT</act:type></gnc:account>')
for name, sides, more in PLANS:
    # GnuCash finds the account of a plan by its name, which is the id of the plan.
    account = guid("account " + name)
    accounts.append(
        f'<gnc:account version="2.0.0"><act:name>{guid("plan " + name)}</act:name><act:id type="guid">{account}</act:id><act:type>BANK</act:type>'
        "<act:commodity><cmdty:space>template</cmdty:space><cmdty:id>template</cmdty:id></act:commodity><act:commodity-scu>1</act:commodity-scu>"
        f'<act:parent type="guid">{guid("root")}</act:parent></gnc:account>')
    splits = ""
    for index, (where, debit, credit) in enumerate(sides):
        frame = slot("account", "guid", ids[where]) + slot("credit-formula", "string", credit) + slot("credit-numeric", "numeric", "0/1") + slot(
            "debit-formula", "string", debit) + slot("debit-numeric", "numeric", "0/1")
        splits += (
            f'<trn:split><split:id type="guid">{guid(f"split {name} {index}")}</split:id><split:reconciled-state>n</split:reconciled-state>'
            f'<split:value>0/100</split:value><split:quantity>0/1</split:quantity><split:account type="guid">{account}</split:account>'
            f'<split:slots><slot><slot:key>sched-xaction</slot:key><slot:value type="frame">{frame}</slot:value></slot></split:slots></trn:split>')
    transactions.append(
        f'<gnc:transaction version="2.0.0"><trn:id type="guid">{guid("transaction " + name)}</trn:id><trn:currency><cmdty:space>CURRENCY</cmdty:space>'
        "<cmdty:id>USD</cmdty:id></trn:currency><trn:date-posted><ts:date>2026-01-01 10:59:00 +0000</ts:date></trn:date-posted>"
        f"<trn:date-entered><ts:date>2026-01-01 10:59:00 +0000</ts:date></trn:date-entered><trn:description>{name}</trn:description>"
        f"<trn:splits>{splits}</trn:splits></gnc:transaction>")
    postponed = "".join(
        f"<sx:deferredInstance>{date('sx:last', day)}<sx:rem-occur>0</sx:rem-occur><sx:instanceCount>{count}</sx:instanceCount></sx:deferredInstance>"
        for day, count in more.get("postponed", []))
    plans.append(
        f'<gnc:schedxaction version="2.0.0"><sx:id type="guid">{guid("plan " + name)}</sx:id><sx:name>{name}</sx:name><sx:enabled>y</sx:enabled>'
        f'<sx:autoCreate>{more.get("auto", "n")}</sx:autoCreate><sx:autoCreateNotify>n</sx:autoCreateNotify><sx:advanceCreateDays>0</sx:advanceCreateDays>'
        f'<sx:advanceRemindDays>0</sx:advanceRemindDays><sx:instanceCount>{more.get("count", 1)}</sx:instanceCount>'
        + date("sx:start", "2026-01-05") + (date("sx:last", more["last"]) if "last" in more else "")
        + f'<sx:templ-acct type="guid">{account}</sx:templ-acct><sx:schedule><gnc:recurrence version="1.0.0"><recurrence:mult>1</recurrence:mult>'
        "<recurrence:period_type>month</recurrence:period_type>" + date("recurrence:start", "2026-01-05") + f"</gnc:recurrence></sx:schedule>{postponed}</gnc:schedxaction>")

text = gzip.decompress(PATH.read_bytes()).decode()
text = text.replace("</gnc:book>", "<gnc:template-transactions>" + "".join(accounts + transactions) + "</gnc:template-transactions>" + "".join(plans) + "</gnc:book>")
text = text.replace("<gnc:count-data cd:type=\"account\">", f'<gnc:count-data cd:type="schedxaction">{len(PLANS)}</gnc:count-data>\n<gnc:count-data cd:type="account">', 1)
for tag in ["sx", "recurrence", "slot", "cmdty", "ts"]:
    if f"xmlns:{tag}=" not in text:
        text = text.replace("<gnc-v2", f'<gnc-v2\n     xmlns:{tag}="http://www.gnucash.org/XML/{tag}"', 1)
PATH.write_text(text)

session = Session(f"xml://{PATH}", SessionOpenMode.SESSION_NORMAL_OPEN)
session.book.get_root_account().get_children()[0].SetDescription("What we have")
session.save()
session.end()
