<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Foundation Models PDF-statement extraction experiment (throwaway)

**This is a feasibility experiment, not shipped code.** It lives on branch
`experiment/foundation-models-pdf-extraction` and is not intended to be
merged to `main`. It exists to answer one question empirically: can
Apple's on-device **Foundation Models framework** (`import FoundationModels`,
`LanguageModelSession`, `@Generable`/`@Guide` guided generation) extract
transactions from a bank/credit-card statement PDF meaningfully better than
the regex/heuristic parser this repo removed (which, on a real statement
with dozens of transactions, only ever extracted one row)?

It is a wholly separate Swift package (its own `Package.swift`) so it can
never be linked into the shipped `Saldima` app target, and a separate
GitHub Actions workflow (`.github/workflows/foundation-models-experiment.yml`)
that only runs on push to this branch or manually.

## What it does

1. Generates two **synthetic but real-data-informed** multi-page statement
   PDFs at run time (`PDFRenderer.swift`, using Core Graphics' native PDF
   context -- plain text, no bank logos/branding, nothing committed to
   the repo).
2. Extracts each page's text with `PDFKit`'s `PDFDocument`/`PDFPage.string`
   (`TextExtraction.swift` -- written inline for this experiment rather
   than depending on the main app target's own PDF-extraction file, which
   was being removed/replaced on a different branch in parallel).
3. Checks `SystemLanguageModel.default.availability` and prints the exact
   value. If unavailable, that *is* the result -- the script exits 0 and
   says so, rather than failing the job.
4. If available, feeds each page's extracted text to a
   `LanguageModelSession`, asking it to extract transactions into a
   `@Generable` `ExtractionResult` (`ExtractionSchema.swift`) -- this is
   the guided-generation API: a plain Swift struct the model's output is
   constrained to match, not free text we then have to parse ourselves.
5. Scores the result against the ground truth we built the PDF from
   (`Fidelity.swift`) and prints real counts -- correct / wrong amount /
   missed / hallucinated-extra rows -- **separately for the checking
   statement and the credit-card statement**, not merged into one number.

## Data provenance (read this before trusting the numbers)

The owner asked for **real, officially-published sample statements**
rather than fully-invented data, with these constraints: only a bank/card
issuer's own "sample statement" page, no third-party mockups, no real
customer data, and no bank-branded files committed to the repo.

A real, substantial search was made for actual downloadable sample-statement
PDFs (bank help-center pages across Bank of America, Wells Fargo, Chase,
Capital One, Discover, Citi, PNC, US Bank; DuckDuckGo, Bing and Mojeek
search; each bank's own sitemap.xml). Every major bank issues its own
illustrative "how to read your statement" page, but **none of them
publish a downloadable multi-page PDF with dozens of line items** --
they publish a single annotated image of one representative page. Two
good ones were found and used as the real source of truth for header
fields and the first several transaction rows of each document:

- **Credit card**: Discover's own "How to Read a Credit Card Statement"
  page
  (`discover.com/credit-cards/card-smarts/how-to-read-a-credit-card-statement.html`,
  served via Capital One's CMS since Discover merged into Capital One)
  embeds a full rendered sample statement page, "Page 3 of 8", account
  "DISCOVER IT CARD ENDING IN 0353". All of its header figures (previous
  balance, payments/credits, purchases, new balance, credit line,
  minimum payment, due date) and its 7 transaction rows (3
  payments/credits, 4 purchases, including two near-identical same-day
  Disneyland purchases -- a real near-duplicate stress test) are
  transcribed verbatim into `SampleStatements.creditCard()`, each marked
  `verbatimFromRealSource: true`.
- **Checking/bank account**: PNC's own published annotated "Bank
  Statement" diagram, linked from
  `pnc.com/insights/personal-finance/spend/what-is-a-bank-statement-why-it-is-still-important.html`.
  Its header fields (account number placeholder, balance summary,
  transaction summary, interest summary, statement period) and its first
  3 "Activity Detail" rows (before the real diagram is cut off with
  "Transactions continued on back") are transcribed verbatim into
  `SampleStatements.checking()`, each marked `verbatimFromRealSource: true`.
  One of those 3 real rows (`01/09 Grocery store -125.30`) is genuinely
  printed with a negative amount under PNC's own "Deposits and Other
  Additions" heading in the source -- kept verbatim as a real
  messiness quirk, not a transcription error.

Both documents are then **extended** with additional rows, in the same
real column style/format, to reach a realistic "dozens of transactions"
multi-page statement -- every extended row is marked
`verbatimFromRealSource: false` in `SampleStatements.swift` and
`sourceNote` says so. The extension is also where the task's requested
messiness quirks live deliberately: multi-line wrapped descriptions,
mixed date formats (`09/05` vs `Sep 15, 2024` vs `Jan 19, 2025`), a few
parenthesized negative amounts, and -- the single most important stress
test per the task -- a **running-balance column** on the checking
statement, rendered with each row's text operators emitted in
reverse-of-reading-order to simulate the worst-case PDF table layout that
broke the old "first amount token wins" regex heuristic.

No bank-branded PDF or image was downloaded into this repo. The reference
images used to transcribe the real data above were fetched to a local
`/tmp` scratch directory during research and were never committed; only
the real *factual* transaction data (dates, merchant names, amounts) was
reused, rendered into a plain, unbranded layout generated by this
package's own code.

## What actually happened in CI

Run on a GitHub-hosted `macos-26` (Apple Silicon) runner:
https://github.com/johnarleyburns/saldima-ios/actions/runs/46351600619

```
SystemLanguageModel.default.availability = unavailable(FoundationModels.SystemLanguageModel.Availability.UnavailableReason.deviceNotEligible)

RESULT: FoundationModels is NOT available in this environment.
```

**FoundationModels did not run.** Not "Apple Intelligence isn't enabled"
(`.appleIntelligenceNotEnabled`) and not "the model is still downloading"
(`.modelNotReady`) -- the specific reason is `.deviceNotEligible`, i.e.
Apple's own eligibility check rejects the hardware itself. The runner's own
job log shows why: GitHub's hosted macOS image reports its kernel as
`RELEASE_ARM64_VMAPPLE` -- it is a *virtualized* Apple Silicon Mac, not
physical hardware. That strongly suggests this is a fundamental limitation
of any virtualized macOS CI runner, GitHub-hosted or otherwise, rather than
a configuration problem fixable with a different hosted-runner tier: Apple
Intelligence's device-eligibility check appears to require genuine
physical Apple Silicon hardware attestation that a VM cannot present. A
*self-hosted* runner on a real, physically-owned Apple Silicon Mac with
Apple Intelligence already enabled by a signed-in user might well pass this
check -- that was not testable here and remains the open question for
anyone pursuing this further.

The `check-large-runner-availability` job (`runs-on: macos-26-xlarge`) also
ran successfully, confirming larger/xlarge hosted runners *are* reachable
from this personal (non-organization) GitHub account -- contrary to the
common assumption that they're an org/enterprise-only feature, a personal
account with a payment method and spending limit configured can use them
too. For what it's worth, the "xlarge" runner that was actually scheduled
reported the same `macos-26-arm64` image, 5 CPUs and ~14 GB RAM as the
standard job -- it did not appear to get meaningfully more resources, so it
made no difference here regardless.

## Running it

```sh
cd scripts/experiments/foundation-models-pdf
swift run
```

Requires Xcode 27 / macOS 26+ on Apple Silicon with Apple Intelligence
enabled; see the workflow file and the branch's PR description for what
actually happened when this ran in GitHub Actions CI.
