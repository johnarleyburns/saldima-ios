#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""What desktop GnuCash answers to report files, by running it, into Fixtures/answers.

    scripts/report-file-answers.py FOLDER [command …]

FOLDER is an empty folder that GnuCash may use as its home. The command starts a program there and can be more than one
word, such as "chroot /somewhere"; FOLDER is then the path inside, and ROOT=/somewhere says what comes before it.

Each line of Fixtures/scheme/book.scm, currency.scm, trade.scm and budget.scm is one question, answered in
Fixtures/answers/report-words.json, report-currencies.json, report-trade.json and report-budgets.json. Each report in
Fixtures/scheme/pages gets its page into Fixtures/answers/report-pages."""
import datetime, json, os, pathlib, re, shutil, subprocess, sys

root = pathlib.Path(__file__).resolve().parent.parent
inside, command = sys.argv[1], sys.argv[2:]
home = pathlib.Path(os.environ.get("ROOT", "") + inside)
book = root / "Fixtures/books/ledger-desktop.gnucash"


def run(text, name):
    """The page of one report."""
    (home / "gnucash").mkdir(parents=True, exist_ok=True)
    (home / "gnucash/mine.scm").write_text(text)
    (home / "gnucash/config-user.scm").write_text('(load "%s/gnucash/mine.scm")' % inside)
    shutil.copy(book, home / "book.gnucash")
    for old in list(home.glob("*.LCK")) + list(home.glob("out.*")): old.unlink()
    env = ["/usr/bin/env", "HOME=" + inside, "XDG_RUNTIME_DIR=" + inside, "XDG_DATA_HOME=" + inside, "XDG_CONFIG_HOME=" + inside, "TZ=UTC", "LANG=C.UTF-8", "GSETTINGS_BACKEND=memory"]
    done = subprocess.run(command + env + ["gnucash-cli", "--report", "run", "--name", name, "--output-file", inside + "/out.html", inside + "/book.gnucash"], capture_output=True, text=True, timeout=300)
    if not (home / "out.html").exists(): sys.exit(done.stdout + done.stderr)
    return (home / "out.html").read_text()


asking = """(define-module (gnucash report mine))
(use-modules (gnucash engine) (gnucash utilities) (gnucash core-utils) (gnucash app-utils) (gnucash report))
(use-modules (srfi srfi-1) (ice-9 format))
(define here (current-module))
(define (answer-all obj)
  (call-with-output-file "%s/out.txt" (lambda (port)
    (define (answer text)
      (write (catch #t (lambda () (call-with-output-string (lambda (p) (write (eval (call-with-input-string text read) here) p))))
               (lambda (key . args) (string-append "error: " (symbol->string key)))) port)
      (newline port))
%s))
  (gnc:make-html-document))
(gnc:define-report 'version 1 'name "Answers" 'report-guid "5a1d1ba0000000000000000000000009" 'options-generator gnc-new-optiondb 'renderer answer-all)
"""
for questions, name, about in [("book", "report-words", "ledger-desktop"), ("currency", "report-currencies", "currency-desktop"),
                               ("trade", "report-trade", "business-desktop"), ("budget", "report-budgets", "budget-desktop")]:
    book = root / ("Fixtures/books/%s.gnucash" % about)
    lines = [line for line in (root / ("Fixtures/scheme/%s.scm" % questions)).read_text().split("\n") if line and not line.startswith(";;")]
    run(asking % (inside, "\n".join("    (answer %s)" % json.dumps(line, ensure_ascii=False) for line in lines)), "Answers")
    answers = [json.loads(line) for line in (home / "out.txt").read_text().split("\n") if line]
    if len(answers) != len(lines): sys.exit("%d answers to %d lines" % (len(answers), len(lines)))
    found = {"book": about, "day": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d"), "answers": [{"line": line, "answer": answer} for line, answer in zip(lines, answers)]}
    (root / ("Fixtures/answers/%s.json" % name)).write_text(json.dumps(found, ensure_ascii=False, indent=1) + "\n")
    print(questions, len(lines))

book = root / "Fixtures/books/ledger-desktop.gnucash"
pages = root / "Fixtures/answers/report-pages"
pages.mkdir(exist_ok=True)
for file in sorted((root / "Fixtures/scheme/pages").glob("*.scm")):
    text = file.read_text()
    page = run(text, re.search(r"""'name "([^"]+)\"""", text).group(1))
    (pages / (file.stem + ".html")).write_text(re.search(r"<body[^>]*>(.*)</body>", page, re.S).group(1).strip() + "\n")
    print(file.stem)
