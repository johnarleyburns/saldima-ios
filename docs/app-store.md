<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# App Store submission pack

Everything for App Store Connect. The app is submitted when `docs/PLAN.md` is finished, not before.

## Texts

`marketing/texts` has the words in every language, and `python3 scripts/build-marketing.py out` writes
`out/app-store/<locale>.json` for each App Store locale: name, subtitle, promotional text, keywords,
description and addresses. CI checks the lengths.

| Field | Value |
| --- | --- |
| Primary category | Business |
| Secondary category | Finance |
| Price | Free, no in-app purchase in this version |
| Age rating | Answer "None" and "No" throughout, which gives the lowest rating |
| Privacy policy | `https://johnarleyburns.github.io/saldima-ios/privacy.html` |
| Support | `https://github.com/johnarleyburns/saldima-ios/issues` |
| Marketing | `https://johnarleyburns.github.io/saldima-ios/` |
| Copyright | 2026 John Arley Burns |
| Content rights | Contains no third-party content |
| Encryption | Already answered in the build: only what Apple exempts |
| Licence agreement | Apple's standard one |

## App Privacy answers

Must match `Saldima/Resources/PrivacyInfo.xcprivacy` and `site/privacy.html`.

"Do you or your third-party partners collect data from this app?" **No.** Books, receipts and bank
transactions stay on the phone. A bank refresh goes straight from the phone to the service that the
person chose, an assistant gets something only with the person's own key, after a question, and
Alpha Vantage gets the symbols of shares and currencies only with the person's own key, on a tap. Read
Apple's definition of "collect" once more before submitting: it covers what a partner of ours keeps,
and these services are the person's, not ours.

## Notes for the reviewer

```text notes
Saldima is a bookkeeping tool for small businesses, like a paper ledger. It is not a bank, a broker or a payment service. It holds no money, moves none, and gives no financial advice.

There is no account and nothing to sign in to. The iPhone needs a passcode, because the app opens with Face ID or the passcode. On the first screen, choose the demo book to see a year of made-up entries.

WHAT TO TRY
1. Accounts: a balance sheet and this year's profit. Tap either for the full statement, or "Show all accounts".
2. The + button: enter an expense, an income or a transfer.
3. Settings, Invoices and bills: write an invoice and record a payment.
4. Receipts: tap + and photograph any printed receipt. The text is read on the device.

BANKS
Linking a bank goes through a service such as SimpleFIN Bridge (https://bridge.simplefin.org), which the customer signs up for. The access is read-only. Banks in Germany are asked directly over FinTS, the open standard of the German banks, for which the app is registered with the Deutsche Kreditwirtschaft. There, a customer can also write a transfer from their own account. The bank checks the payee and carries it out after the customer confirmed it with the bank (TAN or the bank's app). Saldima never holds money and takes no fee. Statements can also be imported as files, so no bank is needed to try the app.

ASSISTANTS
Optional. A person can enter their own key for Claude, OpenAI or OpenCode. The app says what will be sent and asks before the first time. Without a key nothing is sent anywhere.

SOURCE CODE
The app is open source under the AGPL-3.0, and all of its copyright belongs to the submitter.
```

## Screenshots

1 to 10 for each device size, without transparency. The app supports iPad, so both sizes are needed:
1320 x 2868 (6.9-inch iPhone) and 2064 x 2752 (13-inch iPad). The `screenshots` workflow takes eight of
each in light and in dark with a made-up studio's book (`ShowcaseBook`), never a real one, and
`marketing/screenshots` keeps them. In this order: accounts, review, invoices, balance sheet, income
statement, register, one invoice, all accounts. They are in English, like the app.

## After approval

Release by hand, not automatically. First install it from the store on a phone that never had Saldima.
