(gnc:define-report
  'version 1
  'name "Another"
  'report-guid "3e701240d3a3416cba2e7f72f0018e1c"
  'parent-type "2e3751edeb7544e8a20fd19e9d08bb65"
  'options-generator (lambda () (let ((options (gnc:report-template-new-options/report-guid "2e3751edeb7544e8a20fd19e9d08bb65" "Balance Sheet (eguile)")))
    (let ((option (gnc:lookup-option options "General" "Report name"))) (if option (gnc:option-set-value option "Another")))
    (let ((option (gnc:lookup-option options "General" "Balance Sheet Date"))) (if option (gnc:option-set-value option '(relative . today))))
    options))
  'menu-path (list gnc:menuname-custom)
  'renderer (gnc:report-template-renderer/report-guid "2e3751edeb7544e8a20fd19e9d08bb65" "Balance Sheet (eguile)"))

(gnc:define-report
  'version 1
  'name "My \"sheet\""
  'report-guid "f56c8b1c8a7f4880b1462d75d3187aaf"
  'parent-type "c4173ac99b2b448289bf4d11c731af13"
  'options-generator (lambda () (let ((options (gnc:report-template-new-options/report-guid "c4173ac99b2b448289bf4d11c731af13" "Balance Sheet")))
    (let ((option (gnc:lookup-option options "General" "Report name"))) (if option (gnc:option-set-value option "My \"sheet\"")))
    (let ((option (gnc:lookup-option options "Commodities" "Show Exchange Rates"))) (if option (gnc:option-set-value option #t)))
    (let ((option (gnc:lookup-option options "Accounts" "Levels of Subaccounts"))) (if option (gnc:option-set-value option 'all)))
    (let ((option (gnc:lookup-option options "Commodities" "Price Source"))) (if option (gnc:option-set-value option 'average-cost)))
    (let ((option (gnc:lookup-option options "Display" "Parent account balances"))) (if option (gnc:option-set-value option 'omit-bal)))
    (let ((option (gnc:lookup-option options "Display" "Parent account subtotals"))) (if option (gnc:option-set-value option 't)))
    (let ((option (gnc:lookup-option options "Display" "Include equity total"))) (if option (gnc:option-set-value option #f)))
    (let ((option (gnc:lookup-option options "General" "Balance Sheet Date"))) (if option (gnc:option-set-value option '(relative . end-prev-year))))
    options))
  'menu-path (list gnc:menuname-custom)
  'renderer (gnc:report-template-renderer/report-guid "c4173ac99b2b448289bf4d11c731af13" "Balance Sheet"))

(gnc:define-report
  'version 1
  'name "Shares"
  'report-guid "bbc996800d7c40a9a99c33b6d0e55ced"
  'parent-type "21d7cfc59fc74f22887596ebde7e462d"
  'options-generator (lambda () (let ((options (gnc:report-template-new-options/report-guid "21d7cfc59fc74f22887596ebde7e462d" "Advanced Portfolio")))
    (let ((option (gnc:lookup-option options "General" "Report name"))) (if option (gnc:option-set-value option "Shares")))
    (let ((option (gnc:lookup-option options "Accounts" "Accounts"))) (if option (gnc:option-set-value option '("330b78a330ff4139919761758fcbcf27"))))
    (let ((option (gnc:lookup-option options "General" "Basis calculation method"))) (if option (gnc:option-set-value option 'fifo-basis)))
    (let ((option (gnc:lookup-option options "General" "Date"))) (if option (gnc:option-set-value option '(relative . today))))
    options))
  'menu-path (list gnc:menuname-custom)
  'renderer (gnc:report-template-renderer/report-guid "21d7cfc59fc74f22887596ebde7e462d" "Advanced Portfolio"))

(gnc:define-report
  'version 1
  'name "Ahead"
  'report-guid "899148620d1b4c01bb8e5224b4a1e1ab"
  'parent-type "321d940d487d4ccbb4bd0467ffbadbf2"
  'options-generator (lambda () (let ((options (gnc:report-template-new-options/report-guid "321d940d487d4ccbb4bd0467ffbadbf2" "Balance Forecast")))
    (let ((option (gnc:lookup-option options "General" "Report name"))) (if option (gnc:option-set-value option "Ahead")))
    (let ((option (gnc:lookup-option options "Display" "Reserve amount"))) (if option (gnc:option-set-value option 250.00)))
    (let ((option (gnc:lookup-option options "Display" "Show reserve line"))) (if option (gnc:option-set-value option #t)))
    (let ((option (gnc:lookup-option options "General" "Start Date"))) (if option (gnc:option-set-value option '(relative . start-cal-year))))
    (let ((option (gnc:lookup-option options "General" "End Date"))) (if option (gnc:option-set-value option '(relative . end-cal-year))))
    options))
  'menu-path (list gnc:menuname-custom)
  'renderer (gnc:report-template-renderer/report-guid "321d940d487d4ccbb4bd0467ffbadbf2" "Balance Forecast"))

(gnc:define-report
  'version 1
  'name "Bank"
  'report-guid "1f4e0c99229d435e90d5e25c68c19fe3"
  'parent-type "2fe3b9833af044abb929a88d5a59620f"
  'options-generator (lambda () (let ((options (gnc:report-template-new-options/report-guid "2fe3b9833af044abb929a88d5a59620f" "Transaction Report")))
    (let ((option (gnc:lookup-option options "General" "Report name"))) (if option (gnc:option-set-value option "Bank")))
    (let ((option (gnc:lookup-option options "Accounts" "Accounts"))) (if option (gnc:option-set-value option '("34310cfd01964407bcaf01e90dbd0b45" "7b3fe7c0f7fb4dbaa29e63addac1b821"))))
    (let ((option (gnc:lookup-option options "Display" "Memo"))) (if option (gnc:option-set-value option #f)))
    (let ((option (gnc:lookup-option options "Sorting" "Primary Key"))) (if option (gnc:option-set-value option 'date)))
    (let ((option (gnc:lookup-option options "Sorting" "Primary Subtotal for Date Key"))) (if option (gnc:option-set-value option 'quarterly)))
    (let ((option (gnc:lookup-option options "Filter" "Transaction Filter"))) (if option (gnc:option-set-value option "ought")))
    (let ((option (gnc:lookup-option options "General" "Start Date"))) (if option (gnc:option-set-value option (cons 'absolute (gnc-dmy2time64 1 2 2025)))))
    (let ((option (gnc:lookup-option options "General" "End Date"))) (if option (gnc:option-set-value option (cons 'absolute (gnc-dmy2time64 30 6 2025)))))
    options))
  'menu-path (list gnc:menuname-custom)
  'renderer (gnc:report-template-renderer/report-guid "2fe3b9833af044abb929a88d5a59620f" "Transaction Report"))

(gnc:define-report
  'version 1
  'name "Monate"
  'report-guid "5fede6b1fd7e4515bf1b6735b7e1df0b"
  'parent-type "0e94fd0277ba11e8825d43e27232c9d4"
  'options-generator (lambda () (let ((options (gnc:report-template-new-options/report-guid "0e94fd0277ba11e8825d43e27232c9d4" "Income Statement (Multicolumn)")))
    (let ((option (gnc:lookup-option options "General" "Report name"))) (if option (gnc:option-set-value option "Monate")))
    (let ((option (gnc:lookup-option options "Accounts" "Levels of Subaccounts"))) (if option (gnc:option-set-value option 2)))
    (let ((option (gnc:lookup-option options "General" "Period duration"))) (if option (gnc:option-set-value option 'MonthDelta)))
    (let ((option (gnc:lookup-option options "General" "Start Date"))) (if option (gnc:option-set-value option '(relative . start-prev-quarter))))
    (let ((option (gnc:lookup-option options "General" "End Date"))) (if option (gnc:option-set-value option '(relative . end-prev-quarter))))
    options))
  'menu-path (list gnc:menuname-custom)
  'renderer (gnc:report-template-renderer/report-guid "0e94fd0277ba11e8825d43e27232c9d4" "Income Statement (Multicolumn)"))

(gnc:define-report
  'version 1
  'name "Alder"
  'report-guid "ecb43abdb192492a89e840229c7c22ec"
  'parent-type "1d241609fd4644caad765c95be20ff4c"
  'options-generator (lambda () (let ((options (gnc:report-template-new-options/report-guid "1d241609fd4644caad765c95be20ff4c" "Price")))
    (let ((option (gnc:lookup-option options "General" "Report name"))) (if option (gnc:option-set-value option "Alder")))
    (let ((option (gnc:lookup-option options "Price" "Price of Commodity"))) (if option (gnc:option-set-value option '(commodity-scm "INVENTED" "ALDR"))))
    (let ((option (gnc:lookup-option options "Price" "Price Source"))) (if option (gnc:option-set-value option 'pricedb)))
    (let ((option (gnc:lookup-option options "General" "Start Date"))) (if option (gnc:option-set-value option '(relative . start-cal-year))))
    (let ((option (gnc:lookup-option options "General" "End Date"))) (if option (gnc:option-set-value option '(relative . end-cal-year))))
    options))
  'menu-path (list gnc:menuname-custom)
  'renderer (gnc:report-template-renderer/report-guid "1d241609fd4644caad765c95be20ff4c" "Price"))

(gnc:define-report
  'version 1
  'name "Net worth"
  'report-guid "e7a85564d3e44ad6977a43cb5e44cc21"
  'parent-type "d8b63264186b11e19038001558291366"
  'options-generator (lambda () (let ((options (gnc:report-template-new-options/report-guid "d8b63264186b11e19038001558291366" "Net Worth Linechart")))
    (let ((option (gnc:lookup-option options "General" "Report name"))) (if option (gnc:option-set-value option "Net worth")))
    (let ((option (gnc:lookup-option options "General" "Step Size"))) (if option (gnc:option-set-value option 'QuarterDelta)))
    (let ((option (gnc:lookup-option options "Display" "Show Asset & Liability"))) (if option (gnc:option-set-value option #f)))
    (let ((option (gnc:lookup-option options "General" "Start Date"))) (if option (gnc:option-set-value option '(relative . start-cal-year))))
    (let ((option (gnc:lookup-option options "General" "End Date"))) (if option (gnc:option-set-value option '(relative . end-cal-year))))
    options))
  'menu-path (list gnc:menuname-custom)
  'renderer (gnc:report-template-renderer/report-guid "d8b63264186b11e19038001558291366" "Net Worth Linechart"))
