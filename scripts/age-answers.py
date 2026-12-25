#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Writes the password-protected files that the tests must read, and write, bit for bit.

It follows https://c2sp.org/age and shares no code with the app. The public `age` tool
opened both files with the password "correct horse battery staple" on 2026-12-25.
Everything that should be random is fixed here, so never use this for real data.
"""
import base64
import hashlib
import hmac
from pathlib import Path

from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305

PASSWORD = b"correct horse battery staple"
WORK = 10
CHUNK = 64 * 1024


def b64(data):
    return base64.b64encode(data).rstrip(b"=")


def hkdf(key, salt, info):
    first = hmac.new(salt or bytes(32), key, hashlib.sha256).digest()
    return hmac.new(first, info + b"\x01", hashlib.sha256).digest()


def seal(plain, file_key, salt, nonce):
    wrap = hashlib.scrypt(PASSWORD, salt=b"age-encryption.org/v1/scrypt" + salt, n=2**WORK, r=8, p=1, dklen=32)
    body = ChaCha20Poly1305(wrap).encrypt(bytes(12), file_key, None)
    header = b"age-encryption.org/v1\n-> scrypt " + b64(salt) + b" %d\n" % WORK + b64(body) + b"\n---"
    mac = hmac.new(hkdf(file_key, b"", b"header"), header, hashlib.sha256).digest()
    stream = ChaCha20Poly1305(hkdf(file_key, nonce, b"payload"))
    chunks = [plain[i:i + CHUNK] for i in range(0, len(plain), CHUNK)] or [b""]
    sealed = b"".join(
        stream.encrypt(i.to_bytes(11, "big") + bytes([i == len(chunks) - 1]), chunk, None)
        for i, chunk in enumerate(chunks))
    return header + b" " + b64(mac) + b"\n" + nonce + sealed


if __name__ == "__main__":
    folder = Path(__file__).resolve().parent.parent / "Fixtures/age"
    # As the test hands them out: 16 bytes of 1, then of 2, then of 3.
    fixed = dict(file_key=bytes([1] * 16), salt=bytes([2] * 16), nonce=bytes([3] * 16))
    long = bytes(i * 7 % 251 for i in range(70_000))
    (folder / "short.age").write_bytes(seal(b"Alder Lane Insurance\n", **fixed))
    (folder / "long.age").write_bytes(seal(long, **fixed))
