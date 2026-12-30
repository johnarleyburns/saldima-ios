#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Turns the list of German banks that comes with a FinTS registration into what the app reads (`GermanBankList.swift`).

    german-banks.py LIST.csv        prints it for the secret FINTS_BANKS
    german-banks.py --write FILE    writes the file for the build, out of FINTS_BANKS, or nothing when there is none

The list is for registered makers and does not belong into this repo or a log.
"""
import base64
import collections
import csv
import gzip
import os
import sys
from pathlib import Path


def pack(path):
    with open(path, encoding="latin-1", newline="") as file:
        rows = list(csv.DictReader(file, delimiter=";"))
    banks = {}
    for row in rows:
        number, address = (row["BLZ"] or "").strip(), (row["PIN/TAN-Zugang URL"] or "").strip()
        if number.isdigit() and len(number) == 8 and address.startswith("https://"):
            banks.setdefault(number, (" ".join(row["Institut"].split()), address))
    addresses = [address for address, _ in collections.Counter(address for _, address in banks.values()).most_common()]
    text = "\n".join(addresses) + "\n\n" + "\n".join(f"{number}\t{addresses.index(address)}\t{name}" for number, (name, address) in sorted(banks.items()))
    return gzip.compress(text.encode(), 9, mtime=0)


if sys.argv[1] == "--write":
    if packed := "".join(os.environ.get("FINTS_BANKS", "").split()):
        data = base64.b64decode(packed, validate=True)
        if len(gzip.decompress(data)) < 1000:
            sys.exit("FINTS_BANKS does not hold a list.")
        Path(sys.argv[2]).write_bytes(data)
    else:
        print("::notice title=German banks::FINTS_BANKS is not configured, so the address of a bank has to be typed")
else:
    print(base64.b64encode(pack(sys.argv[1])).decode())
