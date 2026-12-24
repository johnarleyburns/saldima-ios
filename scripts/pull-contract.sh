#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Copies what the server promises this app, and real replies, from the web repo.
# To move the pin: change COMMIT, run this, and commit the files with it.
set -euo pipefail
cd "$(dirname "$0")/.."

COMMIT="ac3db92f10c8556c033f1942d928cf6ce9e17da4"
BASE="https://raw.githubusercontent.com/johnarleyburns/saldima/${COMMIT}/fixtures/companion"
DEST="Fixtures/companion"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
for name in contract replies; do
    curl -fsSL "${BASE}/${name}.json" -o "${tmp}/${name}.json"
done
if ! grep -q '"contractVersion": 1,' "${tmp}/contract.json"; then
    echo "pull-contract: this app understands contract version 1 only" >&2
    exit 1
fi
mkdir -p "$DEST"
mv "${tmp}/contract.json" "${tmp}/replies.json" "$DEST/"
echo "pull-contract: fetched the contract and replies at ${COMMIT}"
