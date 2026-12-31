#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Prints FINTS_PRODUCT_ID, the registration for German banks, in the form that the app reads.

It is no secret of cryptography. The Deutsche Kreditwirtschaft asks that the number does not stand openly in the source or in
the app, and this keeps it out of both. `FinTSRegistration.swift` turns it round. Prints nothing when there is none.
"""
import os
import re
import sys

KEY = b"guru.parso.saldima"
number = os.environ.get("FINTS_PRODUCT_ID", "").strip()
if number and not re.fullmatch(r"[0-9A-Z]{25}", number):
    # Never say what it was.
    sys.exit("FINTS_PRODUCT_ID does not have the 25 letters and digits of a registration.")
print(bytes(letter ^ KEY[place % len(KEY)] ^ (place * 7 & 0xFF) for place, letter in enumerate(number.encode())).hex(), end="")
