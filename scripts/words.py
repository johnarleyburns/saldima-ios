#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""The texts of the app and their translations, in Saldima/Resources/Localizable.xcstrings.

    scripts/words.py check          every text that people see can be translated, and is
    scripts/words.py update         takes new texts into the catalog, and old ones out
    scripts/words.py list de        prints what German lacks, one numbered line each
    scripts/words.py add de FILE    takes one line for each printed one, in the same order. Forms of a
                                    counted text stand between broken bars, "#21" says that line 21 follows

In code, a text goes through say("..."), or straight into a SwiftUI view that
looks it up itself. A text with values in it always goes through say, where a
number is written \\(count: n).
"""
import glob
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "Saldima/Resources/Localizable.xcstrings"
# What iOS shows itself when it asks for the camera or Face ID. Made from the catalog.
QUESTIONS = ROOT / "Saldima/Resources/InfoPlist.xcstrings"
FOLDERS = ["SaldimaCore", "SaldimaBook", "SaldimaClient", "SaldimaPresentation", "Saldima"]
TEMPLATES = ["Templates.swift", "MoreTemplates.swift", "ShowcaseBook.swift"]

# SwiftUI looks these up itself.
VIEWS = re.compile(
    r"(?:\b(?:Text|Button|Label|Section|Toggle|Picker|ColorPicker|TextField|SecureField|LabeledContent|DatePicker|DisclosureGroup|Menu"
    r"|NavigationLink|Link|ProgressView|ContentUnavailableView|Tab)"
    r"|\.(?:navigationTitle|navigationSubtitle|accessibilityLabel|accessibilityHint|accessibilityValue|alert|confirmationDialog))\(\s*$")

# Which forms of a counted text a language has.
FORMS = {
    **dict.fromkeys("id ja ko vi zh-Hans zh-Hant".split(), ["other"]),
    **dict.fromkeys("cs sk".split(), ["one", "few", "many", "other"]),
    **dict.fromkeys("pl ru uk".split(), ["one", "few", "many", "other"]),
    **dict.fromkeys("hr sr ro".split(), ["one", "few", "other"]),
    "lt": ["one", "few", "many", "other"], "lv": ["zero", "one", "other"], "he": ["one", "two", "other"],
    "ar": ["zero", "one", "two", "few", "many", "other"],
}


def literal(source, at, depth, found):
    """Reads the string literal at this place, and gives where it ends."""
    quote = '"""' if source.startswith('"""', at) else '"'
    start, at = at, at + len(quote)
    while not source.startswith(quote, at):
        if source.startswith("\\(", at):
            at = code(source, at + 2, depth + 1, found)
        else:
            at += 2 if source[at] == "\\" else 1
    found.append((start, at + len(quote), depth, source[start + len(quote):at]))
    return at + len(quote)


def code(source, at, depth, found):
    """Reads code up to its end, or in a literal up to the bracket that closes it."""
    opened = 0
    while at < len(source):
        if source.startswith("//", at):
            at = source.find("\n", at)
            if at < 0:
                return len(source)
        elif source.startswith("/*", at):
            at = source.index("*/", at) + 2
        elif source.startswith('#"', at):
            at = source.index('"#', at + 2) + 2
        elif source[at] == '"':
            at = literal(source, at, depth, found)
        else:
            if source[at] == "(":
                opened += 1
            elif source[at] == ")":
                if depth and not opened:
                    return at + 1
                opened -= 1
            at += 1
    return at


def strings(source):
    """Every string literal of a Swift file: start, end, how deep it is in other literals, its text."""
    found = []
    code(source, 0, 0, found)
    return sorted(found)


def pieces(raw):
    """The words of a literal, and the values between them."""
    words, values, at = [""], [], 0
    while at < len(raw):
        if raw.startswith("\\(", at):
            end = code(raw, at + 2, 1, [])
            values.append(raw[at + 2:end - 1])
            words.append("")
            at = end
        elif raw[at] == "\\":
            mark = re.match(r"\\(?:u\{([0-9A-Fa-f]+)\}|\n\s*|(.))", raw[at:])
            number = mark.group(1)
            words[-1] += chr(int(number, 16)) if number else {"n": "\n", "t": "\t", None: ""}.get(mark.group(2), mark.group(2))
            at += mark.end()
        else:
            words[-1] += raw[at]
            at += 1
    return words, values


def key(raw):
    words, values = pieces(raw)
    if not values:
        return words[0]
    words = [one.replace("%", "%%") for one in words]
    return words[0] + "".join(("%lld" if value.startswith("count: ") else "%@") + word for value, word in zip(values, words[1:]))


def is_text(raw):
    """Words for people, and not a name for machines."""
    words = " ".join(pieces(raw)[0]).strip()
    return bool(re.search(r"[A-Za-z]{2,}", words) and (" " in words and re.search("[a-z]{2}", words) or re.match("[A-Z][a-z]+", words)))


def in_code():
    """The key of every text, with where it is first used, and what is wrong in the code."""
    keys, wrong = {}, []
    for folder in FOLDERS:
        for path in sorted(glob.glob(f"{ROOT}/{folder}/**/*.swift", recursive=True)):
            source, name = open(path, encoding="utf-8").read(), path[len(str(ROOT)) + 1:]
            for start, end, depth, raw in strings(source):
                before = source[max(0, start - 80):start]
                line = source.count("\n", 0, start) + 1
                if re.search(r"\bsay\($", before):
                    pass
                elif re.search(r"\bsay\(\".*\", about: $", before):
                    continue
                elif path.endswith(tuple(f"/{one}" for one in TEMPLATES)):
                    if not re.search(r"(TemplateAccount\(name|^ {4,12}name|description): $", before, re.M) or not raw or pieces(raw)[1]:
                        continue
                elif folder == "Saldima" and depth == 0 and VIEWS.search(before) and is_text(raw):
                    if pieces(raw)[1]:
                        wrong.append(f"{name}:{line}: a text with values in it goes through say(\"...\")")
                elif folder in ("Saldima", "SaldimaPresentation") and is_text(raw) and not is_known(name, raw):
                    wrong.append(f"{name}:{line}: not translated: say(\"{raw[:60]}\")")
                    continue
                else:
                    continue
                about = re.match(r', about: "([^"]+)"\)', source[end:end + 60])
                keys.setdefault(key(raw) + (f" ({about.group(1)})" if about else ""), f"{name}:{line}")
                if about:
                    english[key(raw) + f" ({about.group(1)})"] = key(raw)
    for text in questions().values():
        keys.setdefault(text, "project.yml")
    return keys, wrong


def questions():
    """What Info.plist says about each permission: "NSCameraUsageDescription" and its English."""
    return dict(re.findall(r"^ +(NS\w+UsageDescription): (.+)$", (ROOT / "project.yml").read_text(encoding="utf-8"), re.M))


def asked(catalog):
    """The catalog for Info.plist."""
    found = {}
    for name, text in sorted(questions().items()):
        there = catalog["strings"].get(text, {}).get("localizations", {})
        found[name] = {"extractionState": "manual", "localizations": {
            "en": {"stringUnit": {"state": "translated", "value": text}}, **dict(sorted(there.items()))}}
    return dump({"sourceLanguage": "en", "strings": found, "version": "1.0"})


def dump(catalog):
    return json.dumps(catalog, ensure_ascii=False, indent=1) + "\n"


def is_known(name, raw):
    """English on purpose: scripts/words-kept.txt has a file and the start of the text, or a whole file."""
    file = pathlib.Path(name).name
    return any(one == file and raw.replace("\n", "\\n").startswith(start) for one, start in KEPT)


# The English of a text whose key says more: "Open (invoices)".
english = {}

KEPT = [
    (line.split("|", 1) + [""])[:2] for line in (ROOT / "scripts/words-kept.txt").read_text(encoding="utf-8").splitlines()
    if line and not line.startswith("#")]


def marks(text):
    """What is put into a text, however it is ordered."""
    plain, numbered = text.replace("%%", ""), []
    for index, (place, kind) in enumerate(re.findall(r"%(?:(\d+)\$)?(@|lld)", plain)):
        numbered.append((int(place) if place else index + 1, kind))
    return sorted(numbered)


def values(entry, language):
    here = entry.get("localizations", {}).get(language)
    if not here:
        return {}
    if "stringUnit" in here:
        return {"": here["stringUnit"]["value"]}
    return {form: one["stringUnit"]["value"] for form, one in here["variations"]["plural"].items()}


def load():
    return json.loads(CATALOG.read_text(encoding="utf-8")) if CATALOG.exists() else {"sourceLanguage": "en", "strings": {}, "version": "1.0"}


def save(catalog):
    catalog["strings"] = dict(sorted(catalog["strings"].items()))
    CATALOG.write_text(dump(catalog), encoding="utf-8")
    QUESTIONS.write_text(asked(catalog), encoding="utf-8")


def languages(catalog):
    return sorted({one for entry in catalog["strings"].values() for one in entry.get("localizations", {}) if one != "en"})


def check(catalog, keys, wrong):
    known = catalog["strings"]
    wrong += [f"{keys[one]}: not in the catalog, run scripts/words.py update: {one!r}" for one in keys if one not in known]
    wrong += [f"no longer in the app, run scripts/words.py update: {one!r}" for one in known if one not in keys]
    if not QUESTIONS.exists() or QUESTIONS.read_text(encoding="utf-8") != asked(catalog):
        wrong.append(f"{QUESTIONS.name} is old, run scripts/words.py update")
    for language in languages(catalog):
        for one, entry in known.items():
            texts = values(entry, language)
            if not texts:
                wrong.append(f"{language}: no translation of {one!r}")
            forms = FORMS.get(language, ["one", "other"])
            if texts and "" not in texts and sorted(texts) != sorted(forms):
                wrong.append(f"{language}: needs the forms {', '.join(forms)}: {one!r}")
            for form, text in texts.items():
                # The number of a list that somebody filled in.
                if re.match(r"\d+\|", text):
                    wrong.append(f"{language}: begins with the number of a list: {text!r}")
                # "one" may do without its number: "a page".
                if marks(text) != marks(one) and not (form in ("zero", "one", "two") and set(marks(text)) < set(marks(one)) and len(marks(one)) == 1):
                    wrong.append(f"{language}: other values than in English: {text!r}")
    return wrong


def main(command="check", language=None, file=None):
    catalog = load()
    keys, wrong = in_code()
    if command == "check":
        wrong = check(catalog, keys, wrong)
        print("\n".join(wrong) or f"{len(keys)} texts, {len(languages(catalog))} translations: complete")
        sys.exit(bool(wrong))
    if command == "update":
        old = catalog["strings"]
        catalog["strings"] = {one: old.get(one, {"extractionState": "manual"}) for one in keys}
        for one, text in english.items():
            catalog["strings"][one].setdefault("localizations", {})["en"] = {"stringUnit": {"state": "translated", "value": text}}
        save(catalog)
    numbered = list(enumerate((one for one in sorted(keys) if not language or not values(catalog["strings"].get(one, {}), language)), 1))
    if command == "list":
        for number, one in numbered:
            print(f"{number}|{one}".replace("\n", "\\n"))
    if command == "add":
        found = {}
        number = 1
        for line in open(file, encoding="utf-8"):
            text = line.rstrip("\n")
            if re.fullmatch(r"#\d+", text):
                if int(text[1:]) != number:
                    sys.exit(f"{text} is line {number}")
                continue
            forms = text.replace("\\n", "\n").split("\u00a6")
            names = FORMS.get(language, ["one", "other"]) if len(forms) > 1 else [""]
            if len(forms) != len(names):
                sys.exit(f"line {number} needs {len(names)} forms: {text}")
            found[number] = dict(zip(names, forms))
            number += 1

        def unit(text):
            return {"stringUnit": {"state": "translated", "value": text}}
        for number, one in numbered:
            if texts := found.get(number):
                catalog["strings"][one].setdefault("localizations", {})[language] = (
                    unit(texts[""]) if "" in texts else {"variations": {"plural": {form: unit(text) for form, text in texts.items()}}})
        if len(found) != len(numbered):
            sys.exit(f"{len(found)} lines for {len(numbered)} texts")
        save(catalog)


main(*sys.argv[1:])
