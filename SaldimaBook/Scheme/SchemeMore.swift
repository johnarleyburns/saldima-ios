// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
import SaldimaCore

/// More words for report files: rarely used by what comes with GnuCash, but by what people wrote themselves.
/// Each does what the program answers (Fixtures/scheme/book.scm).
struct SchemeMore {
    let desk: SchemeDesk
    let machine: SchemeMachine

    func add() {
        accounts()
        entries()
        others()
    }

    private func accounts() {
        let desk = desk, library = SchemeLibrary(desk: desk, machine: machine)
        func ask(_ name: String, _ answer: @escaping (SchemeAccount) throws -> SchemeValue) { library.ask(name, SchemeAccount.self, answer) }
        ask("xaccAccountGetSplits") { .list($0.splits.map(SchemeValue.thing)) }
        for name in ["NonStdSCU", "ReconcileChildrenStatus", "IncludeSubAccountBalances", "SortReversed", "AppendText", "AutoInterest", "IsOpeningBalance"] { ask("xaccAccountGet" + name) { _ in .bool(false) } }
        for name in ["SortOrder", "Filter", "LastNum", "OnlineID"] { ask("xaccAccountGet" + name) { _ in .text("") } }
        ask("xaccAccountGetCommoditySCUi") { .int(desk.commodity($0.row.commodity).fraction) }
        ask("xaccAccountGetDescendantPlaceholder") { .int($0.row.isPlaceholder ? 1 : $0.descendants.contains(where: \.row.isPlaceholder) ? 2 : 0) }
        ask("xaccAccountGetProjectedMinimumBalance") { account in
            // The least from now on.
            let today = SchemeDates.end(desk.book.now)
            var least = SchemeLibrary.last(account, today)?.balance(.all) ?? .int(0)
            for split in account.splits.reversed() {
                if split.entry.posted <= today { break }
                let balance = split.balance(.all)
                if try SchemeNumbers.compare(balance, least, "minimum") == -1 { least = balance }
            }
            return least
        }
        ask("gnc-account-and-descendants-empty") { account in .bool(([account] + account.descendants).allSatisfy(\.splits.isEmpty)) }
        ask("gnc-account-get-earliest-date") { .int($0.splits.first?.entry.posted ?? Int.max) }
        ask("gnc-account-get-currency-or-parent") { account in
            .thing(desk.commodity((account.path.reversed().first { desk.commodity($0.row.commodity).isCurrency } ?? account).row.commodity))
        }
        machine.define("gnc-account-child-index", 2, 2) { values, _ in
            let account = try SchemeLibrary.thing(values[0], SchemeAccount.self, "gnc-account-child-index"), child = try SchemeLibrary.thing(values[1], SchemeAccount.self, "gnc-account-child-index")
            return .int(account.unsorted.firstIndex { $0 === child } ?? -1)
        }
        let kinds = [("Deposit", "Withdrawal"), ("Receive", "Spend"), ("Increase", "Decrease"), ("Payment", "Charge"), ("Decrease", "Increase"), ("Buy", "Sell"), ("Buy", "Sell"), ("Buy", "Sell"),
                     ("Charge", "Income"), ("Expense", "Rebate"), ("Decrease", "Increase"), ("Invoice", "Payment"), ("Payment", "Bill")]
        machine.define("gnc-account-get-debit-string", 1, 1) { values, _ in
            let place = try SchemeBuiltins.int(values[0], "gnc-account-get-debit-string")
            return .text(kinds.indices.contains(place) ? kinds[place].0 : "Debit")
        }
        machine.define("gnc-account-get-credit-string", 1, 1) { values, _ in
            let place = try SchemeBuiltins.int(values[0], "gnc-account-get-credit-string")
            return .text(kinds.indices.contains(place) ? kinds[place].1 : "Credit")
        }
        machine.define("xaccAccountIsEquityType", 1, 1) { values, _ in .bool(try SchemeBuiltins.int(values[0], "xaccAccountIsEquityType") == 10) }
        machine.define("xaccAccountStringToEnum", 1, 1) { values, _ in
            let text = try SchemeBuiltins.string(values[0], "xaccAccountStringToEnum").text
            return .int(SchemeDesk.types.firstIndex(of: text) ?? -1)
        }

        /// Of one account, and with `isDeep` also of those in it, of the same currency: for another one the exchange functions are there.
        func balance(_ account: SchemeAccount, _ isDeep: Bool, _ time: Int, _ kind: SchemeAccount.Balance) throws -> SchemeValue {
            try ([account] + (isDeep ? account.descendants : [])).filter { $0.row.commodity == account.row.commodity }
                .reduce(.int(0)) { try SchemeNumbers.work(.add, $0, SchemeLibrary.last($1, time)?.balance(kind) ?? .int(0), "balance") }
        }
        for (name, kind) in [("xaccAccountGetBalanceChangeForPeriod", SchemeAccount.Balance.all), ("xaccAccountGetNoclosingBalanceChangeForPeriod", .withoutClosing)] {
            machine.define(name, 4, 4) { values, _ in
                let account = try SchemeLibrary.thing(values[0], SchemeAccount.self, name), from = try SchemeBuiltins.int(values[1], name), to = try SchemeBuiltins.int(values[2], name)
                return try SchemeNumbers.work(.subtract, balance(account, values[3].isTrue, to, kind), balance(account, values[3].isTrue, from, kind), name)
            }
        }
        machine.define("xaccAccountGetReconciledBalanceAsOfDate", 2, 2) { values, _ in
            let name = "xaccAccountGetReconciledBalanceAsOfDate", account = try SchemeLibrary.thing(values[0], SchemeAccount.self, name), time = try SchemeBuiltins.int(values[1], name)
            return try account.splits.filter { $0.state == "y" && $0.reconciledOn <= time }.reduce(.int(0)) { try SchemeNumbers.work(.add, $0, SchemeLibrary.value($1.amount), name) }
        }
        machine.define("xaccAccountHasAncestor", 2, 2) { values, _ in
            let account = try SchemeLibrary.thing(values[0], SchemeAccount.self, "xaccAccountHasAncestor"), other = try SchemeLibrary.thing(values[1], SchemeAccount.self, "xaccAccountHasAncestor")
            return .bool(other.isRoot || account.path.contains { $0 === other })
        }
        machine.define("xaccAccountOrder", 2, 2) { values, _ in
            let places = try values.map { value in
                let account = try SchemeLibrary.thing(value, SchemeAccount.self, "xaccAccountOrder")
                return (account.row.code, SchemeDesk.types.firstIndex(of: account.row.type) ?? -1, account.row.name, account.row.guid.description)
            }
            return .int(places[0] == places[1] ? 0 : places[0] < places[1] ? -1 : 1)
        }
        machine.define("xaccAccountEqual", 2, 3) { values, _ in
            .bool(SchemeLibrary.maybe(values[0], SchemeAccount.self)?.row.guid == SchemeLibrary.maybe(values[1], SchemeAccount.self)?.row.guid)
        }
    }

    private func entries() {
        let library = SchemeLibrary(desk: desk, machine: machine)
        func ask(_ name: String, _ answer: @escaping (SchemeEntry) throws -> SchemeValue) { library.ask(name, SchemeEntry.self, answer) }
        func sum(_ splits: [SchemeSplit], _ amount: (SchemeSplit) -> Money) throws -> SchemeValue {
            try splits.reduce(.int(0)) { try SchemeNumbers.work(.add, $0, SchemeLibrary.value(amount($1)), "sum") }
        }
        ask("xaccTransGetImbalanceValue") { try sum($0.splits, \.row.value) }
        ask("xaccTransIsBalanced") { .bool(try SchemeNumbers.compare(sum($0.splits, \.row.value), .int(0), "xaccTransIsBalanced") == 0) }
        ask("xaccTransIsOpen") { _ in .bool(false) }
        ask("xaccTransHasReconciledSplits") { .bool($0.splits.contains { $0.state == "y" }) }
        ask("xaccTransRetDateDue") { .int($0.posted) }
        func define(_ name: String, _ answer: @escaping (SchemeEntry, SchemeAccount) throws -> SchemeValue) {
            machine.define(name, 2, 2) { values, _ in try answer(SchemeLibrary.thing(values[0], SchemeEntry.self, name), SchemeLibrary.thing(values[1], SchemeAccount.self, name)) }
        }
        define("xaccTransGetAccountAmount") { entry, account in try sum(entry.splits.filter { $0.account === account }, \.amount) }
        define("xaccTransGetAccountValue") { entry, account in try sum(entry.splits.filter { $0.account === account }, \.row.value) }
        define("xaccTransGetAccountBalance") { entry, account in entry.splits.last { $0.account === account }?.balance(.all) ?? .int(0) }
        define("xaccTransFindSplitByAccount") { entry, account in SchemeLibrary.maybe(entry.splits.first { $0.account === account }) }
        machine.define("xaccTransGetSplitIndex", 2, 2) { values, _ in
            let entry = try SchemeLibrary.thing(values[0], SchemeEntry.self, "xaccTransGetSplitIndex"), split = try SchemeLibrary.thing(values[1], SchemeSplit.self, "xaccTransGetSplitIndex")
            return .int(entry.splits.firstIndex { $0 === split } ?? -1)
        }
    }

    private func others() {
        let desk = desk
        machine.define("qof-book-use-trading-accounts", 1, 1) { _, _ in .bool(desk.accounts.values.contains { $0.row.type == "TRADING" }) }
        machine.define("gnc-commodity-table-get-namespaces", 1, 1) { _, _ in .list(Set(desk.accounts.values.map(\.row.commodity.space)).sorted().map(SchemeValue.text)) }
        machine.define("gnc-pricedb-get-num-prices", 1, 1) { _, _ in .int(desk.prices.count) }
        /// Each that has a price of it, at a moment that counts, and the last of each pair.
        func latest(_ one: CommodityRef, _ time: Int) -> SchemeValue {
            var found: [CommodityRef: SchemePrice] = [:]
            for price in desk.prices where price.row.time <= time {
                if price.row.commodity == one { found[price.row.currency] = price } else if price.row.currency == one { found[price.row.commodity] = price }
            }
            return .list(found.values.sorted { ($0.row.time, $0.row.currency.id) > ($1.row.time, $1.row.currency.id) }.map(SchemeValue.thing))
        }
        machine.define("gnc-pricedb-lookup-latest-any-currency", 2, 2) { values, _ in
            try latest(SchemeLibrary.thing(values[1], SchemeCommodity.self, "gnc-pricedb-lookup-latest-any-currency").ref, .max)
        }
        machine.define("gnc-pricedb-lookup-nearest-before-any-currency-t64", 3, 3) { values, _ in
            let name = "gnc-pricedb-lookup-nearest-before-any-currency-t64"
            return try latest(SchemeLibrary.thing(values[1], SchemeCommodity.self, name).ref, SchemeBuiltins.int(values[2], name))
        }
        for name in ["gnc-log-error", "gnc-log-warn", "gnc-log-msg", "gnc-log-debug", "gnc:gui-error", "gnc:gui-warn", "gnc:gui-msg"] { machine.define(name, 1, 2) { _, _ in .unspecified } }
        machine.define("gnc-locale-name", 0, 0) { _, _ in .text(desk.locale.identifier) }
        machine.define("gnc-date-get-last-mday", 2, 2) { values, _ in
            let month = try SchemeBuiltins.int(values[0], "gnc-date-get-last-mday"), year = try SchemeBuiltins.int(values[1], "gnc-date-get-last-mday")
            guard (0...11).contains(month) else { return .int(0) }
            return .int(month == 1 ? ((year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28) : [31, 0, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month])
        }
        machine.define("gnc-sx-all-instantiate-cashflow-all", 2, 2) { values, _ in
            let name = "gnc-sx-all-instantiate-cashflow-all", from = try SchemeBuiltins.int(values[0], name), to = try SchemeBuiltins.int(values[1], name), table = SchemeTable()
            for entry in desk.book.planned {
                guard let day = SchemeDates.time(entry.day), SchemeDates.end(day) >= from, day <= to else { continue }
                for side in entry.sides {
                    let key = SchemeValue.text(side.accountGuid.description)
                    table.set(key, try SchemeNumbers.work(.add, table.find(key, .equal) ?? .int(0), SchemeLibrary.value(side.quantity ?? side.value), name), .equal)
                }
            }
            return .table(table)
        }
        for (name, value) in [("GNC-DENOM-AUTO", 0), ("GNC-DENOM-LCD", 48), ("GNC-DENOM-REDUCE", 32), ("GNC-DENOM-FIXED", 64), ("GNC-DENOM-SIGFIG", 80), ("QOF-DATE-FORMAT-ISO", 3)] { machine.define(name, .int(value)) }
    }

    static let text = #"""
        ;; Lists
        (define (gnc:list-flatten . l)
          (let loop ((l l)) (cond ((null? l) '()) ((pair? (car l)) (append (loop (car l)) (loop (cdr l)))) ((null? (car l)) (loop (cdr l))) (else (cons (car l) (loop (cdr l)))))))
        (define (gnc:substring-replace s old new)
          (let ((n (string-length old)))
            (let loop ((s s)) (let ((i (string-contains s old))) (if i (string-append (substring s 0 i) new (loop (substring s (+ i n)))) s)))))

        ;; Numbers
        (define (gnc-numeric-same a b . more) (if (= a b) 1 0))
        (define (gnc-numeric-to-string a) (number->string a))
        (define (gnc-numeric-check a) 0)
        (define (gnc-numeric-invert a) (if (= a 0) 0 (/ 1 a)))
        (define (gnc-numeric-reduce a) a)
        (define (gnc:default-html-gnc-numeric-renderer x . more) (xaccPrintAmount x (gnc-default-print-info #f)))

        ;; Of accounts
        (define (xaccAccountGetBalanceInCurrency a c deep) (%in-currency (lambda (a) (xaccAccountGetBalance a)) a c deep))
        (define (xaccAccountGetBalanceAsOfDateInCurrency a t c deep) (%in-currency (lambda (a) (xaccAccountGetBalanceAsOfDate a t)) a c deep))
        (define (xaccAccountGetPresentBalanceInCurrency a c deep) (%in-currency (lambda (a) (xaccAccountGetPresentBalance a)) a c deep))
        (define (xaccAccountGetClearedBalanceInCurrency a c deep) (%in-currency (lambda (a) (xaccAccountGetClearedBalance a)) a c deep))
        (define (xaccAccountGetReconciledBalanceInCurrency a c deep) (%in-currency (lambda (a) (xaccAccountGetReconciledBalance a)) a c deep))
        (define (%in-currency balance a c deep)
          (let ((c (if (null? c) (xaccAccountGetCommodity a) c)))
            (apply + (map (lambda (a) (let* ((own (xaccAccountGetCommodity a)) (rate (if (gnc-commodity-equiv own c) 1 (%rate own c #f))))
                                        (if rate (gnc-numeric-convert (* rate (balance a)) (gnc-commodity-get-fraction c) GNC-RND-ROUND) 0)))
                          (cons a (if deep (gnc-account-get-descendants a) '()))))))

        ;; Of pages
        (define (gnc:html-make-generic-budget-warning title)
          (gnc:html-make-generic-simple-warning title "No budgets exist. You must create at least one budget."))
        (define (gnc:lists->csv rows)
          (string-join
            (map (lambda (row)
                   (string-join
                     (map (lambda (x)
                            (cond ((not x) "")
                                  ((string? x) (string-append "\"" (gnc:substring-replace x "\"" "\"\"") "\""))
                                  ((number? x) (number->string (exact->inexact x)))
                                  ((gnc:gnc-monetary? x) (number->string (exact->inexact (gnc:gnc-monetary-amount x))))
                                  (else (object->string x display))))
                          row) ","))
                 rows) "\n"))

        ;; A line of a table with a label, and an amount so far from the left
        (define (gnc:html-table-add-labeled-amount-line! table width markup rule? label label-depth label-span label-markup amount amount-depth amount-span amount-markup)
          (let* ((width (if (number? width) width 0)) (before (max 0 (- amount-depth (quotient width 2)))) (behind (max 0 (- width amount-depth 1)))
                 (row (append (list (gnc:make-html-table-cell/markup (or label-markup "td") (gnc:make-html-text (apply string-append (make-list (* 6 label-depth) "&nbsp;"))) label))
                              (make-list (if rule? (max 0 (- before 1)) before) #f)
                              (if rule? (list (gnc:make-html-table-cell/markup "td" (gnc:make-html-text (gnc:html-markup-hr)))) '())
                              (list (gnc:make-html-table-cell/markup (or amount-markup "td") amount))
                              (make-list behind #f))))
            (if markup (gnc:html-table-append-row/markup! table markup row) (gnc:html-table-append-row! table row))))

        ;; Accounts as a tree, for a table of them
        (define-record-type %tree (%make-tree choices rows cells) gnc:html-acct-table? (choices %tree-choices) (rows %tree-rows %tree-rows!) (cells %tree-cells))
        (define (gnc:make-html-acct-table) (%make-tree '() '() (make-hash-table)))
        (define (gnc:make-html-acct-table/env choices) (%make-tree choices '() (make-hash-table)))
        (define (gnc:make-html-acct-table/env/accts choices accounts)
          (let ((tree (gnc:make-html-acct-table/env choices))) (gnc:html-acct-table-add-accounts! tree accounts) tree))
        (define (gnc:html-acct-table-num-rows tree) (length (%tree-rows tree)))
        (define (gnc:html-acct-table-get-row-env tree row) (list-ref (%tree-rows tree) row))
        (define (gnc:html-acct-table-set-row-env! tree row new) (let ((rows (list-copy (%tree-rows tree)))) (list-set! rows row new) (%tree-rows! tree rows)))
        (define (gnc:html-acct-table-get-cell tree row column) (hash-ref (%tree-cells tree) (cons row column) #f))
        (define (gnc:html-acct-table-set-cell! tree row column . new) (hash-set! (%tree-cells tree) (cons row column) (if (and (pair? new) (null? (cdr new))) (car new) new)))
        (define (%choice choices key usual) (let ((found (assq key choices))) (if (and found (pair? (cdr found)) (cadr found)) (cadr found) usual)))
        (define (gnc:html-acct-table-add-accounts! tree accounts)
          (let* ((choices (%tree-choices tree)) (from (%choice choices 'start-date #f)) (to (%choice choices 'end-date (current-time)))
                 (levels (%choice choices 'display-tree-depth 999)) (limit (%choice choices 'depth-limit-behavior 'summarize)) (indent (%choice choices 'initial-indent 0))
                 (omits? (eq? (%choice choices 'zero-balance-mode 'show-leaf-acct) 'omit-leaf-acct)) (totals? (%choice choices 'parent-account-subtotal-mode #f))
                 (common (%choice choices 'report-commodity (gnc-default-report-currency))) (exchange (%choice choices 'exchange-fn #f))
                 (names? (eq? (%choice choices 'account-label-mode 'anchor) 'name))
                 (less (%choice choices 'account-less-p (lambda (a b) (< (list-index (lambda (x) (equal? x a)) accounts) (list-index (lambda (x) (equal? x b)) accounts)))))
                 (own (%choice choices 'get-balance-fn
                        (lambda (a from to)
                          ;; Nothing at all when nothing happened, which is not the same as zero.
                          (cond ((not (any (lambda (s) (<= (or from 0) (xaccTransGetDate (xaccSplitGetParent s)) to)) (xaccAccountGetSplitList a))) (gnc:make-commodity-collector))
                                (from (gnc:account-get-comm-balance-interval a from to #f))
                                (else (gnc:account-get-comm-balance-at-date a to #f))))))
                 ;; The next one above that is in the list
                 (above (lambda (a) (let loop ((p (gnc-account-get-parent a))) (cond ((or (null? p) (gnc-account-is-root p)) #f) ((member p accounts) p) (else (loop (gnc-account-get-parent p)))))))
                 (kept (map (lambda (a) (cons a (above a))) accounts))
                 (inside (lambda (a) (sort (map car (filter (lambda (p) (equal? (cdr p) a)) kept)) less)))
                 (known (make-hash-table))
                 (sum-of (lambda (a) (let loop ((a a)) (or (hash-ref known a) (let ((sum (apply gnc:collector+ (own a from to) (map loop (inside a))))) (hash-set! known a sum) sum)))))
                 (nothing? (lambda (c) (every (lambda (m) (or (not m) (zero? (gnc:gnc-monetary-amount m)))) (c 'format gnc:make-gnc-monetary #f))))
                 (cuts? #f) (deepest 0) (rows '())
                 (in-common (lambda (c) (and exchange (gnc:sum-collector-commodity c common exchange))))
                 (add! (lambda (kind a depth shown children label)
                         (let ((one (own a from to)) (sum (sum-of a)))
                           (set! deepest (max deepest shown))
                           (set! rows (cons
                             (list (list 'account-label label) (list 'row-type kind) (list 'display-depth shown) (list 'indented-depth (+ shown indent)) (list 'initial-indent indent)
                                   (list 'account a) (list 'account-name (xaccAccountGetName a)) (list 'account-code (xaccAccountGetCode a)) (list 'account-type (xaccAccountGetType a))
                                   (list 'account-type-string (xaccAccountGetTypeStr (xaccAccountGetType a))) (list 'account-guid (gncAccountGetGUID a))
                                   (list 'account-description (xaccAccountGetDescription a)) (list 'account-notes (xaccAccountGetNotes a)) (list 'account-path (gnc-account-get-full-name a))
                                   (list 'account-parent (gnc-account-get-parent a)) (list 'account-children (gnc-account-get-children-sorted a))
                                   (list 'account-depth depth) (list 'logical-depth depth) (list 'account-commodity (xaccAccountGetCommodity a))
                                   (list 'account-anchor (gnc:html-account-anchor a)) (list 'account-bal one) (list 'recursive-bal sum)
                                   (list 'report-comm-account-bal (in-common one)) (list 'report-comm-recursive-bal (in-common sum))
                                   (list 'report-commodity common) (list 'exchange-fn exchange) (list 'display-tree-depth (and (< levels 999) levels)) (list 'children-displayed? children))
                             rows))))))
            (let walk ((these (inside #f)) (depth 0))
              (for-each
                (lambda (a)
                  (let* ((all (inside a)) (deeper? (or (eq? limit 'flatten) (< (+ depth 1) levels))) (shown (min depth (- levels 1)))
                         (some (if omits? (filter (lambda (b) (not (and (null? (inside b)) (nothing? (sum-of b))))) all) all))
                         (label (if names? (gnc:make-html-text (xaccAccountGetName a)) (gnc:html-account-anchor a))) (place (length rows)))
                    (if (and (pair? some) (not deeper?)) (set! cuts? #t))
                    (if (not (and omits? (null? some) (nothing? (sum-of a))))
                        (begin
                          (add! 'account-row a depth shown (and (pair? some) deeper? (+ place 1)) label)
                          (if (and (pair? some) deeper?)
                              (begin (walk some (+ depth 1))
                                     (if totals? (add! 'subtotal-row a depth shown #f (apply gnc:make-html-text "Total" " " (gnc:html-text-body label))))))))))
                these))
            (%tree-rows! tree
              (map (lambda (row)
                     (append (list (list 'account-colspan (- (+ deepest 1) (cadr (assq 'display-depth row)))) (list 'label-cols (+ deepest 1))
                                   (list 'account-cols (+ indent (if (< levels 999) levels (+ deepest 1)))) (list 'logical-cols (if cuts? levels (max 1 (- (if (< levels 999) levels (+ deepest 2)) 1)))))
                             row (filter (lambda (c) (not (assq (car c) row))) choices)))
                   (reverse rows)))))

        (define (gnc:html-table-add-account-balances table tree params)
          (let ((table (or table (gnc:make-html-table))))
            (for-each
              (lambda (n)
                (let* ((row (gnc:html-acct-table-get-row-env tree n)) (all (append params row)) (get (lambda (key usual) (%choice all key usual)))
                       (a (get 'account #f)) (total? (eq? (get 'row-type 'account-row) 'subtotal-row)) (limit (get 'depth-limit-behavior 'summarize))
                       (mode (get 'parent-account-balance-mode 'omit-bal))
                       (cut? (and (pair? (get 'account-children '())) (not (get 'children-displayed? #f))))
                       (amount (cond (total? (get 'recursive-bal #f))
                                     ((or (get 'children-displayed? #f) (and cut? (eq? limit 'truncate)))
                                      (case mode ((immediate-bal) (get 'account-bal #f)) ((recursive-bal) (get 'recursive-bal #f)) (else #f)))
                                     (cut? (get 'recursive-bal #f))
                                     (else (get 'account-bal #f))))
                       (exchange (get 'exchange-fn #f))
                       (money (and amount exchange (gnc:sum-collector-commodity amount (get 'report-commodity (gnc-default-report-currency)) exchange)))
                       (money (and money (if (gnc-reverse-balance a) (gnc:monetary-neg money) money)))
                       (money (and money (not (and (zero? (gnc:gnc-monetary-amount money)) (eq? (get 'zero-balance-display-mode 'show-balance) 'omit-balance))) money))
                       (width (+ (get 'label-cols 1) (get 'account-cols 1))))
                  (gnc:html-table-add-labeled-amount-line! table width (and total? "primary-subheading") (and total? (get 'rule-mode #f))
                    (get 'account-label #f) (get 'indented-depth 0) 1 "anchor-cell"
                    money (- width 1 (get 'display-depth 0)) 1 "number-cell")))
              (iota (gnc:html-acct-table-num-rows tree)))
            table))
        """#
}
