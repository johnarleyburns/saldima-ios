// SPDX-License-Identifier: AGPL-3.0-only
import Testing

@testable import SaldimaBook
import SaldimaCore

@Suite("Book templates")
struct TemplateTests {
    @Test("all templates have unique paths and valid types")
    func templates() {
        #expect(BookTemplates.all.map(\.id) == [
            "personal", "small-business", "insurance-agency", "property-rental", "airbnb-host", "dropshipper",
            "tax-preparer", "freelancer", "restaurant", "contractor", "retail-storefront", "professional-services",
        ])
        for template in BookTemplates.all {
            let rows = BookTemplates.flatten(template)
            #expect(Set(rows.map(\.path)).count == rows.count)
            #expect(rows.allSatisfy { !$0.name.isEmpty })
        }
        let paths = BookTemplates.flatten(BookTemplates.insuranceAgency).map(\.path)
        #expect(paths.contains("Assets/Trust/Premium Trust"))
        #expect(paths.contains("Expenses/E&O Insurance"))
    }
}
