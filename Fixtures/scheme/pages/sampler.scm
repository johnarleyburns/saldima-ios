;; SPDX-License-Identifier: AGPL-3.0-only
;; Every kind of page part once, to compare what the app draws with what GnuCash 5.16 draws.
(define-module (gnucash report sampler))
(use-modules (gnucash engine))
(use-modules (gnucash utilities))
(use-modules (gnucash core-utils))
(use-modules (gnucash app-utils))
(use-modules (gnucash report))

(define reportname "Sampler")

(define (options-generator)
  (let ((options (gnc-new-optiondb)))
    (gnc-register-string-option options gnc:pagename-general "Words" "a" "Some words" "Hello, book")
    (gnc-register-simple-boolean-option options gnc:pagename-display "Show codes" "b" "The codes too" #t)
    (gnc-register-account-list-option options gnc:pagename-accounts "Accounts" "a" "Which"
      (gnc-account-get-descendants-sorted (gnc-get-current-root-account)))
    options))

(define (renderer report-obj)
  (define (opt section name)
    (gnc-optiondb-lookup-value (gnc:optiondb (gnc:report-options report-obj)) section name))
  (let ((document (gnc:make-html-document))
        (table (gnc:make-html-table))
        (usd (gnc-default-report-currency))
        (total (gnc:make-commodity-collector)))
    (gnc:html-document-set-title! document (opt gnc:pagename-general "Words"))
    (gnc:html-table-set-col-headers! table (list (G_ "Account") "Code" (gnc:make-html-table-header-cell/markup "number-header" "Balance")))
    (for-each
      (lambda (account)
        (let ((balance (xaccAccountGetBalance account)))
          (total 'add (xaccAccountGetCommodity account) balance)
          (gnc:html-table-append-row/markup! table (if (even? (gnc:html-table-num-rows table)) "normal-row" "alternate-row")
            (list (gnc:make-html-text (gnc:html-markup-anchor (gnc:account-anchor-text account) (gnc-account-get-full-name account)))
                  (and (opt gnc:pagename-display "Show codes") (xaccAccountGetCode account))
                  (gnc:make-html-table-cell/markup "number-cell" (gnc:make-gnc-monetary (xaccAccountGetCommodity account) balance))))))
      (opt gnc:pagename-accounts "Accounts"))
    (gnc:html-table-append-ruler! table 3)
    (for-each
      (lambda (sum) (gnc:html-table-append-row/markup! table "grand-total" (list (gnc:make-html-table-cell/size 1 2 "Total") (gnc:make-html-table-cell/markup "total-number-cell" sum))))
      (total 'format gnc:make-gnc-monetary #f))
    (gnc:html-document-add-object! document (gnc:make-html-text (gnc:html-markup-p "A & B < C, " (gnc:html-markup-b "bold") " and " (gnc:html-markup-i "slanted") ".")))
    (gnc:html-document-add-object! document table)
    (gnc:html-document-add-object! document (gnc:make-html-text
      (gnc:html-markup-ul (list "one" (gnc:html-markup-b "two"))) (gnc:html-markup-ol (list 1/3 2.5 1000)) (gnc:html-markup-br) (gnc:html-markup-hr)
      (gnc:html-markup-h2 "Small") (gnc:html-markup-h3 "Smaller") (gnc:html-markup-tt "tt") (gnc:html-markup-em "em")
      (gnc:html-markup-anchor "https://example.com" "a page") (gnc:html-markup/format "~a of ~a" 5 (gnc:html-markup-b "9"))
      (gnc:make-gnc-monetary usd -1234567/100) " " #t " " 'word " " 12345678 " " 1/8))
    (let ((other (gnc:make-html-table)))
      (gnc:html-table-set-caption! other "Another")
      (gnc:html-table-set-style! other "table" 'attribute (list "border" 1))
      (gnc:html-table-set-col-style! other 1 "td" 'attribute (list "align" "right"))
      (gnc:html-table-append-row! other "alone")
      (gnc:html-table-append-row! other (list "a" 5 (gnc:make-gnc-monetary usd 5)))
      (gnc:html-table-append-row/markup! other "primary-subheading" (list "x" #f (gnc:make-html-table-header-cell "head")))
      (gnc:html-table-append-row/markup! other "secondary-subheading" (list "y"))
      (gnc:html-table-append-row! other (list (gnc:make-html-table-cell/size 1 3 "wide" "r")))
      (gnc:html-table-append-row! other (list (gnc:make-html-table-cell/markup "text-cell" "t") (gnc:make-html-table-cell/markup "date-cell" "d") (gnc:make-html-table-cell/markup "column-heading-left" "c")))
      (gnc:html-table-append-row! other (list (gnc:make-html-table-cell/markup "anchor-cell" "t") (gnc:make-html-table-cell/markup "total-label-cell" "d") (gnc:make-html-table-cell/markup "centered-label-cell" "c")))
      (gnc:html-table-set-cell! other 9 2 "far")
      (gnc:html-table-prepend-row! other (list "before"))
      (gnc:html-document-add-object! document other))
    (gnc:html-document-add-object! document (gnc:make-html-div/markup "cls" "in" "side"))
    (gnc:html-document-add-object! document (gnc:html-make-empty-data-warning reportname (gnc:report-id report-obj)))
    document))

(gnc:define-report
  'version 1
  'name "Sampler"
  'report-guid "5a1d1ba0000000000000000000000001"
  'menu-path (list gnc:menuname-custom)
  'menu-tip "Everything once"
  'options-generator options-generator
  'renderer renderer)
