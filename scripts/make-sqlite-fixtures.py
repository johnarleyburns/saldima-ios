#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes Fixtures/sqlite: books that GnuCash saved in SQLite, squeezed, and one more in XML too (Fixtures/books/everything-desktop.gnucash)
with all that the others lack. Everything in them is invented. Run it with TZ=America/Chicago and Ubuntu's gnucash, python3-gnucash
and libdbd-sqlite3."""
import datetime
import gzip
import pathlib
import shutil
import tempfile

import gnucash.gnucash_core_c as c
from gnucash import Account, GncNumeric, GncPrice, Session, SessionOpenMode, Split, Transaction
from gnucash.gnucash_business import BillTerm, Customer, Employee, Entry, Invoice, Job, TaxTable, TaxTableEntry, Vendor

ROOT = pathlib.Path(__file__).resolve().parent.parent
BOOKS = ROOT / "Fixtures/books"


def everything(path):
    session = Session(f"xml://{path}", SessionOpenMode.SESSION_NEW_STORE)
    book, known = session.book, {}
    usd, eur = (book.get_table().lookup("CURRENCY", code) for code in ("USD", "EUR"))
    for name, kind, parent, unit in [
        ("Assets", c.ACCT_TYPE_ASSET, None, usd), ("Bank", c.ACCT_TYPE_BANK, "Assets", usd), ("Old bank", c.ACCT_TYPE_BANK, "Assets", eur), ("Card", c.ACCT_TYPE_CREDIT, None, usd),
        ("Receivable", c.ACCT_TYPE_RECEIVABLE, "Assets", usd), ("Payable", c.ACCT_TYPE_PAYABLE, None, usd), ("Tax", c.ACCT_TYPE_LIABILITY, None, usd),
        ("Sales <b> & more", c.ACCT_TYPE_INCOME, None, usd), ("Paper", c.ACCT_TYPE_EXPENSE, None, usd)]:
        one = Account(book)
        (known[parent] if parent else book.get_root_account()).append_child(one)
        one.SetName(name)
        one.SetType(kind)
        one.SetCommodity(unit)
        known[name] = one
    known["Assets"].SetPlaceholder(True)
    known["Old bank"].SetHidden(True)
    known["Old bank"].SetNotes("Closed.\nLong ago")
    known["Old bank"].SetCommoditySCU(1000)
    known["Old bank"].SetNonStdSCU(True)
    known["Bank"].SetCode("1100")
    known["Bank"].SetDescription("On the corner \"here\"")
    known["Bank"].SetColor("rgb(1,2,3)")

    entry = Transaction(book)
    entry.BeginEdit()
    entry.SetCurrency(usd)
    entry.SetDate(3, 2, 2026)
    entry.SetNum("7")
    entry.SetDescription("T\u00e9a & <cake>")
    entry.SetNotes("Two\nlines")
    entry.SetDocLink("receipts/7.jpg")
    for name, cents, memo, action, state in [("Bank", -1250, "Out", "Check", "y"), ("Paper", 1250, "", "", "c")]:
        side = Split(book)
        side.SetParent(entry)
        side.SetAccount(known[name])
        side.SetValue(GncNumeric(cents, 100))
        side.SetAmount(GncNumeric(cents, 100))
        side.SetMemo(memo)
        side.SetAction(action)
        side.SetReconcile(state)
        if state == "y":
            side.SetDateReconciledSecs(datetime.datetime(2026, 2, 28, 12))
    entry.CommitEdit()

    for day, source, kind, value in [((2026, 1, 5), c.PRICE_SOURCE_USER_PRICE, "last", 110), ((2026, 2, 5), c.PRICE_SOURCE_XFER_DLG_VAL, "transaction", 112), ((2026, 3, 5), c.PRICE_SOURCE_FQ, "bid", 113)]:
        price = GncPrice(book)
        price.begin_edit()
        price.set_commodity(eur)
        price.set_currency(usd)
        price.set_time64(datetime.datetime(*day, 12))
        price.set_source(source)
        price.set_typestr(kind)
        price.set_value(GncNumeric(value, 100))
        price.commit_edit()
        book.get_price_db().add_price(price)

    net = BillTerm(book)
    net.SetName("Net 30")
    net.SetDescription("Within 30 days")
    net.SetType(c.GNC_TERM_TYPE_DAYS)
    net.SetDueDays(30)
    net.SetDiscountDays(10)
    net.SetDiscount(GncNumeric(2, 1))
    fixed = BillTerm(book)
    fixed.SetName("The 15th")
    fixed.SetDescription("On the 15th of the next month")
    fixed.SetType(c.GNC_TERM_TYPE_PROXIMO)
    fixed.SetDueDays(15)
    fixed.SetCutoff(-3)
    tax = TaxTable(book, "Both", TaxTableEntry(known["Tax"], True, GncNumeric(825, 100)))
    tax.AddEntry(TaxTableEntry(known["Tax"], False, GncNumeric(150, 100)))

    client = Customer(book, "C1", usd, "Client & Co")
    client.SetNotes("Pays late")
    client.SetTerms(net)
    client.SetTaxTable(tax)
    client.SetTaxTableOverride(True)
    client.SetTaxIncluded(c.GNC_TAXINCLUDED_YES)
    client.SetDiscount(GncNumeric(5, 1))
    client.SetCredit(GncNumeric(100000, 100))
    for address, start in [(client.GetAddr(), "Bill"), (client.GetShipAddr(), "Ship")]:
        address.SetName(f"{start} Example")
        address.SetAddr1("1 Hill Rd")
        address.SetAddr2("Floor 2")
        address.SetAddr3("Austin")
        address.SetAddr4("Texas")
        address.SetPhone("555-0100")
        address.SetFax("555-0101")
        address.SetEmail("a@example.test")
    vendor = Vendor(book, "V1", usd, "Paper House")
    vendor.SetNotes("Closed on Mondays")
    vendor.SetTerms(fixed)
    vendor.SetTaxTable(tax)
    vendor.SetTaxIncluded(c.GNC_TAXINCLUDED_NO)
    vendor.SetActive(False)
    worker = Employee(book, "E1", usd, "Flo")
    worker.SetLanguage("en")
    worker.SetAcl("none")
    worker.SetWorkday(GncNumeric(8, 1))
    worker.SetRate(GncNumeric(3000, 100))
    worker.SetCCard(known["Card"])
    worker.GetAddr().SetName("Flo Example")
    job = Job(book, "J1", client)
    job.SetName("New roof")
    job.SetReference("PO 9")

    def lines(document, account, is_bill):
        line = Entry(book, document, datetime.date(2026, 3, 1))
        line.SetDescription("Work <hard>")
        line.SetAction("Hours")
        line.SetNotes("By hand")
        line.SetQuantity(GncNumeric(250, 100))
        if is_bill:
            line.SetBillAccount(account)
            line.SetBillPrice(GncNumeric(4000, 100))
            line.SetBillTaxTable(tax)
            line.SetBillable(True)
        else:
            line.SetInvAccount(account)
            line.SetInvPrice(GncNumeric(4000, 100))
            line.SetInvTaxTable(tax)
            line.SetInvTaxIncluded(True)
            line.SetInvDiscount(GncNumeric(10, 1))
            line.SetInvDiscountType(c.GNC_AMT_TYPE_VALUE)
            line.SetInvDiscountHow(c.GNC_DISC_SAMETIME)

    sent = Invoice(book, "1001", usd, job, datetime.date(2026, 3, 1))
    sent.SetBillingID("PO 9")
    sent.SetNotes("Thanks")
    sent.SetTerms(net)
    lines(sent, known["Sales <b> & more"], False)
    sent.PostToAccount(known["Receivable"], datetime.date(2026, 3, 2), datetime.date(2026, 4, 1), "For the roof", True, False)
    bill = Invoice(book, "B1", usd, vendor, datetime.date(2026, 3, 3))
    bill.SetBillTo(client)
    bill.SetActive(False)
    lines(bill, known["Paper"], True)
    session.save()
    session.end()


def convert(source, target):
    old = Session(f"xml://{source}", SessionOpenMode.SESSION_NORMAL_OPEN)
    # Only what has changed is saved.
    first = old.book.get_root_account().get_descendants()[0]
    code = first.GetCode() or ""
    first.SetCode("x")
    first.SetCode(code)
    new = c.qof_session_new(None)
    c.qof_session_begin(new, f"sqlite3://{target}", c.SESSION_NEW_STORE)
    c.qof_session_swap_data(old.instance, new)
    c.qof_session_save(new, None)
    assert c.qof_session_get_error(new) == 0
    c.qof_session_end(new)


if __name__ == "__main__":
    (ROOT / "Fixtures/sqlite").mkdir(exist_ok=True)
    (BOOKS / "everything-desktop.gnucash").unlink(missing_ok=True)
    everything(BOOKS / "everything-desktop.gnucash")
    for name in ["everything", "budget", "schedule", "currency-business", "party", "tax", "lots", "close"]:
        with tempfile.TemporaryDirectory() as home:
            shutil.copy(BOOKS / f"{name}-desktop.gnucash", f"{home}/in.gnucash")
            convert(f"{home}/in.gnucash", f"{home}/out.sqlite")
            (ROOT / f"Fixtures/sqlite/{name}.sqlite.gz").write_bytes(gzip.compress(pathlib.Path(f"{home}/out.sqlite").read_bytes(), mtime=0))
