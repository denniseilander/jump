import Testing
@testable import JumpCore

@Suite struct CatalogTests {
    @Test func aNewEnvironmentNeverReusesTheIDOfARenamedOne() {
        var renamed = JumpEnvironment.standard(code: "staging")
        renamed.code = "test"
        var catalog = Catalog(environments: [renamed])

        let added = catalog.appendEnvironment(.standard(code: "staging"))

        #expect(added.id != renamed.id)
        #expect(Set(catalog.environments.map(\.id)).count == 2)
    }
}
