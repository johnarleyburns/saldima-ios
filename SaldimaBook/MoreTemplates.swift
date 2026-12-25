// SPDX-License-Identifier: AGPL-3.0-only

import SaldimaCore

/// The templates of the web edition that the first three do not cover.
extension BookTemplates {
    static let propertyRental = BookTemplate(
        id: "property-rental",
        name: "Property rental",
        description: "Landlord accounts: rent, deposits, mortgage and property costs.",
        roots: [
            TemplateAccount(name: "Assets", type: .asset, children: [
                TemplateAccount(name: "Bank", type: .bank, children: [
                    TemplateAccount(name: "Operating Account", type: .bank),
                ]),
                TemplateAccount(name: "Rent Receivable", type: .receivable),
                TemplateAccount(name: "Rental Property", type: .asset),
                TemplateAccount(name: "Accumulated Depreciation", type: .asset),
            ]),
            TemplateAccount(name: "Liabilities", type: .liability, children: [
                TemplateAccount(name: "Mortgage Payable", type: .liability),
                TemplateAccount(name: "Security Deposits Held", type: .liability),
                TemplateAccount(name: "Accounts Payable", type: .payable),
            ]),
            TemplateAccount(name: "Equity", type: .equity, children: [
                TemplateAccount(name: "Owner's Equity", type: .equity),
            ]),
            TemplateAccount(name: "Income", type: .income, children: [
                TemplateAccount(name: "Rental Income", type: .income),
                TemplateAccount(name: "Late Fees", type: .income),
            ]),
            TemplateAccount(name: "Expenses", type: .expense, children: [
                TemplateAccount(name: "Mortgage Interest", type: .expense),
                TemplateAccount(name: "Property Tax", type: .expense),
                TemplateAccount(name: "Repairs & Maintenance", type: .expense),
                TemplateAccount(name: "Property Management Fees", type: .expense),
                TemplateAccount(name: "Insurance", type: .expense),
                TemplateAccount(name: "HOA Fees", type: .expense),
                TemplateAccount(name: "Utilities", type: .expense),
                TemplateAccount(name: "Depreciation", type: .expense),
            ]),
        ]
    )

    static let airbnbHost = BookTemplate(
        id: "airbnb-host",
        name: "Short-term rental (Airbnb/VRBO)",
        description: "Host accounts: guest income, cleaning, platform fees and occupancy tax.",
        roots: [
            TemplateAccount(name: "Assets", type: .asset, children: [
                TemplateAccount(name: "Bank", type: .bank, children: [
                    TemplateAccount(name: "Operating Account", type: .bank),
                ]),
                TemplateAccount(name: "Rental Property", type: .asset),
                TemplateAccount(name: "Furnishings & Equipment", type: .asset),
            ]),
            TemplateAccount(name: "Liabilities", type: .liability, children: [
                TemplateAccount(name: "Mortgage Payable", type: .liability),
                TemplateAccount(name: "Occupancy Tax Payable", type: .liability),
                TemplateAccount(name: "Accounts Payable", type: .payable),
            ]),
            TemplateAccount(name: "Equity", type: .equity, children: [
                TemplateAccount(name: "Owner's Equity", type: .equity),
            ]),
            TemplateAccount(name: "Income", type: .income, children: [
                TemplateAccount(name: "Guest Rental Income", type: .income),
                TemplateAccount(name: "Cleaning Fees Income", type: .income),
            ]),
            TemplateAccount(name: "Expenses", type: .expense, children: [
                TemplateAccount(name: "Platform Fees (Airbnb/VRBO)", type: .expense),
                TemplateAccount(name: "Cleaning Expense", type: .expense),
                TemplateAccount(name: "Guest Supplies", type: .expense),
                TemplateAccount(name: "Mortgage Interest", type: .expense),
                TemplateAccount(name: "Property Tax", type: .expense),
                TemplateAccount(name: "Repairs & Maintenance", type: .expense),
                TemplateAccount(name: "Insurance", type: .expense),
                TemplateAccount(name: "Utilities", type: .expense),
                TemplateAccount(name: "Furnishings Depreciation", type: .expense),
            ]),
        ]
    )

    static let dropshipper = BookTemplate(
        id: "dropshipper",
        name: "Drop shipper / online reseller",
        description: "E-commerce reseller accounts: channel sales, supplier and platform fees.",
        roots: [
            TemplateAccount(name: "Assets", type: .asset, children: [
                TemplateAccount(name: "Bank", type: .bank, children: [
                    TemplateAccount(name: "Operating Account", type: .bank),
                ]),
                TemplateAccount(name: "Payment Processor Clearing", type: .asset),
            ]),
            TemplateAccount(name: "Liabilities", type: .liability, children: [
                TemplateAccount(name: "Accounts Payable", type: .payable),
                TemplateAccount(name: "Sales Tax Payable", type: .liability),
            ]),
            TemplateAccount(name: "Equity", type: .equity, children: [
                TemplateAccount(name: "Owner's Equity", type: .equity),
            ]),
            TemplateAccount(name: "Income", type: .income, children: [
                TemplateAccount(name: "Sales", type: .income, children: [
                    TemplateAccount(name: "Shopify Sales", type: .income),
                    TemplateAccount(name: "Amazon Sales", type: .income),
                    TemplateAccount(name: "eBay Sales", type: .income),
                ]),
                TemplateAccount(name: "Returns & Refunds", type: .income),
            ]),
            TemplateAccount(name: "Expenses", type: .expense, children: [
                TemplateAccount(name: "Cost of Goods Sold", type: .expense),
                TemplateAccount(name: "Payment Processor Fees", type: .expense),
                TemplateAccount(name: "Marketplace Fees", type: .expense),
                TemplateAccount(name: "Advertising", type: .expense),
                TemplateAccount(name: "Software & Subscriptions", type: .expense),
            ]),
        ]
    )

    static let taxPreparer = BookTemplate(
        id: "tax-preparer",
        name: "Tax preparer",
        description: "Accounting/tax practice accounts: client fees, E&O insurance and trust funds.",
        roots: [
            TemplateAccount(name: "Assets", type: .asset, children: [
                TemplateAccount(name: "Bank", type: .bank, children: [
                    TemplateAccount(name: "Operating Account", type: .bank),
                ]),
                TemplateAccount(name: "Client Trust Account", type: .bank),
                TemplateAccount(name: "Accounts Receivable", type: .receivable),
            ]),
            TemplateAccount(name: "Liabilities", type: .liability, children: [
                TemplateAccount(name: "Accounts Payable", type: .payable),
                TemplateAccount(name: "Client Trust Liability", type: .liability),
            ]),
            TemplateAccount(name: "Equity", type: .equity, children: [
                TemplateAccount(name: "Owner's Equity", type: .equity),
            ]),
            TemplateAccount(name: "Income", type: .income, children: [
                TemplateAccount(name: "Tax Preparation Fees", type: .income),
                TemplateAccount(name: "Bookkeeping & Accounting Fees", type: .income),
                TemplateAccount(name: "Consulting Fees", type: .income),
            ]),
            TemplateAccount(name: "Expenses", type: .expense, children: [
                TemplateAccount(name: "Professional Liability (E&O) Insurance", type: .expense),
                TemplateAccount(name: "Continuing Education", type: .expense),
                TemplateAccount(name: "Tax Software & Subscriptions", type: .expense),
                TemplateAccount(name: "Licensing & Certification", type: .expense),
                TemplateAccount(name: "Office", type: .expense),
                TemplateAccount(name: "Marketing", type: .expense),
            ]),
        ]
    )

    static let freelancer = BookTemplate(
        id: "freelancer",
        name: "Freelancer / consultant",
        description: "Independent contractor accounts: project income, home office and estimated taxes.",
        roots: [
            TemplateAccount(name: "Assets", type: .asset, children: [
                TemplateAccount(name: "Bank", type: .bank, children: [
                    TemplateAccount(name: "Checking", type: .bank),
                ]),
                TemplateAccount(name: "Accounts Receivable", type: .receivable),
            ]),
            TemplateAccount(name: "Liabilities", type: .liability, children: [
                TemplateAccount(name: "Accounts Payable", type: .payable),
                TemplateAccount(name: "Estimated Taxes Payable", type: .liability),
            ]),
            TemplateAccount(name: "Equity", type: .equity, children: [
                TemplateAccount(name: "Owner's Equity", type: .equity),
            ]),
            TemplateAccount(name: "Income", type: .income, children: [
                TemplateAccount(name: "Consulting Income", type: .income),
                TemplateAccount(name: "Project Income", type: .income),
            ]),
            TemplateAccount(name: "Expenses", type: .expense, children: [
                TemplateAccount(name: "Home Office", type: .expense),
                TemplateAccount(name: "Software & Subscriptions", type: .expense),
                TemplateAccount(name: "Professional Development", type: .expense),
                TemplateAccount(name: "Health Insurance", type: .expense),
                TemplateAccount(name: "Self-Employment Tax", type: .expense),
                TemplateAccount(name: "Travel", type: .expense),
                TemplateAccount(name: "Marketing", type: .expense),
                TemplateAccount(name: "Office Supplies", type: .expense),
            ]),
        ]
    )

    static let restaurant = BookTemplate(
        id: "restaurant",
        name: "Restaurant",
        description: "Food-service accounts: food/beverage sales and cost, tips and kitchen payroll.",
        roots: [
            TemplateAccount(name: "Assets", type: .asset, children: [
                TemplateAccount(name: "Bank", type: .bank, children: [
                    TemplateAccount(name: "Operating Account", type: .bank),
                ]),
                TemplateAccount(name: "Cash Drawer", type: .cash),
                TemplateAccount(name: "Inventory - Food & Beverage", type: .asset),
            ]),
            TemplateAccount(name: "Liabilities", type: .liability, children: [
                TemplateAccount(name: "Accounts Payable", type: .payable),
                TemplateAccount(name: "Sales Tax Payable", type: .liability),
                TemplateAccount(name: "Tips Payable", type: .liability),
            ]),
            TemplateAccount(name: "Equity", type: .equity, children: [
                TemplateAccount(name: "Owner's Equity", type: .equity),
            ]),
            TemplateAccount(name: "Income", type: .income, children: [
                TemplateAccount(name: "Food Sales", type: .income),
                TemplateAccount(name: "Beverage Sales", type: .income),
                TemplateAccount(name: "Catering Income", type: .income),
            ]),
            TemplateAccount(name: "Expenses", type: .expense, children: [
                TemplateAccount(name: "Cost of Goods Sold - Food", type: .expense),
                TemplateAccount(name: "Cost of Goods Sold - Beverage", type: .expense),
                TemplateAccount(name: "Payroll - Kitchen", type: .expense),
                TemplateAccount(name: "Payroll - Front of House", type: .expense),
                TemplateAccount(name: "Rent", type: .expense),
                TemplateAccount(name: "Utilities", type: .expense),
                TemplateAccount(name: "Credit Card Processing Fees", type: .expense),
                TemplateAccount(name: "Licenses & Permits", type: .expense),
                TemplateAccount(name: "Smallwares & Supplies", type: .expense),
            ]),
        ]
    )

    static let contractor = BookTemplate(
        id: "contractor",
        name: "Construction contractor",
        description: "Contractor accounts: contract income, retainage, subcontractors and materials.",
        roots: [
            TemplateAccount(name: "Assets", type: .asset, children: [
                TemplateAccount(name: "Bank", type: .bank, children: [
                    TemplateAccount(name: "Operating Account", type: .bank),
                ]),
                TemplateAccount(name: "Accounts Receivable", type: .receivable),
                TemplateAccount(name: "Retainage Receivable", type: .receivable),
                TemplateAccount(name: "Tools & Equipment", type: .asset),
            ]),
            TemplateAccount(name: "Liabilities", type: .liability, children: [
                TemplateAccount(name: "Accounts Payable", type: .payable),
                TemplateAccount(name: "Retainage Payable", type: .payable),
            ]),
            TemplateAccount(name: "Equity", type: .equity, children: [
                TemplateAccount(name: "Owner's Equity", type: .equity),
            ]),
            TemplateAccount(name: "Income", type: .income, children: [
                TemplateAccount(name: "Contract Income", type: .income),
                TemplateAccount(name: "Change Order Income", type: .income),
            ]),
            TemplateAccount(name: "Expenses", type: .expense, children: [
                TemplateAccount(name: "Subcontractor Expense", type: .expense),
                TemplateAccount(name: "Materials & Supplies", type: .expense),
                TemplateAccount(name: "Equipment Rental", type: .expense),
                TemplateAccount(name: "Insurance & Bonding", type: .expense),
                TemplateAccount(name: "Permits & Fees", type: .expense),
                TemplateAccount(name: "Vehicle & Fuel", type: .expense),
                TemplateAccount(name: "Payroll", type: .expense),
            ]),
        ]
    )

    static let retailStorefront = BookTemplate(
        id: "retail-storefront",
        name: "Retail storefront",
        description: "Storefront accounts: merchandise sales, inventory and gift cards.",
        roots: [
            TemplateAccount(name: "Assets", type: .asset, children: [
                TemplateAccount(name: "Bank", type: .bank, children: [
                    TemplateAccount(name: "Operating Account", type: .bank),
                ]),
                TemplateAccount(name: "Cash Drawer", type: .cash),
                TemplateAccount(name: "Inventory", type: .asset),
            ]),
            TemplateAccount(name: "Liabilities", type: .liability, children: [
                TemplateAccount(name: "Accounts Payable", type: .payable),
                TemplateAccount(name: "Sales Tax Payable", type: .liability),
                TemplateAccount(name: "Gift Cards Outstanding", type: .liability),
            ]),
            TemplateAccount(name: "Equity", type: .equity, children: [
                TemplateAccount(name: "Owner's Equity", type: .equity),
            ]),
            TemplateAccount(name: "Income", type: .income, children: [
                TemplateAccount(name: "Merchandise Sales", type: .income),
                TemplateAccount(name: "Online Sales", type: .income),
            ]),
            TemplateAccount(name: "Expenses", type: .expense, children: [
                TemplateAccount(name: "Cost of Goods Sold", type: .expense),
                TemplateAccount(name: "Rent", type: .expense),
                TemplateAccount(name: "Payroll", type: .expense),
                TemplateAccount(name: "Credit Card Processing Fees", type: .expense),
                TemplateAccount(name: "Store Supplies", type: .expense),
                TemplateAccount(name: "Advertising", type: .expense),
                TemplateAccount(name: "Inventory Shrinkage", type: .expense),
            ]),
        ]
    )

    static let professionalServices = BookTemplate(
        id: "professional-services",
        name: "Professional services (law/medical)",
        description: "Billable-practice accounts: client trust, retainers and professional fees.",
        roots: [
            TemplateAccount(name: "Assets", type: .asset, children: [
                TemplateAccount(name: "Bank", type: .bank, children: [
                    TemplateAccount(name: "Operating Account", type: .bank),
                ]),
                TemplateAccount(name: "Client Trust Account", type: .bank),
                TemplateAccount(name: "Accounts Receivable", type: .receivable),
            ]),
            TemplateAccount(name: "Liabilities", type: .liability, children: [
                TemplateAccount(name: "Accounts Payable", type: .payable),
                TemplateAccount(name: "Client Trust Liability", type: .liability),
                TemplateAccount(name: "Unearned Retainer Fees", type: .liability),
            ]),
            TemplateAccount(name: "Equity", type: .equity, children: [
                TemplateAccount(name: "Owner's Equity", type: .equity),
            ]),
            TemplateAccount(name: "Income", type: .income, children: [
                TemplateAccount(name: "Professional Fees", type: .income),
                TemplateAccount(name: "Retainer Income", type: .income),
            ]),
            TemplateAccount(name: "Expenses", type: .expense, children: [
                TemplateAccount(name: "Professional Liability Insurance", type: .expense),
                TemplateAccount(name: "Continuing Education", type: .expense),
                TemplateAccount(name: "Licensing & Dues", type: .expense),
                TemplateAccount(name: "Office", type: .expense),
                TemplateAccount(name: "Payroll", type: .expense),
                TemplateAccount(name: "Practice Management Software", type: .expense),
            ]),
        ]
    )
}
