#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Opens books that the app wrote in the real GnuCash engine, and compares.

    desktop-check.py FOLDER

Beside each `name.gnucash` lies `name.json`: the balance of every account in cents,
by GUID, the number of transactions, and the day of each that the app wrote. GnuCash
must find the same, also in America, and must not complain about the file. Needs Ubuntu's gnucash and python3-gnucash.
"""
import gzip
import json
import os
import subprocess
import sys
import time
from pathlib import Path


def look(path, expected):
    from gnucash import Session, SessionOpenMode

    session = Session(str(path), SessionOpenMode.SESSION_READ_ONLY)
    balances, transactions = {}, {}
    for account in session.book.get_root_account().get_descendants():
        value = account.GetBalance()
        assert value.num() * 100 % value.denom() == 0
        balances[account.GetGUID().to_string()] = value.num() * 100 // value.denom()
        for split in account.GetSplitList():
            transaction = split.GetParent()
            transactions[transaction.GetGUID().to_string()] = str(transaction.GetDate())[:10]
    documents = look_at_documents(session.book, expected)
    session.end()
    print(json.dumps({"balances": balances, "transactions": len(transactions), "days": transactions, "documents": documents}))


def look_at_documents(book, expected):
    """What GnuCash itself makes of the invoices and bills with these names."""
    from gnucash import Query
    from gnucash.gnucash_business import Bill, Invoice

    if not expected:
        return {}
    query, found = Query(), {}
    query.search_for("gncInvoice")
    query.set_book(book)
    for result in query.run():
        document = Invoice(instance=result)
        owner, kind, job = document.GetOwner(), "invoice", None
        if type(owner).__name__ == "Job":
            owner, job = owner.GetOwner(), owner.GetName()
        if type(owner).__name__ == "Vendor":
            document, kind = Bill(instance=result), "bill"
        name = owner.GetName()
        if type(owner).__name__ == "Employee":
            document, kind, name = Bill(instance=result), "voucher", owner.GetAddr().GetName()
        cents = lambda value: value.num() * 100 // value.denom()
        lot = document.GetPostedLot() if document.IsPosted() else None
        left = cents(lot.get_balance()) if lot else 0
        found[f"{kind} {document.GetID()}"] = {
            "kind": kind, "total": cents(document.GetTotal()), "open": left if kind == "invoice" else -left,
            "due": str(document.GetDateDue())[:10] if lot else None, "partner": name, "job": job,
            "lines": [entry.GetDescription() for entry in document.GetEntries()], "paid": bool(lot) and document.IsPaid(),
        }
    query.destroy()
    return found


def look_at_plans(path, planned):
    """What GnuCash itself will enter from the plans in 2027, account by account."""
    import tempfile

    import gnucash_reports

    with tempfile.TemporaryDirectory() as home:
        home = Path(home)
        (home / "gnucash").mkdir()
        gnucash_reports.find_reports(home)
        rows = gnucash_reports.run(home, path.resolve(), "Future Scheduled Transactions Summary", {
            "General/Start Date": "2027-01-01", "General/End Date": "2027-12-31", "Accounts/Levels of Subaccounts": "all"})
    found = {}
    for row in rows:
        cells = [cell.replace("\u00a0", " ").strip() for cell in row if cell.strip()]
        if len(cells) == 2 and "$" in cells[1]:
            found[cells[0]] = round(float(cells[1].replace("$", "").replace(",", "").replace("-", "")) * 100)
    return [f"{name}: GnuCash plans {found.get(name)}, the app {cents}" for name, cents in planned.items() if found.get(name) != cents]


def look_at_budgets(path, budgets):
    """What GnuCash itself makes of each budget: income less expenses."""
    import re
    import tempfile

    import gnucash_reports

    raw = path.read_bytes()
    text = (gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw).decode()
    gnucash_reports.BUDGETS.update((name, guid) for guid, name in re.findall(r'<bgt:id type="guid">(\w+)</bgt:id>\s*<bgt:name>(.*?)<', text))
    wrong = []
    with tempfile.TemporaryDirectory() as home:
        home = Path(home)
        (home / "gnucash").mkdir()
        gnucash_reports.find_reports(home)
        for name, cents in budgets.items():
            rows = gnucash_reports.run(home, path.resolve(), "Budget Income Statement", {"General/Budget": name})
            found = None
            for row in rows:
                cells = [cell.replace("\u00a0", " ").strip() for cell in row if cell.strip()]
                if len(cells) == 2 and cells[0].startswith(("Net income for Budget", "Net loss for Budget")):
                    found = round(float(cells[1].replace("$", "").replace(",", "")) * 100) * (-1 if cells[0].startswith("Net loss") else 1)
            if found != cents:
                wrong.append(f"{name}: GnuCash says {found}, the app {cents}")
    return wrong


def main(folder):
    failed = False
    books = sorted(Path(folder).glob("*.gnucash"))
    for path in books:
        start = time.monotonic()
        # A process of its own: the engine writes its complaints to the error output.
        run = subprocess.run([sys.executable, __file__, "--look", str(path), str(path.with_suffix(".json"))], capture_output=True, text=True,
                             env={**os.environ, "TZ": "America/Los_Angeles"})
        complaints = [line for line in run.stderr.splitlines() if " ERROR " in line or " CRIT " in line]
        right = json.loads(path.with_suffix(".json").read_text())
        found = json.loads(run.stdout.splitlines()[-1]) if run.returncode == 0 else {"balances": {}, "transactions": 0, "days": {}, "documents": {}}
        wrong = [
            f"{guid}: GnuCash has {found['balances'].get(guid)}, the app {cents}"
            for guid, cents in right["balances"].items() if found["balances"].get(guid) != cents
        ]
        if found["transactions"] != right["transactions"]:
            wrong.append(f"GnuCash has {found['transactions']} transactions, the app {right['transactions']}")
        wrong += [
            f"{guid}: GnuCash has it on {found['days'].get(guid)}, the app on {day}"
            for guid, day in right["days"].items() if found["days"].get(guid) != day
        ][:5]
        for name, document in right.get("documents", {}).items():
            seen = found["documents"].get(name, {})
            wrong += [
                f"{name}: GnuCash has {key} {seen.get(key)}, the app {value}"
                for key, value in document.items() if value is not None and seen.get(key) != value
            ]
            if document["open"] == 0 and document.get("due") and not seen.get("paid"):
                wrong.append(f"{name}: GnuCash does not take it for paid")
        if right.get("planned"):
            wrong += look_at_plans(path, right["planned"])
        if right.get("budgets"):
            wrong += look_at_budgets(path, right["budgets"])
        problems = wrong + complaints[:5] + (run.stderr.splitlines()[-3:] if run.returncode else [])
        failed = failed or bool(problems)
        print(f"DESKTOP {path.name}: {'WRONG' if problems else 'same'}, {found['transactions']} transactions,"
              f" {time.monotonic() - start:.0f} s")
        for problem in problems:
            print("  error:", problem)
    if not books:
        print("  error: the tests wrote no books")
    return 1 if failed or not books else 0


if __name__ == "__main__":
    if sys.argv[1] == "--look":
        look(sys.argv[2], json.loads(Path(sys.argv[3]).read_text()).get("documents"))
    else:
        sys.exit(main(sys.argv[1]))
