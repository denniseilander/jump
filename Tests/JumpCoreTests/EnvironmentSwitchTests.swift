import Testing
@testable import JumpCore

@Suite struct EnvironmentSwitchTests {
    @Test func carriesTheEnvironmentPrefixesOfADuplicateOver() {
        let acc = JumpConnection(
            hostAlias: "bs-portal-acc-copy", hostname: "acc.portal.example.nl", user: "acc-portal",
            proxyJump: "bs-gateway-acc", description: "Portal connection for Bluebird Studio [ACC]"
        )
        let prod = acc.switchingEnvironment(from: "acc", to: "prod", knownAliases: ["bs-gateway-prod"])
        #expect(prod.hostAlias == "bs-portal-prod-copy")
        #expect(prod.hostname == "prod.portal.example.nl")
        #expect(prod.user == "prod-portal")
        #expect(prod.proxyJump == "bs-gateway-prod")
        #expect(prod.description == "Portal connection for Bluebird Studio [PROD]")
    }

    @Test func leavesWordsThatOnlyContainTheCodeAndUnknownProxiesAlone() {
        let acc = JumpConnection(hostAlias: "accounting-acc", hostname: "10.0.0.1", user: "northwind", proxyJump: "gw-acc")
        let prod = acc.switchingEnvironment(from: "acc", to: "prod", knownAliases: [])
        #expect(prod.hostAlias == "accounting-prod")
        #expect(prod.user == "northwind")
        #expect(prod.proxyJump == "gw-acc")
    }
}

@Suite struct SSHTestTests {
    @Test func reportsWhyAnUnreachableDraftFails() {
        let sandbox = Sandbox()
        let entry = JumpConnection(hostAlias: "draft-test", hostname: "nonexistent.invalid", user: "deploy").makeEntry(assignID: false).renderedLines()
        let result = Reachability.sshTest(entry: entry, alias: "draft-test", paths: sandbox.paths, timeout: 3)
        #expect(!result.ok)
        #expect(result.message.contains("nonexistent.invalid"))
        #expect(result.hint?.contains("resolve") == true)
    }
}
