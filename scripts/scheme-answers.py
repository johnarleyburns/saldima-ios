#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""What Guile 3 answers to each line of Fixtures/scheme/language.scm, into Fixtures/answers/scheme.json.

    scripts/scheme-answers.py [guile …]

The command that starts Guile can be more than one word, such as "chroot /somewhere guile"."""
import json, pathlib, subprocess, sys

root = pathlib.Path(__file__).resolve().parent.parent
lines = [line for line in (root / "Fixtures/scheme/language.scm").read_text().split("\n") if line and not line.startswith(";;")]
start = """
(use-modules (srfi srfi-1) (srfi srfi-2) (srfi srfi-8) (srfi srfi-9) (srfi srfi-11) (srfi srfi-26) (srfi srfi-43) (ice-9 format) (ice-9 match) (ice-9 exceptions)
  ((rnrs base) #:select (assert)) ((scheme base) #:select (error-object-message guard vector-append vector-map)))
(define (answer text)
  (let ((value (catch #t (lambda () (call-with-output-string (lambda (p) (write (eval (call-with-input-string text read) (current-module)) p))))
                 (lambda (key . args) (string-append "error: " (symbol->string key))))))
    (write value) (newline)))
"""
program = start + "\n".join("(answer %s)" % json.dumps(line, ensure_ascii=False) for line in lines)
run = subprocess.run((sys.argv[1:] or ["guile"]) + ["--no-auto-compile", "-c", "(let loop ((x (read))) (unless (eof-object? x) (eval x (current-module)) (loop (read))))"], input=program, capture_output=True, text=True)
answers = [json.loads(line) for line in run.stdout.split("\n") if line]
if len(answers) != len(lines): sys.exit("%d answers to %d lines\n%s" % (len(answers), len(lines), run.stderr[-3000:]))
(root / "Fixtures/answers/scheme.json").write_text(json.dumps(dict(zip(lines, answers)), ensure_ascii=False, indent=1) + "\n")
print(len(lines))
