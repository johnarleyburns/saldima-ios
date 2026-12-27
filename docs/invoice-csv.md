<!-- SPDX-License-Identifier: AGPL-3.0-only -->
# Invoices and bills as CSV

One row for each line of an invoice. Rows with the same `id` are one invoice; what is said about the whole
invoice needs to be on its first row only. UTF-8, comma or semicolon, quotes doubled inside quotes.

| Column | Meaning | Needed |
| --- | --- | --- |
| `id` | invoice number | on every row |
| `owner_name` | customer's name (vendor's for bills). Added to the book if it is new | this or `owner_id` |
| `owner_id` | customer's number in the book | |
| `email` | used only for a new customer | |
| `date_opened` | invoice date, `YYYY-MM-DD` | yes |
| `billing_id`, `notes` | reference and notes | |
| `date`, `desc`, `action` | the line's own day, text and unit | |
| `quantity` | 1 if empty, up to six decimals | |
| `price` | for one, before tax, up to six decimals | on every row |
| `account` | `Income:Fees`. The app asks once for lines whose account is not in the book | |
| `discount`, `disc_type`, `disc_how` | `10%`, or `10` with the type `%` or `VALUE`. The order is `>` (tax after the discount), `=` or `<` | |
| `taxable`, `tax_table`, `taxincluded` | `Y` and the name of a sales tax that is in the book. `Y` if the price has it in it | |
| `date_posted`, `due_date` | with `date_posted`, the app proposes to post it. Not on the cash basis, where only a payment posts one | |

Without headings, the file must have GnuCash's own 22 columns in their order: id, date_opened, owner_id,
billing_id, notes, date, desc, action, account, quantity, price, disc_type, disc_how, discount, taxable,
taxincluded, tax_table, date_posted, due_date, account_posted, memo_posted, accu_splits.

Importing the same file again adds nothing. A draft that changed in the file is changed in the book; a posted
invoice is never touched.
