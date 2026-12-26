<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Store texts and website

- `texts/*.json`: one file for each language, the only place where words are written. `en-US.json` is the
  original. Translated for this project by Claude, never copied from GnuCash, whose translations are GPL.
  Nobody who speaks these languages has checked them yet, except English.
- `scripts/build-marketing.py OUT` makes `OUT/app-store/<locale>.json` for App Store Connect and `OUT/site`,
  the website. `--check` only looks at lengths and names; CI runs that.
- `site/`: pictures, icon and the privacy page. `.github/workflows/site.yml` publishes the site from `main`.
- Pictures: the `screenshots` workflow takes them with `ShowcaseBook`, a made-up studio.

GnuCash 5.5 comes in 60 translations. Left out here, because the texts could not be written well enough:
Assamese, Bodo, Dogri, Kashmiri, Kinyarwanda, Konkani, Maithili and Manipuri. The App Store knows none of them.

The words of the app are in `Saldima/Resources/Localizable.xcstrings`; `scripts/words.py` explains how to add to them.
When the app itself speaks a language, take the `english` line out of that language's file.
