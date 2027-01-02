// SPDX-License-Identifier: AGPL-3.0-only

/// The forms of companies. The numbers are the ones that GnuCash keeps in a book; which of them there are, and for what kind of account, it
/// answered when it was asked for each (`scripts/business-schedule-answers.py`). No public description of TXF has them. The names and the
/// numbers of the lines are those of the IRS's own forms: 1065 and 1120-S of 2026, 1120 of 2025, and 8825 of December 2025.
extension TaxLine {
    /// By who files: "F1120", "F1120S" or "F1065".
    static let companies: [String: [TaxLine]] = {
        var found: [String: [TaxLine]] = [:], filer = "", form = ""
        for row in companyTable.split(separator: "\n") {
            if row.hasPrefix("# ") { filer = String(row.dropFirst(2)); continue }
            if row.hasPrefix("= ") { form = String(row.dropFirst(2)); continue }
            let words = row.split(separator: " ", maxSplits: 2).map(String.init)
            guard words.count == 3, let code = Int(words[0]) else { continue }
            let holds: Holds? = words[1] == "A" ? .assets : words[1] == "L" ? .debts : nil
            found[filer, default: []].append(TaxLine(
                code: code, name: words[2], form: form, hasCopies: false, takesIncome: words[1] == "I", takesExpenses: words[1] == "E", record: .amount, filer: filer, holds: holds))
        }
        return found
    }()

    /// Who files, then the form, then the number, the kind of account (I income, E expenses, A assets, L what is owed or owned), and the line.
    private static let companyTable = """
        # F1120
        = Form 1120
        1003 I 1a Gross receipts or sales
        1005 I 1b Returns and allowances
        1007 I 5 Interest
        1009 I 6 Gross rents
        1011 I 7 Gross royalties
        1085 E 13 Salaries and wages
        1086 E 14 Repairs and maintenance
        1087 E 15 Bad debts
        1089 E 16 Rents
        1091 E 17 State taxes
        1093 E 17 Local property taxes
        1095 E 17 Payroll taxes
        1097 E 17 Other taxes
        1098 E 17 Licenses
        1099 E 18 Interest
        1101 E 19 Charitable contributions
        1103 E 21 Depletion
        1105 E 22 Advertising
        1107 E 23 Pension, profit-sharing, etc., plans
        1109 E 24 Employee benefit programs
        1153 E 26 Meals
        1157 E 26 Other deductions
        = Form 1120, Schedule C
        1021 I 1 Dividends from less-than-20%-owned domestic corporations
        1023 I 2 Dividends from 20%-or-more-owned domestic corporations
        1025 I 3 Dividends on debt-financed stock
        1027 I 4 Dividends on preferred stock of less-than-20%-owned public utilities
        1029 I 5 Dividends on preferred stock of 20%-or-more-owned public utilities
        1031 I 6 Dividends from less-than-20%-owned foreign corporations
        1033 I 7 Dividends from 20%-or-more-owned foreign corporations
        1035 I 8 Dividends from wholly owned foreign subsidiaries
        1037 I 10 Dividends received by a small business investment company
        1041 I 11 Dividends from affiliated group members
        1039 I 12 Dividends from certain FSCs
        1043 I 14 Other dividends from foreign corporations
        1045 I 16c Inclusions from controlled foreign corporations
        1049 I 19 IC-DISC and former DISC dividends
        1051 I 20 Other dividends
        1053 E 21 Deduction for dividends paid on preferred stock of public utilities
        = Form 1125-A, cost of goods sold
        1059 E 2 Purchases
        1061 E 3 Cost of labor
        1062 E 4 Additional section 263A costs, depreciation
        1063 E 4 Additional section 263A costs
        1075 E 5 Other costs
        = Form 1125-E
        1080 E 1 Compensation of officers
        = Form 1120, Schedule J
        1161 E 14 Estimated tax, first payment
        1163 E 14 Estimated tax, second payment
        1165 E 14 Estimated tax, third payment
        1167 E 14 Estimated tax, fourth payment
        = Form 1120, Schedule L
        1172 A 1 Cash
        1174 A 2a Trade notes and accounts receivable
        1176 A 2b Allowance for bad debts
        1180 A 4 U.S. government obligations
        1182 A 5 Tax-exempt securities
        1184 A 6 Other current assets
        1186 A 7 Loans to shareholders
        1188 A 8 Mortgage and real estate loans
        1190 A 9 Other investments
        1192 A 10a Buildings and other depreciable assets
        1194 A 10b Accumulated depreciation
        1196 A 11a Depletable assets
        1198 A 11b Accumulated depletion
        1200 A 12 Land
        1202 A 13a Intangible assets
        1204 A 13b Accumulated amortization
        1206 A 14 Other assets
        1209 L 16 Accounts payable
        1211 L 17 Mortgages, notes, bonds payable in less than 1 year
        1213 L 18 Other current liabilities
        1215 L 19 Loans from shareholders
        1217 L 20 Mortgages, notes, bonds payable in 1 year or more
        1219 L 21 Other liabilities
        1221 L 22a Preferred stock
        1223 L 22b Common stock
        1225 L 23 Additional paid-in capital
        1231 L 27 Cost of treasury stock
        = Form 1120, Schedule M-1
        1233 I 1 Net income (loss) per books
        1235 E 5 Expenses recorded on books, not deducted on this return
        1234 E 5a and 8a Depreciation per books
        1236 I 7 Tax-exempt interest
        1237 I 7 Income recorded on books, not included on this return
        = Form 1120, Schedule M-2
        1239 I 3 Other increases
        1240 E 5a Distributions, cash
        1241 E 5b Distributions, stock
        1242 E 5c Distributions, property
        1243 E 6 Other decreases
        # F1120S
        = Form 1120-S
        1259 I 1a Gross receipts or sales
        1261 I 1b Returns and allowances
        1269 I 5 Other income (loss)
        1301 E 7 Compensation of officers who are shareholders
        1302 E 7 Compensation of other officers
        1303 E 8 Salaries and wages
        1305 E 9 Repairs and maintenance
        1307 E 10 Bad debts
        1309 E 11 Rents
        1311 E 12 State franchise or income tax
        1313 E 12 Local property taxes
        1315 E 12 Payroll taxes
        1316 E 12 Licenses
        1317 E 12 Other taxes
        1318 E 13 Interest
        1319 E 15 Depletion
        1321 E 16 Advertising
        1323 E 17 Pension, profit-sharing, etc., plans
        1325 E 18 Employee benefit programs
        1369 E 20 Meals
        1373 E 20 Other deductions
        = Form 1125-A, cost of goods sold
        1275 E 2 Purchases
        1277 E 3 Cost of labor
        1279 E 4 Additional section 263A costs
        1295 E 5 Other costs
        = Form 1120-S, Schedule K
        1492 I 3a Other gross rental income
        1494 E 3b Expenses from other rental activities
        1497 I 4 Interest income
        1498 I 4 Interest income from U.S. Treasury obligations
        1499 I 5a Ordinary dividends
        1501 I 6 Royalties
        1507 I 10 Other income (loss)
        1510 E 12a Charitable contributions
        1519 E 12c Investment interest expense
        1526 E 12d Section 59(e)(2) expenditures
        1512 E 12e Deductions related to portfolio income
        1516 E 12e Other deductions
        1527 I 16a Tax-exempt interest income
        1528 I 16b Other tax-exempt income
        1529 E 16c Nondeductible expenses
        1530 E 16d Distributions
        1523 E 16f Foreign taxes paid or accrued
        1513 E Schedule K-2: Reduction in taxes available for credit
        = Form 1120-S, Schedule L
        1535 A 1 Cash
        1537 A 2a Trade notes and accounts receivable
        1539 A 2b Allowance for bad debts
        1543 A 4 U.S. government obligations
        1545 A 5 Tax-exempt securities
        1547 A 6 Other current assets
        1549 A 7 Loans to shareholders
        1551 A 8 Mortgage and real estate loans
        1553 A 9 Other investments
        1555 A 10a Buildings and other depreciable assets
        1557 A 10b Accumulated depreciation
        1559 A 11a Depletable assets
        1561 A 11b Accumulated depletion
        1563 A 12 Land
        1565 A 13a Intangible assets
        1567 A 13b Accumulated amortization
        1569 A 14 Other assets
        1573 L 16 Accounts payable
        1575 L 17 Mortgages, notes, bonds payable in less than 1 year
        1577 L 18 Other current liabilities
        1579 L 19 Loans from shareholders
        1581 L 20 Mortgages, notes, bonds payable in 1 year or more
        1583 L 21 Other liabilities
        1585 L 22 Capital stock
        1587 L 23 Additional paid-in capital
        1591 L 26 Cost of treasury stock
        = Form 1120-S, Schedule M-1
        1595 I 1 Net income (loss) per books
        1597 E 3 Expenses recorded on books, not included on Schedule K
        1596 E 3a and 6a Depreciation per books
        1601 I 5 Income recorded on books, not included on Schedule K
        = Form 8825
        1382 I 2a Gross rents, property A
        1384 E 3 Advertising, property A
        1386 E 4 Auto and travel, property A
        1388 E 5 Cleaning and maintenance, property A
        1390 E 6 Commissions, property A
        1392 E 7 Insurance, property A
        1394 E 9 Legal and other professional fees, property A
        1396 E 8 Interest, property A
        1398 E 11 Repairs, property A
        1400 E 10 Real estate taxes, property A
        1402 E 12 Utilities, property A
        1404 E 13 Wages and salaries, property A
        1406 E 17 Other deductions, property A
        1410 I 2a Gross rents, property B
        1412 E 3 Advertising, property B
        1414 E 4 Auto and travel, property B
        1416 E 5 Cleaning and maintenance, property B
        1418 E 6 Commissions, property B
        1420 E 7 Insurance, property B
        1422 E 9 Legal and other professional fees, property B
        1424 E 8 Interest, property B
        1426 E 11 Repairs, property B
        1428 E 10 Real estate taxes, property B
        1430 E 12 Utilities, property B
        1432 E 13 Wages and salaries, property B
        1434 E 17 Other deductions, property B
        1437 I 2a Gross rents, property C
        1439 E 3 Advertising, property C
        1441 E 4 Auto and travel, property C
        1443 E 5 Cleaning and maintenance, property C
        1445 E 6 Commissions, property C
        1447 E 7 Insurance, property C
        1449 E 9 Legal and other professional fees, property C
        1451 E 8 Interest, property C
        1453 E 11 Repairs, property C
        1455 E 10 Real estate taxes, property C
        1457 E 12 Utilities, property C
        1459 E 13 Wages and salaries, property C
        1461 E 17 Other deductions, property C
        1464 I 2a Gross rents, property D
        1466 E 3 Advertising, property D
        1468 E 4 Auto and travel, property D
        1470 E 5 Cleaning and maintenance, property D
        1472 E 6 Commissions, property D
        1474 E 7 Insurance, property D
        1476 E 9 Legal and other professional fees, property D
        1478 E 8 Interest, property D
        1480 E 11 Repairs, property D
        1482 E 10 Real estate taxes, property D
        1484 E 12 Utilities, property D
        1486 E 13 Wages and salaries, property D
        1488 E 17 Other deductions, property D
        1378 I 20a Income from other rental real estate
        # F1065
        = Form 1065
        1617 I 1a Gross receipts or sales
        1619 I 1b Returns and allowances
        1629 I 7 Other income (loss)
        1664 E 9 Salaries and wages
        1665 E 10 Guaranteed payments for capital
        1666 E 10 Guaranteed payments to partners
        1667 E 10 Guaranteed payments, health insurance
        1668 E 11 Repairs and maintenance
        1670 E 12 Bad debts
        1672 E 13 Rent
        1674 E 14 State franchise or income tax
        1676 E 14 Local property taxes
        1678 E 14 Payroll taxes
        1680 E 14 Other taxes
        1681 E 14 Licenses
        1682 E 15 Interest
        1684 E 17 Depletion
        1686 E 18 Retirement plans, etc.
        1688 E 19 Employee benefit programs
        1736 E 21 Meals
        1740 E 21 Other deductions
        = Form 1125-A, cost of goods sold
        1634 E 2 Purchases
        1636 E 3 Cost of labor
        1638 E 4 Additional section 263A costs
        1656 E 5 Meals
        1658 E 5 Other costs
        = Form 1065, Schedule K
        1804 I 3a Other gross rental income
        1805 E 3b Expenses from other rental activities
        1809 I 5 Interest income
        1810 I 5 Interest income from U.S. Treasury obligations
        1811 I 6a Ordinary dividends
        1813 I 7 Royalties
        1825 I 11 Other income (loss)
        1829 E 13a Charitable contributions
        1848 E 13c Investment interest expense
        1856 E 13d(2) Section 59(e)(2) expenditures
        1845 E 13e Other deductions
        1857 E 18a Tax-exempt interest income
        1859 E 18b Other tax-exempt income
        1861 E 18c Nondeductible expenses
        1831 E 20b Investment expenses
        1853 E 21 Foreign taxes paid or accrued
        = Form 1065, Schedule L
        1864 A 1 Cash
        1865 A 2a Trade notes and accounts receivable
        1866 A 2b Allowance for bad debts
        1868 A 4 U.S. government obligations
        1869 A 5 Tax-exempt securities
        1870 A 6 Other current assets
        1871 A 7b Mortgage and real estate loans
        1872 A 8 Other investments
        1873 A 9a Buildings and other depreciable assets
        1874 A 9b Accumulated depreciation
        1875 A 10a Depletable assets
        1876 A 10b Accumulated depletion
        1877 A 11 Land
        1878 A 12a Intangible assets
        1879 A 12b Accumulated amortization
        1880 A 13 Other assets
        1884 L 15 Accounts payable
        1886 L 16 Mortgages, notes, bonds payable in less than 1 year
        1888 L 17 Other current liabilities
        1890 L 18 All nonrecourse loans
        1892 L 19b Mortgages, notes, bonds payable in 1 year or more
        1894 L 20 Other liabilities
        = Form 1065, Schedule M-1
        1900 I 1 Net income (loss) per books
        1904 E 4 Expenses recorded on books, not included on Schedule K
        1903 E 4a and 7a Depreciation per books
        1908 I 6 Income recorded on books, not included on Schedule K
        = Form 1065, Schedule M-2
        1914 I 4 Other increases
        1920 E 7 Other decreases
        = Form 8825
        1744 I 2a Gross rents, property A
        1745 E 3 Advertising, property A
        1746 E 4 Auto and travel, property A
        1747 E 5 Cleaning and maintenance, property A
        1748 E 6 Commissions, property A
        1749 E 7 Insurance, property A
        1750 E 9 Legal and other professional fees, property A
        1751 E 8 Interest, property A
        1752 E 11 Repairs, property A
        1753 E 10 Real estate taxes, property A
        1754 E 12 Utilities, property A
        1755 E 13 Wages and salaries, property A
        1757 E 17 Other deductions, property A
        1759 I 2a Gross rents, property B
        1760 E 3 Advertising, property B
        1761 E 4 Auto and travel, property B
        1762 E 5 Cleaning and maintenance, property B
        1763 E 6 Commissions, property B
        1764 E 7 Insurance, property B
        1765 E 9 Legal and other professional fees, property B
        1766 E 8 Interest, property B
        1767 E 11 Repairs, property B
        1768 E 10 Real estate taxes, property B
        1769 E 12 Utilities, property B
        1770 E 13 Wages and salaries, property B
        1771 E 17 Other deductions, property B
        1774 I 2a Gross rents, property C
        1775 E 3 Advertising, property C
        1776 E 4 Auto and travel, property C
        1777 E 5 Cleaning and maintenance, property C
        1778 E 6 Commissions, property C
        1779 E 7 Insurance, property C
        1780 E 9 Legal and other professional fees, property C
        1781 E 8 Interest, property C
        1782 E 11 Repairs, property C
        1783 E 10 Real estate taxes, property C
        1784 E 12 Utilities, property C
        1785 E 13 Wages and salaries, property C
        1786 E 17 Other deductions, property C
        1789 I 2a Gross rents, property D
        1790 E 3 Advertising, property D
        1791 E 4 Auto and travel, property D
        1792 E 5 Cleaning and maintenance, property D
        1793 E 6 Commissions, property D
        1794 E 7 Insurance, property D
        1795 E 9 Legal and other professional fees, property D
        1796 E 8 Interest, property D
        1797 E 11 Repairs, property D
        1798 E 10 Real estate taxes, property D
        1799 E 12 Utilities, property D
        1800 E 13 Wages and salaries, property D
        1801 E 17 Other deductions, property D
        1742 I 20a Income from other rental real estate
        """
}
