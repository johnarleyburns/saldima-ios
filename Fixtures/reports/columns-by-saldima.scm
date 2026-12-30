(gnc:define-report
  'version 1
  'name "Everything"
  'report-guid "193d644d04f94e5ea5ee131ca4e80411"
  'parent-type "d8ba4a2e89e8479ca9f6eccdeb164588"
  'options-generator (lambda () (let ((options (gnc:report-template-new-options/report-guid "d8ba4a2e89e8479ca9f6eccdeb164588" "Multicolumn View")))
    (let ((option (gnc:lookup-option options "General" "Report name"))) (if option (gnc:option-set-value option "Everything")))
    (let ((option (gnc:lookup-option options "__general" "report-list"))) (if option (gnc:option-set-value option (list
      (let ((options (gnc:report-template-new-options/report-guid "c4173ac99b2b448289bf4d11c731af13" "Balance Sheet")))
    (let ((option (gnc:lookup-option options "General" "Report name"))) (if option (gnc:option-set-value option "End of last year")))
    (let ((option (gnc:lookup-option options "Accounts" "Levels of Subaccounts"))) (if option (gnc:option-set-value option 'all)))
    (let ((option (gnc:lookup-option options "General" "Balance Sheet Date"))) (if option (gnc:option-set-value option '(relative . end-prev-year))))
        (list (gnc:restore-report-by-guid-with-custom-template #f "c4173ac99b2b448289bf4d11c731af13" "Balance Sheet" "" options) 1 1 #f))
      (let ((options (gnc:report-template-new-options/report-guid "d8b63264186b11e19038001558291366" "Net Worth Linechart")))
    (let ((option (gnc:lookup-option options "General" "Step Size"))) (if option (gnc:option-set-value option 'QuarterDelta)))
    (let ((option (gnc:lookup-option options "General" "Start Date"))) (if option (gnc:option-set-value option '(relative . start-cal-year))))
    (let ((option (gnc:lookup-option options "General" "End Date"))) (if option (gnc:option-set-value option '(relative . end-cal-year))))
        (list (gnc:restore-report-by-guid-with-custom-template #f "d8b63264186b11e19038001558291366" "Net Worth Linechart" "" options) 1 1 #f))))))
    options))
  'menu-path (list gnc:menuname-custom)
  'renderer (gnc:report-template-renderer/report-guid "d8ba4a2e89e8479ca9f6eccdeb164588" "Multicolumn View"))
