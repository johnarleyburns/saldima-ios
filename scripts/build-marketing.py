#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Makes the App Store texts and the website from marketing/texts.

    build-marketing.py --check
    build-marketing.py OUT
"""
import html
import json
import re
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = "https://johnarleyburns.github.io/saldima-ios"
SOURCE = "https://github.com/johnarleyburns/saldima-ios"

# file: (folder on the site, the language's own name, locales in the App Store)
LANGUAGES = {
    "en-US": ("", "English", ["en-US", "en-GB", "en-AU", "en-CA"]),
    "ar-SA": ("ar", "العربية", ["ar-SA"]),
    "az": ("az", "Azərbaycanca", []),
    "bg": ("bg", "Български", []),
    "ca": ("ca", "Català", ["ca"]),
    "cs": ("cs", "Čeština", ["cs"]),
    "da": ("da", "Dansk", ["da"]),
    "de-DE": ("de", "Deutsch", ["de-DE"]),
    "el": ("el", "Ελληνικά", ["el"]),
    "es-ES": ("es", "Español", ["es-ES"]),
    "es-MX": ("es-mx", "Español (México)", ["es-MX"]),
    "et": ("et", "Eesti", []),
    "eu": ("eu", "Euskara", []),
    "fa": ("fa", "فارسی", []),
    "fi": ("fi", "Suomi", ["fi"]),
    "fr-FR": ("fr", "Français", ["fr-FR", "fr-CA"]),
    "gu-IN": ("gu", "ગુજરાતી", ["gu-IN"]),
    "he": ("he", "עברית", ["he"]),
    "hi": ("hi", "हिन्दी", ["hi"]),
    "hr": ("hr", "Hrvatski", ["hr"]),
    "hu": ("hu", "Magyar", ["hu"]),
    "id": ("id", "Bahasa Indonesia", ["id"]),
    "it": ("it", "Italiano", ["it"]),
    "ja": ("ja", "日本語", ["ja"]),
    "kn-IN": ("kn", "ಕನ್ನಡ", ["kn-IN"]),
    "ko": ("ko", "한국어", ["ko"]),
    "lt": ("lt", "Lietuvių", []),
    "lv": ("lv", "Latviešu", []),
    "mk": ("mk", "Македонски", []),
    "mr-IN": ("mr", "मराठी", ["mr-IN"]),
    "ne": ("ne", "नेपाली", []),
    "nl-NL": ("nl", "Nederlands", ["nl-NL"]),
    "no": ("no", "Norsk", ["no"]),
    "pl": ("pl", "Polski", ["pl"]),
    "pt-BR": ("pt-br", "Português (Brasil)", ["pt-BR"]),
    "pt-PT": ("pt", "Português", ["pt-PT"]),
    "ro": ("ro", "Română", ["ro"]),
    "ru": ("ru", "Русский", ["ru"]),
    "sk": ("sk", "Slovenčina", ["sk"]),
    "sr": ("sr", "Српски", []),
    "sv": ("sv", "Svenska", ["sv"]),
    "ta-IN": ("ta", "தமிழ்", ["ta-IN"]),
    "te-IN": ("te", "తెలుగు", ["te-IN"]),
    "tr": ("tr", "Türkçe", ["tr"]),
    "uk": ("uk", "Українська", ["uk"]),
    "ur-PK": ("ur", "اردو", ["ur-PK"]),
    "vi": ("vi", "Tiếng Việt", ["vi"]),
    "zh-Hans": ("zh-hans", "简体中文", ["zh-Hans"]),
    "zh-Hant": ("zh-hant", "繁體中文", ["zh-Hant"]),
}
RIGHT_TO_LEFT = {"ar-SA", "fa", "he", "ur-PK"}
LIMITS = {"name": 30, "subtitle": 30, "promotionalText": 170, "keywords": 100, "description": 4000}


def address(code):
    folder = LANGUAGES[code][0]
    return f"{SITE}/{folder}/" if folder else f"{SITE}/"


# The way to a bank of one's own country. Only these locales' store texts tell of it; on the website it is the page of the language.
BANKS = {"en-US", "en-CA", "de-DE"}
# May be missing in a language.
OPTIONAL = {"english", "bankA", "bankB", "bankSite"}


def store(code, text, locale=None):
    parts = [text["headline"], text["promo"]]
    parts += [f"{text[f'f{n}a'].upper()}\n{text[f'f{n}b']}" for n in range(1, 10)]
    if text.get("bankA") and (locale or code) in BANKS:
        parts.insert(4, f"{text['bankA'].upper()}\n{text['bankB']}")
    parts += [text["note"], *([text["english"]] if text.get("english") else []), f"{text['source']}: {SOURCE}"]
    return {
        "name": f"Saldima: {text['tail']}",
        "subtitle": text["subtitle"],
        "promotionalText": text["promo"],
        "keywords": text["keywords"],
        "description": "\n\n".join(parts),
        "marketingUrl": address(code),
        "supportUrl": f"{SOURCE}/issues",
        "privacyPolicyUrl": f"{SITE}/privacy.html",
    }


def check(texts):
    problems = []
    if set(texts) != set(LANGUAGES):
        problems.append(f"languages without a file, or files without a language: {sorted(set(texts) ^ set(LANGUAGES))}")
    for code, text in texts.items():
        if missing := [key for key in texts["en-US"] if key not in OPTIONAL and not text.get(key)]:
            problems.append(f"{code}: nothing for {missing}")
            continue
        fields = store(code, text)
        for field, limit in LIMITS.items():
            if not 0 < len(fields[field]) <= limit:
                problems.append(f"{code}: {field} has {len(fields[field])} characters, {limit} are allowed")
        for field in ("name", "subtitle", "keywords"):
            if "gnucash" in fields[field].lower():
                problems.append(f"{code}: {field} must not use GnuCash's name")
        if re.search(r"[$€£]\s?\d", fields["description"]):
            problems.append(f"{code}: names a price")
        for word in ("GnuCash", "SimpleFIN Bridge", "Claude", "OpenAI", "OpenCode", "iPhon", "Face ID"):
            if word in ("Face ID",) and code == "zh-Hans":
                continue
            if word not in fields["description"]:
                problems.append(f"{code}: does not mention {word}")
    return problems


STYLE = """
:root { color-scheme: light dark; --paper: #f6f7f3; --sheet: #ffffff; --ink: #16211c; --soft: #55635b; --rule: #d5dcd4; --green: #1d7a5a; --on: #ffffff }
@media (prefers-color-scheme: dark) { :root { --paper: #0e1411; --sheet: #161e1a; --ink: #edf2ee; --soft: #a3b1a8; --rule: #2a352f; --green: #5cc394; --on: #08130d } }
* { box-sizing: border-box }
body { margin: 0; background: var(--paper); color: var(--ink); font: 1.0625rem/1.6 -apple-system, system-ui, "Segoe UI", Roboto, "Noto Sans", sans-serif }
a { color: var(--green) }
img { display: block; max-width: 100%; height: auto }
.wrap { max-width: 68rem; margin: 0 auto; padding: 0 1.25rem }
header .wrap { display: flex; flex-wrap: wrap; align-items: center; gap: .75rem 1.5rem; padding-block: 1rem }
header a { text-decoration: none }
.brand { display: flex; align-items: center; gap: .6rem; margin-inline-end: auto; color: var(--ink); font-weight: 650; font-size: 1.15rem }
.brand img { width: 2rem; border-radius: .45rem }
select { font: inherit; color: var(--ink); background: var(--sheet); border: 1px solid var(--rule); border-radius: .5rem; padding: .35rem .5rem; max-width: 12rem }
h1, h2 { font-weight: 700; line-height: 1.15; text-wrap: balance; margin: 0 }
h1 { font-size: clamp(2.1rem, 5.2vw, 3.6rem) }
h2 { font-size: clamp(1.35rem, 2.6vw, 1.8rem) }
p { margin: 0; max-width: 38rem; text-wrap: pretty }
.hero { display: grid; gap: 2.5rem; align-items: center; padding-block: 2.5rem 4rem }
.hero p { margin-top: 1.25rem; font-size: 1.2rem; color: var(--soft) }
.hero .status { font-size: 1rem; font-weight: 600; color: var(--green) }
.phone { width: min(19rem, 78vw); margin: 0 auto; border: .5rem solid #1b211e; border-radius: 2.9rem; overflow: hidden; background: #1b211e }
.phone img { width: 100%; border-radius: 2.4rem }
.row { display: grid; gap: 2rem; align-items: center; padding-block: 3.5rem; border-top: 1px solid var(--rule) }
.row p { margin-top: .75rem; color: var(--soft) }
.pair { display: flex; gap: 1rem; justify-content: center }
.pair .phone { width: min(15rem, 42vw); border-width: .35rem; border-radius: 2rem; margin: 0 }
.pair .phone img { border-radius: 1.7rem }
.more { display: grid; gap: 2rem 3rem; padding-block: 3.5rem; border-top: 1px solid var(--rule) }
.more h2 { font-size: 1.2rem }
.more p { margin-top: .4rem; color: var(--soft) }
.tablet { padding-block: 3.5rem; border-top: 1px solid var(--rule) }
.tablet div { max-width: 40rem; margin: 0 auto; border: .7rem solid #1b211e; border-radius: 1.9rem; overflow: hidden }
.tablet p { margin: 1rem auto 0; text-align: center; color: var(--soft) }
footer { border-top: 1px solid var(--rule); padding-block: 2rem 3rem; color: var(--soft); font-size: .95rem }
footer p { max-width: 46rem }
footer p + p { margin-top: .75rem }
.prose { padding-block: 2rem 4rem } .prose h2 { margin-top: 2rem } .prose p, .prose li { max-width: 42rem } .prose p { margin-top: .75rem }
@media (min-width: 50rem) {
  .hero { grid-template-columns: 1.2fr 1fr } .row { grid-template-columns: 1fr 1fr } .row.turned .words { order: 2 }
  .more { grid-template-columns: 1fr 1fr }
}
"""

# Goes to the reader's own language, once, and never against a choice.
SCRIPT = """
(function () {
  var known = %s, here = document.documentElement.dataset.home, picked = null;
  try { picked = localStorage.getItem('saldima.language') } catch (e) {}
  if (here === '1' && picked === null) {
    var wanted = navigator.languages || [navigator.language || 'en'];
    for (var i = 0; i < wanted.length; i++) {
      var tag = wanted[i].toLowerCase();
      if (/^zh/.test(tag)) tag = /hant|tw|hk|mo/.test(tag) ? 'zh-hant' : 'zh-hans';
      if (/^(nb|nn)/.test(tag)) tag = 'no';
      if (/^es-(?!es)/.test(tag)) tag = 'es-mx';
      if (/^en/.test(tag)) break;
      var found = known.indexOf(tag) >= 0 ? tag : known.indexOf(tag.split('-')[0]) >= 0 ? tag.split('-')[0] : null;
      if (found) { location.replace(found + '/'); return }
    }
  }
  document.querySelector('select').addEventListener('change', function () {
    try { localStorage.setItem('saldima.language', this.value) } catch (e) {}
    location.href = this.value;
  });
})();
"""


def picture(name, up, words, lazy=True):
    size = 'width="660" height="1434"'
    load = ' loading="lazy"' if lazy else ""
    base = f"{up}assets/iphone"
    return (f'<div class="phone"><picture><source srcset="{base}-dark/{name}.webp" media="(prefers-color-scheme: dark)">'
            f'<img src="{base}-light/{name}.webp" {size} alt="{words}"{load}></picture></div>')


def page(code, text, texts):
    folder = LANGUAGES[code][0]
    up = "../" if folder else ""
    t = {key: html.escape(value) for key, value in text.items()}
    tag = {"ar-SA": "ar", "no": "nb"}.get(code, code)
    options = "".join(
        f'<option value="{up}{LANGUAGES[other][0] + "/" if LANGUAGES[other][0] else "./" if not up else ""}"'
        f'{" selected" if other == code else ""} lang="{other}">{LANGUAGES[other][1]}</option>' for other in LANGUAGES)
    others = "\n".join(f'<link rel="alternate" hreflang="{"nb" if c == "no" else c}" href="{address(c)}">' for c in LANGUAGES)

    def row(number, shots, turned):
        pictures = "".join(picture(shot, up, t[f"f{number}a"]) for shot in shots)
        shown = f'<div class="pair">{pictures}</div>' if len(shots) > 1 else pictures
        return (f'<section class="row{" turned" if turned else ""}"><div class="words"><h2>{t[f"f{number}a"]}</h2>'
                f'<p>{t[f"f{number}b"]}</p></div>{shown}</section>')

    more = "".join(f"<section><h2>{t[f'f{n}a']}</h2><p>{t[f'f{n}b']}</p></section>" for n in (5, 6, 7, 8, 9))
    bank = (f"<section><h2>{t['bankA']}</h2><p>{t['bankB']}{' ' + t['bankSite'] if text.get('bankSite') else ''}</p></section>" if text.get("bankA") else "")
    known = json.dumps([LANGUAGES[c][0] for c in LANGUAGES if LANGUAGES[c][0]])
    return f"""<!DOCTYPE html>
<html lang="{tag}" dir="{'rtl' if code in RIGHT_TO_LEFT else 'ltr'}" data-home="{0 if folder else 1}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Saldima: {t['tail']}</title>
<meta name="description" content="{t['promo']}">
<meta property="og:title" content="Saldima: {t['tail']}">
<meta property="og:description" content="{t['promo']}">
<meta property="og:image" content="{SITE}/assets/icon-512.png">
<meta property="og:url" content="{address(code)}">
<link rel="canonical" href="{address(code)}">
<link rel="alternate" hreflang="x-default" href="{SITE}/">
{others}
<link rel="icon" href="{up}assets/icon-180.png">
<link rel="apple-touch-icon" href="{up}assets/icon-180.png">
<link rel="stylesheet" href="{up}style.css">
</head>
<body>
<header><div class="wrap">
<a class="brand" href="./"><img src="{up}assets/icon-180.png" width="32" height="32" alt="">Saldima</a>
<a href="{SOURCE}">{t['source']}</a>
<a href="{up}privacy.html">{t['privacy']}</a>
<select aria-label="{t['language']}">{options}</select>
</div></header>
<main class="wrap">
<div class="hero"><div><h1>{t['headline']}</h1><p>{t['promo']}</p><p class="status">{t['status']}</p></div>
{picture("01-accounts", up, t["f1a"], lazy=False)}</div>
{row(2, ["02-review"], False)}
{row(3, ["03-invoices", "07-invoice"], True)}
{row(4, ["04-balance-sheet", "05-income-statement"], False)}
<div class="more"><section><h2>{t['f1a']}</h2><p>{t['f1b']}</p></section>{bank}{more}</div>
<div class="tablet"><div><picture><source srcset="{up}assets/ipad-dark/04-balance-sheet.webp" media="(prefers-color-scheme: dark)"><img src="{up}assets/ipad-light/04-balance-sheet.webp" width="1032" height="1376" alt="{t['f4a']}" loading="lazy"></picture></div><p>{t['madeUp']}</p></div>
</main>
<footer><div class="wrap"><p>{t['note']}</p>{f"<p>{t['english']}</p>" if text.get('english') else ''}</div></footer>
<script>{SCRIPT % known}</script>
</body>
</html>
"""


def main():
    texts = {path.stem: json.loads(path.read_text(encoding="utf-8")) for path in sorted((ROOT / "marketing/texts").glob("*.json"))}
    if problems := check(texts):
        sys.exit("Store texts:\n" + "\n".join(problems))
    if sys.argv[1:] == ["--check"]:
        print(f"Store texts: OK, {len(texts)} languages")
        return
    out = Path(sys.argv[1])
    listing, site = out / "app-store", out / "site"
    listing.mkdir(parents=True, exist_ok=True)
    for code, text in texts.items():
        for locale in LANGUAGES[code][2]:
            (listing / f"{locale}.json").write_text(json.dumps(store(code, text, locale), ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    shutil.copytree(ROOT / "site", site, dirs_exist_ok=True)
    (site / "style.css").write_text(STYLE)
    for code, text in texts.items():
        folder = site / LANGUAGES[code][0]
        folder.mkdir(exist_ok=True)
        (folder / "index.html").write_text(page(code, text, texts), encoding="utf-8")
    (site / "sitemap.xml").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
        + "".join(f"<url><loc>{address(code)}</loc></url>\n" for code in texts) + "</urlset>\n")
    missing = sorted({
        name for file in site.rglob("*.html") for name in re.findall(r'(?:src|srcset)="(?:\.\./)?(assets/[^"]+)"', file.read_text(encoding="utf-8"))
        if not (site / name).exists()})
    if missing:
        sys.exit("The website needs pictures that are not there:\n" + "\n".join(missing))
    print(f"{len(list(listing.glob('*.json')))} App Store locales, {len(texts)} languages on the website")


main()
