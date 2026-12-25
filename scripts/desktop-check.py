#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Opens books that the app wrote in the real GnuCash engine, and compares.

    desktop-check.py FOLDER

Beside each `name.gnucash` lies `name.json`: the balance of every account in cents,
by GUID, and the number of transactions. GnuCash must find the same, and must not
complain about the file. Needs Ubuntu's gnucash and python3-gnucash.
"""
import json
import subprocess
import sys
import time
from pathlib import Path


def look(path):
    from gnucash import Session, SessionOpenMode

    session = Session(str(path), SessionOpenMode.SESSION_READ_ONLY)
    balances, transactions = {}, set()
    for account in session.book.get_root_account().get_descendants():
        value = account.GetBalance()
        assert value.num() * 100 % value.denom() == 0
        balances[account.GetGUID().to_string()] = value.num() * 100 // value.denom()
        transactions.update(split.GetParent().GetGUID().to_string() for split in account.GetSplitList())
    session.end()
    print(json.dumps({"balances": balances, "transactions": len(transactions)}))


def main(folder):
    failed = False
    books = sorted(Path(folder).glob("*.gnucash"))
    for path in books:
        start = time.monotonic()
        # A process of its own: the engine writes its complaints to the error output.
        run = subprocess.run([sys.executable, __file__, "--look", str(path)], capture_output=True, text=True)
        complaints = [line for line in run.stderr.splitlines() if " ERROR " in line or " CRIT " in line]
        right = json.loads(path.with_suffix(".json").read_text())
        found = json.loads(run.stdout.splitlines()[-1]) if run.returncode == 0 else {"balances": {}, "transactions": 0}
        wrong = [
            f"{guid}: GnuCash has {found['balances'].get(guid)}, the app {cents}"
            for guid, cents in right["balances"].items() if found["balances"].get(guid) != cents
        ]
        if found["transactions"] != right["transactions"]:
            wrong.append(f"GnuCash has {found['transactions']} transactions, the app {right['transactions']}")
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
        look(sys.argv[2])
    else:
        sys.exit(main(sys.argv[1]))
