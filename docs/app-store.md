<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# App Store submission pack

Everything to paste into App Store Connect. Lengths are checked by `scripts/check-app-store.sh`.
Prices are never written here: Apple shows them, and they don't belong in this text.

## Before you can submit

These have to be true first. The order is in the web repo's `docs/companion/OWNER-TASKS.md`.

- [ ] Paid Apps agreement, bank and tax forms are active (O4).
- [ ] Both subscriptions exist, and the In-App Purchase key is on the server (O5).
- [ ] The Subscribe screen is built and tested (I5.3). It waits for O5.
- [ ] Sign-up mail comes from an `@saldima.com` address (O3).
- [ ] Switched on, in this order: `APPLE_BILLING`, `ACCOUNT_DELETION`, `APP_SIGNUP` (O6).
      Apple requires deletion in the app wherever an account can be created in it (5.1.1(v)).
- [ ] The accessibility check on a phone is done (I6.1).
- [ ] iPhone only, or iPad too? See "Screenshots".
- [ ] `MARKETING_VERSION` in `project.yml` is `1.0.0`.

## Name and text

**Name** (30)

```text name
Saldima: Small Business Books
```

**Subtitle** (30)

```text subtitle
Accounts, bank and receipts
```

**Promotional text** (170)

```text promotional
See what you have, what you owe and what you earned this year. Check the bank, sort new transactions and photograph receipts, all behind Face ID.
```

**Keywords** (100)

```text keywords
bookkeeping,accounting,ledger,receipt,scanner,expense,profit,balance sheet,reconcile,tax,freelance
```

**Description** (4000)

```text description
Saldima keeps the books of a small business, and puts them on your iPhone.

Open it with Face ID and you see a short balance sheet and this year's income statement. No dashboard to decode.

CHECK THE BANK
Bring in new transactions with one tap. Saldima suggests a category from what you did before, and spots the ones that are in your book already. You confirm, change, match or skip. Nothing is recorded until you say so.

SNAP RECEIPTS
Photograph a receipt and Saldima reads the total, the date and the shop on your iPhone. If the purchase is in your book already, attach the photo to it instead of entering it twice.

REAL ACCOUNTING UNDERNEATH
Saldima is double-entry bookkeeping. Invoices, bills, budgets, reconciliation and full reports are on saldima.com, in the same book, with the same subscription. You can keep several companies in one account.

ASK YOUR ASSISTANT
If you use ChatGPT or Claude, you can connect Saldima there and ask about your books in plain words. It is up to you: Saldima sends nothing to an assistant by itself.

YOUR BOOK STAYS YOURS
Download it any time as a file that is compatible with GnuCash, even after you cancel. No ads, no tracking, no analytics. The source code is public.

GOOD TO KNOW
- Saldima needs a subscription, which renews until you cancel it in your Apple Account settings.
- Bank connections use SimpleFIN Bridge, a separate paid service that you sign up for yourself. It can read transactions. It cannot move money.
- Saldima is a bookkeeping tool. It does not give tax, legal or investment advice.

Terms: https://saldima.com/terms
Privacy: https://saldima.com/privacy

Saldima is not affiliated with the GnuCash project, OpenAI or Anthropic.
```

**What's new** (4000)

```text whatsnew
The first version of Saldima for iPhone.
```

| Field | Value |
| --- | --- |
| Primary category | Business |
| Secondary category | Finance |
| Age rating | Answer "None" and "No" throughout, which gives the lowest rating. The terms ask for 18 |
| Privacy policy | `https://saldima.com/privacy` |
| Support | `https://saldima.com/guide` |
| Marketing | `https://saldima.com` |
| Copyright | 2026 John Arley Burns |
| Content rights | Contains no third-party content |
| Encryption | Already answered in the build: only what Apple exempts |
| Licence agreement | Apple's standard one. Our terms are linked in the description |

## Subscriptions

One group, `Saldima`. Turn on Billing Grace Period.

| | Yearly | Monthly |
| --- | --- | --- |
| Product id | `guru.parso.saldima.yearly` | `guru.parso.saldima.monthly` |
| Duration | 1 year | 1 month |
| Level | 1 | 1 |
| Display name | Saldima, yearly | Saldima, monthly |
| Description | Every feature, on iPhone and the web | Every feature, on iPhone and the web |
| Family Sharing | Off | Off |

The ids must be exactly these: the server refuses any other. Each needs a screenshot of the
Subscribe screen for review, which I5.3 provides.

## App Privacy answers

Must match `Saldima/Resources/PrivacyInfo.xcprivacy` and `https://saldima.com/privacy`.

"Do you or your third-party partners collect data from this app?" **Yes.** "Used to track you?" **No**
for every type. Linked to the person: **yes** for every type. Purpose: **App Functionality** only.

| Type | What it is here |
| --- | --- |
| Contact info: name, email address | The account |
| Identifiers: user ID | The account |
| Financial info: other financial info | The books, and bank transactions |
| User content: photos or videos | Receipt photos |
| User content: other user content | Names, notes and descriptions in the books |
| Purchases: purchase history | The state of the subscription |

Not collected: location, contacts, browsing or search history, usage data, diagnostics, device ID,
card or bank account numbers.

## Notes for the reviewer

The owner types the demo sign-in into App Store Connect. **Never write it here.**

```text notes
Saldima is a bookkeeping tool for small businesses, like a paper ledger. It is not a bank, a broker or a payment service. It holds no money, moves none, and gives no financial advice.

SIGNING IN
Please use the demo account given above. The page that opens is our own sign-in. Enter the email and password, and leave the 6-digit code empty: the demo account does not need it. The iPhone needs a passcode, because the app opens with Face ID or the passcode.

WHAT TO TRY
1. Accounts: a balance sheet and an income statement. "Show all accounts" opens the list. Tap an account, then a transaction.
2. Review: transactions from the bank that wait for a decision. Confirm one, or skip it and undo.
3. Receipts: tap +, and scan any printed receipt or choose a photo. The text is read on the device.
4. The sparkle on a transaction hands a question to ChatGPT or Claude, if the person has it. We send nothing to them: the link holds the typed question and a reference number, and the screen says so before anything opens.

CREATING AND DELETING AN ACCOUNT
"Create account" on the first screen makes a new one with an email address and a passkey. To delete it: Settings, Delete account. The shared demo account itself cannot be deleted, so please create one to test this.

SUBSCRIPTION
The app and saldima.com are one service with one subscription. It can be bought in the app. People who subscribed on the web can sign in and use it here.

BANKS
Connecting a bank goes through SimpleFIN Bridge (https://bridge.simplefin.org), which the customer signs up for. The access is read-only. The demo account has sample transactions, so no bank is needed.
```

**What a reviewer may object to**

- *5.1.1(ix), apps in regulated fields should come from a company.* Bookkeeping isn't a regulated
  service, and the notes say so. If the developer account is a personal one and Apple insists, the
  way out is to move it to a company account.
- *3.1.3(b), a subscription bought elsewhere.* Allowed, because the same one is sold in the app.
- *2.1, everything must work during the review.* Don't switch flags or deploy big changes then.
- *Demo data.* Before submitting, sign in with the demo account in the app itself, and check that it
  opens, has transactions waiting in Review, and has at least one receipt.

## Screenshots

1 to 10, PNG or JPEG without transparency. One set of the 6.9-inch size is enough for every iPhone:
1320 × 2868. While the app also supports iPad, one set at 2064 × 2752 is required too.

Take them with the demo book, never a real one. In this order:

1. Accounts, with both statements. *Your numbers at a glance*
2. Review, with a suggestion and a match. *New bank transactions, sorted in taps*
3. New receipt, filled in from a photo. *Snap a receipt, skip the typing*
4. A transaction with its receipt. *Every receipt where it belongs*
5. All accounts, open. *Real accounting underneath*
6. Ask about this. *Ask ChatGPT or Claude*

## After approval

Release by hand, not automatically. First install it from the store on a phone that never had
Saldima, make an account, subscribe, and see the book open.
