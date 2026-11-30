import Foundation
import Testing
@testable import JumpCore

@Suite struct StoreTests {
    @Test func addsConnectionAndResolvesItRightAway() throws {
        let sandbox = Sandbox()
        let store = sandbox.store()
        let new = JumpConnection(hostAlias: "nw-database-acc", hostname: "10.0.0.30", user: "deploy", port: 22, identityFile: "~/.ssh/id_ed25519", proxyJump: "nw-gateway-acc", shortCode: "NW", clientName: "Northwind Rental", environmentCode: "acc", role: "Database", tags: ["NW", "database", "acc"], description: "Database connection for Northwind Rental [acc]")
        try store.save(new, replacing: nil)
        #expect(sandbox.confText.contains("Host nw-database-acc\n  HostName 10.0.0.30"))
        let fresh = sandbox.store()
        guard case .unique(let found) = fresh.resolve("NW database acc") else {
            Issue.record("not resolved")
            return
        }
        #expect(found.hasStableID)
        #expect(fresh.backupFiles.count == 1)
    }

    @Test func refusesToOverwriteExternalEdits() throws {
        let sandbox = Sandbox()
        let store = sandbox.store()
        try (sandbox.confText + "\nHost manual\n  HostName 9.9.9.9\n").write(to: sandbox.paths.jumpConf, atomically: true, encoding: .utf8)
        #expect(store.hasExternalChanges)
        var edited = store.connection(id: "fj-hub-acc")!
        edited.user = "root"
        #expect(throws: StoreError.externallyModified) { try store.save(edited, replacing: "fj-hub-acc") }
        try store.loadConfig()
        try store.save(edited, replacing: "fj-hub-acc")
        #expect(sandbox.confText.contains("Host manual"))
        #expect(sandbox.confText.contains("User root"))
    }

    @Test func rejectsDuplicateHostButToleratesPreexistingErrors() throws {
        let sandbox = Sandbox(conf: "quirks.conf")
        let store = sandbox.store()
        let copy = JumpConnection(hostAlias: "legacy-box", hostname: "1.1.1.1", user: "x")
        #expect(throws: StoreError.self) { try store.save(copy, replacing: nil) }
        var hub = store.connection(id: "72D7C36A")!
        hub.user = "ops"
        try store.save(hub, replacing: "fj-hub-prod")
        #expect(sandbox.confText.contains("    User ops"))
    }

    @Test func renameUpdatesProxyReferencesAndKeepsFavorites() throws {
        let sandbox = Sandbox()
        let store = sandbox.store()
        store.setFavorite("nw-gateway-acc", true)
        var gateway = store.connection(id: "nw-gateway-acc")!
        gateway.hostAlias = "nw-gw-acc"
        try store.save(gateway, replacing: "nw-gateway-acc")
        #expect(sandbox.confText.contains("ProxyJump nw-gw-acc"))
        let saved = store.connections.first { $0.hostAlias == "nw-gw-acc" }!
        #expect(saved.hasStableID)
        #expect(store.favorites == [saved.id])
    }

    @Test func deleteClearsProxyJump() throws {
        let sandbox = Sandbox()
        let store = sandbox.store()
        try store.delete(alias: "nw-gateway-acc")
        #expect(!sandbox.confText.contains("nw-gateway-acc"))
        #expect(!sandbox.confText.contains("ProxyJump"))
    }

    @Test func clientRenameRewritesEntriesButNotAliases() throws {
        let sandbox = Sandbox()
        let store = sandbox.store()
        try store.rewriteConnections(where: { $0.clientName == "Northwind Rental" }) { $0.clientName = "Northwind Leasing" }
        let text = sandbox.confText
        #expect(text.components(separatedBy: "client=\"Northwind Leasing\"").count - 1 == 4)
        #expect(text.contains("Host nw-gateway-acc"))
        #expect(text.contains("client=Fjord"))
    }

    @Test func keepsFilePermissions() throws {
        let sandbox = Sandbox()
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sandbox.paths.jumpConf.path())
        let store = sandbox.store()
        try store.delete(alias: "fj-hub-acc")
        let mode = try FileManager.default.attributesOfItem(atPath: sandbox.paths.jumpConf.path())[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func derivesCatalogWithoutFile() {
        let sandbox = Sandbox(catalog: false)
        let store = sandbox.store()
        #expect(store.catalog.clients.map(\.name) == ["Northwind Rental", "Fjord"])
        #expect(store.catalog.environments.map(\.code) == ["test", "acc", "prod"])
        #expect(store.catalog.environment(code: "acc")?.name == "Acceptatie")
        guard case .unique = store.resolve("nw gateway acc") else {
            Issue.record("derived catalog should resolve")
            return
        }
    }

    @Test func importsLegacyHistory() throws {
        let sandbox = Sandbox()
        try #"{"nw-gateway-acc":{"alias":"nw-gateway-acc","last_used_at":"2026-09-21T08:27:19.450573+02:00","connect_count":6}}"#
            .write(to: sandbox.paths.legacyHistory, atomically: true, encoding: .utf8)
        let store = sandbox.store()
        #expect(store.history.first?.hostAlias == "nw-gateway-acc")
        #expect(store.lastUsed["nw-gateway-acc"] != nil)
        #expect(store.connectCount("nw-gateway-acc") == 6)
    }

    @Test func mergesLegacyCountsIntoExistingHistoryOnce() throws {
        let sandbox = Sandbox()
        try #"{"nw-gateway-acc":{"alias":"nw-gateway-acc","last_used_at":"2026-09-21T08:27:19.450573+02:00","connect_count":6},"fj-hub-prod":{"alias":"fj-hub-prod","last_used_at":"2026-09-20T08:00:00+02:00","connect_count":3}}"#
            .write(to: sandbox.paths.legacyHistory, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: sandbox.paths.support, withIntermediateDirectories: true)
        try #"[{"connectionID":"nw-gateway-acc","hostAlias":"nw-gateway-acc","connectedAt":"2026-09-21T06:27:19Z","source":"cli"},{"connectionID":"nw-gateway-acc","hostAlias":"nw-gateway-acc","connectedAt":"2026-09-28T10:00:00Z","source":"app"}]"#
            .write(to: sandbox.paths.history, atomically: true, encoding: .utf8)
        let store = sandbox.store()
        #expect(store.connectCount("nw-gateway-acc") == 7)
        #expect(store.connectCount("fj-hub-prod") == 3)
        #expect(store.history.count == 3)
        let again = sandbox.store()
        #expect(again.connectCount("nw-gateway-acc") == 7)
        #expect(again.history.count == 3)
    }
}

@Suite struct IconTests {
    @Test func storesIconNextToCatalogAndRoundTrips() throws {
        let sandbox = Sandbox()
        let store = sandbox.store()
        let icon = try store.saveIcon(Data([0x89, 0x50, 0x4E, 0x47]), clientID: "northwind-rental")
        #expect(icon == "icons/northwind-rental.png")
        var catalog = store.catalogFile!
        catalog.clients[0].icon = icon
        try store.saveCatalog(catalog)
        let reloaded = sandbox.store()
        let url = sandbox.paths.iconURL(reloaded.catalog.clients[0].icon)!
        #expect(FileManager.default.fileExists(atPath: url.path()))
        #expect(url.deletingLastPathComponent().lastPathComponent == "icons")
        reloaded.removeIcon(icon)
        #expect(!FileManager.default.fileExists(atPath: url.path()))
    }

    @Test func refusesToRemoveFilesOutsideIconFolder() throws {
        let sandbox = Sandbox()
        let store = sandbox.store()
        store.removeIcon("../catalog.json")
        #expect(FileManager.default.fileExists(atPath: sandbox.paths.catalog.path()))
    }
}

@Suite struct ValidationTests {
    @Test func reportsProblems() {
        let sandbox = Sandbox(conf: "quirks.conf")
        let store = sandbox.store()
        let issues = Validator(paths: sandbox.paths).validate(document: store.document, catalog: store.catalog, catalogExists: true)
        let codes = Set(issues.map(\.code))
        #expect(codes.isSuperset(of: [.duplicateHost, .malformedMetadata, .invalidPort]))
        #expect(issues.first { $0.code == .duplicateHost }?.severity == .error)
    }

    @Test func warnsAboutMissingIdentityAndProxy() {
        let sandbox = Sandbox()
        try! (sandbox.confText + "\nHost extra\n  HostName 1.2.3.4\n  IdentityFile ~/.ssh/nope\n  ProxyJump ghost\n").write(to: sandbox.paths.jumpConf, atomically: true, encoding: .utf8)
        let store = sandbox.store()
        let issues = Validator(paths: sandbox.paths).validate(document: store.document, catalog: store.catalog, catalogExists: true)
        #expect(issues.contains { $0.code == .missingIdentity && $0.severity == .warning })
        #expect(issues.contains { $0.code == .missingProxyJump })
    }

    @Test func draftValidation() {
        let sandbox = Sandbox()
        let store = sandbox.store()
        var draft = JumpConnection(hostAlias: "nw-gateway-acc", hostname: "10.0.0.l", user: "deploy", port: 70000, role: "Gateway")
        let v = DraftValidation(connection: draft, clientChosen: true, originalAlias: nil, existing: store.connections, paths: sandbox.paths)
        #expect(v.errors["alias"] != nil)
        #expect(v.freeAlias == "nw-gateway-acc-2")
        #expect(v.hostSuggestion == "10.0.0.1")
        #expect(v.errors["port"] != nil)
        draft.hostAlias = "nw new"
        #expect(DraftValidation(connection: draft, clientChosen: true, originalAlias: nil, existing: [], paths: sandbox.paths).errors["alias"] == "Host alias cannot contain spaces")
    }

    @Test func doctorOnHealthyConfig() {
        let sandbox = Sandbox()
        let report = Doctor.run(store: sandbox.store())
        #expect(!report.hasErrors, "\(report.rendered())")
        #expect(report.rendered().contains("✓ 6 connections"))
    }

    @Test func doctorFlagsMissingInclude() {
        let sandbox = Sandbox(sshConfig: "Host *\n  User me\n")
        #expect(Doctor.run(store: sandbox.store()).hasErrors)
        try! SSHInclude.addInclude(paths: sandbox.paths)
        #expect(SSHInclude.isIncluded(paths: sandbox.paths))
    }
}

@Suite struct ImportTests {
    @Test func classifiesAndEnriches() throws {
        let sandbox = Sandbox()
        try """
        Host *
          AddKeysToAgent yes

        Host fjord-queue-acc
          HostName 172.16.5.30
          User deploy

        Host github.com
          User git

        Host nw-db
          HostName 10.0.0.20
          User deploy

        Host old-web
          HostName 1.2.3.4
          Port 22x
        """.write(to: sandbox.paths.sshConfig, atomically: true, encoding: .utf8)
        let store = sandbox.store()
        let scan = ImportScanner.scan(files: [sandbox.paths.sshConfig], store: store)
        #expect(scan.native.map(\.alias) == ["fjord-queue-acc", "github.com"])
        #expect(scan.duplicates.map(\.alias) == ["nw-db"])
        #expect(scan.invalid.map(\.alias) == ["old-web"])
        let queue = scan.native[0]
        #expect(queue.clientName == "Fjord")
        #expect(queue.environmentCode == "acc")
        #expect(queue.role == "Queue")
        #expect(queue.include)
        #expect(!scan.native[1].include)

        let count = try store.importEntries(scan.native, clientCode: { _ in "x" })
        #expect(count == 1)
        #expect(sandbox.confText.contains("client=Fjord env=acc role=Queue"))
        #expect(sandbox.confText.contains("Host fjord-queue-acc\n  HostName 172.16.5.30"))
        let config = try String(contentsOf: sandbox.paths.sshConfig, encoding: .utf8)
        #expect(!config.contains("fjord-queue-acc"))
        #expect(config.contains("Host github.com"))
    }
}

@Suite struct ReachabilityTests {
    @Test func reportsRefusedAndUnresolvableHosts() {
        #expect(Reachability.tcpCheck(host: "127.0.0.1", port: 1, timeout: 1) == "Connection refused")
        #expect(Reachability.tcpCheck(host: "jump-check.invalid", port: 22, timeout: 1)?.hasPrefix("could not resolve") == true)
    }

    @Test func checksTheFirstProxyJumpHopJumpKnows() {
        let hop = JumpConnection(hostAlias: "qa-hop-\(UUID().uuidString.prefix(6))", hostname: "127.0.0.1", port: 1)
        let target = JumpConnection(hostAlias: "qa-target-\(UUID().uuidString.prefix(6))", hostname: "10.255.255.1", proxyJump: hop.hostAlias)
        let result = Reachability.check(target, timeout: 1, known: [hop, target])
        #expect(result.via == hop.hostAlias)
        #expect(result.host == "127.0.0.1")
        #expect(result.error == "Connection refused")
    }
}
