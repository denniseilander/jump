import Foundation
import Testing
@testable import JumpCore

@Suite struct MetadataTests {
    @Test func parsesQuotedValuesAndTags() throws {
        let meta = try JumpMetadata.parse(#"# jump: app=fj client=Fjord env=prod tags=fj,prod,hub description="hub connection for Fjord [prod]""#)
        #expect(meta["app"] == "fj")
        #expect(meta["client"] == "Fjord")
        #expect(JumpMetadata.splitList(meta["tags"]) == ["fj", "prod", "hub"])
        #expect(meta["description"] == "hub connection for Fjord [prod]")
    }

    @Test func handlesEscapedQuotesAndUnknownKeys() throws {
        let meta = try JumpMetadata.parse(#"# jump: team=platform description="say \"hi\" \\ now""#)
        #expect(meta["team"] == "platform")
        #expect(meta["description"] == #"say "hi" \ now"#)
        #expect(try JumpMetadata.parse(meta.serialized()) == meta)
    }

    @Test func rejectsUnterminatedQuote() {
        #expect(throws: MetadataError.unterminatedQuote(key: "client")) {
            try JumpMetadata.parse(#"# jump: app=x client="Broken env=prod"#)
        }
    }

    @Test func serializesInOriginalStyle() throws {
        let line = #"# jump: app=nw client="Northwind Rental" env=acc tags=nw,acc,gateway description="gateway connection for NW [acc]""#
        #expect(try JumpMetadata.parse(line).serialized() == line)
    }
}

@Suite struct ParserTests {
    @Test func roundTripsFixturesByteForByte() {
        for name in ["realistic.conf", "quirks.conf", "no-newline.conf"] {
            let text = fixture(name)
            #expect(SSHConfigDocument(parsing: text).serialized() == text, "\(name)")
        }
    }

    @Test func readsConnections() {
        let doc = SSHConfigDocument(parsing: fixture("realistic.conf"))
        let connections = doc.entries.map(JumpConnection.init(entry:))
        #expect(connections.count == 6)
        let acc = connections.first { $0.hostAlias == "nw-gateway-acc" }!
        #expect(acc.hostname == "10.0.0.20")
        #expect(acc.user == "deploy")
        #expect(acc.port == 22)
        #expect(acc.shortCode == "nw")
        #expect(acc.clientName == "Northwind Rental")
        #expect(acc.environmentCode == "acc")
        #expect(acc.displayTags == ["gateway"])
        #expect(acc.resolvedRole == "Gateway")
        #expect(acc.additionalOptions.map(\.key) == ["ForwardAgent", "ServerAliveInterval"])
        #expect(acc.id == "nw-gateway-acc")
        #expect(acc.line == 9)
        #expect(connections.first { $0.hostAlias == "nw-web-acc" }?.proxyJump == "nw-gateway-acc")
    }

    @Test func handlesQuirks() {
        let doc = SSHConfigDocument(parsing: fixture("quirks.conf"))
        let entries = doc.entries
        #expect(entries.map(\.alias) == ["fj-hub-prod", "legacy-box", "broken-meta", "*.internal", "dup", "dup"])
        let hub = JumpConnection(entry: entries[0])
        #expect(hub.id == "72D7C36A")
        #expect(hub.hostname == "10.0.0.1")
        #expect(hub.description == #"hub "primary" connection for Fjord [prod]"#)
        #expect(hub.additionalOptions.filter { $0.key == "LocalForward" }.count == 2)
        #expect(entries[1].metadata == nil)
        #expect(!entries[1].isManaged)
        #expect(entries[2].metadataError != nil)
        #expect(entries[3].isPattern)
        #expect(!entries.contains { $0.alias == "bar" })
    }

    @Test func mutationKeepsUnknownContent() throws {
        var doc = SSHConfigDocument(parsing: fixture("quirks.conf"))
        _ = doc.update(alias: "fj-hub-prod") { entry in
            var connection = JumpConnection(entry: entry)
            connection.hostname = "10.0.0.2"
            connection.apply(to: &entry)
        }
        let text = doc.serialized()
        #expect(text.contains("    HostName 10.0.0.2"))
        #expect(text.contains("    # keep this comment"))
        #expect(text.contains("StrictHostKeyChecking accept-new"))
        #expect(text.contains("LocalForward 8080 localhost:80\n    LocalForward 8443 localhost:443"))
        #expect(text.contains("team=platform"))
        #expect(text.contains("id=72D7C36A"))
        let changed = zip(fixture("quirks.conf").split(separator: "\n", omittingEmptySubsequences: false), text.split(separator: "\n", omittingEmptySubsequences: false)).filter { $0 != $1 }
        #expect(changed.count == 1)
        let reparsed = SSHConfigDocument(parsing: text)
        #expect(reparsed.serialized() == text)
        #expect(JumpConnection(entry: reparsed.entries[0]).hostname == "10.0.0.2")
    }

    @Test func appendAndRemove() {
        var doc = SSHConfigDocument(parsing: fixture("realistic.conf"))
        let new = JumpConnection(hostAlias: "nw-db-acc", hostname: "10.0.0.30", user: "deploy", port: 22, shortCode: "NW", clientName: "Northwind Rental", environmentCode: "acc", role: "Database", tags: ["nw", "database", "acc"], description: "Database connection for Northwind Rental [acc]")
        doc.append(new.makeEntry())
        let text = doc.serialized()
        #expect(text.hasSuffix("  User fjord\n\n# jump: id=\(SSHConfigDocument(parsing: text).entries.last!.metadata!["id"]!) app=NW client=\"Northwind Rental\" env=acc role=Database tags=nw,database,acc description=\"Database connection for Northwind Rental [acc]\"\nHost nw-db-acc\n  HostName 10.0.0.30\n  User deploy\n  Port 22\n"))
        var removed = SSHConfigDocument(parsing: text)
        let removedNew = removed.remove(alias: "nw-db-acc")
        #expect(removedNew)
        #expect(removed.serialized() == fixture("realistic.conf"))
        let removedFirst = removed.remove(alias: "nw-gateway-test")
        #expect(removedFirst)
        #expect(removed.serialized().hasPrefix("# jump: app=nw client=\"Northwind Rental\" env=acc"))
    }
}
