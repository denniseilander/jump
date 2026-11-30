import Foundation
import Testing
@testable import JumpCore

@Suite struct SearchTests {
    let sandbox = Sandbox()

    func resolve(_ query: String) -> Resolution { sandbox.store().resolve(query) }

    func uniqueAlias(_ query: String) -> String? {
        if case .unique(let connection) = resolve(query) { return connection.hostAlias }
        return nil
    }

    @Test func resolvesDailyQueries() {
        #expect(uniqueAlias("NW gateway acc") == "nw-gateway-acc")
        #expect(uniqueAlias("nw gateway acc") == "nw-gateway-acc")
        #expect(uniqueAlias("fj hub prod") == "fj-hub-prod")
        #expect(uniqueAlias("Fjord prod") == "fj-hub-prod")
        #expect(uniqueAlias("fj-hub-acc") == "fj-hub-acc")
    }

    @Test func aliasesOfEveryKind() {
        #expect(uniqueAlias("northwind gw acceptance") == "nw-gateway-acc")
        #expect(uniqueAlias("nw gate live") == "nw-gateway-prod")
        #expect(uniqueAlias("nw www acc") == "nw-web-acc")
    }

    @Test func environmentCodeDoesNotLeakIntoClientAlias() {
        let outcome = sandbox.store().searchEngine.search("acc", in: sandbox.store().connections)
        #expect(Set(outcome.matches.map(\.connection.hostAlias)) == ["nw-gateway-acc", "nw-web-acc", "fj-hub-acc"])
    }

    @Test func ambiguousQueriesDoNotAutoConnect() {
        guard case .ambiguous(let results) = resolve("gateway") else {
            Issue.record("expected ambiguity")
            return
        }
        #expect(results.count == 3)
        guard case .ambiguous = resolve("fj hub") else {
            Issue.record("expected ambiguity")
            return
        }
    }

    @Test func noMatchOffersCloseMatches() {
        guard case .none(let close) = resolve("nw database acc") else {
            Issue.record("expected no match")
            return
        }
        #expect(close.contains { $0.connection.hostAlias == "nw-gateway-acc" })
    }

    @Test func favoritesOnlyBreakTies() {
        let store = sandbox.store()
        store.setFavorite("nw-gateway-prod", true)
        let outcome = store.searchEngine.search("nw gateway acc", in: store.connections, favorites: store.favorites)
        #expect(outcome.matches.first?.connection.hostAlias == "nw-gateway-acc")
        let tie = store.searchEngine.search("nw gateway", in: store.connections, favorites: store.favorites)
        #expect(tie.matches.first?.connection.hostAlias == "nw-gateway-prod")
    }

    @Test func caseInsensitive() {
        #expect(uniqueAlias("FJORD HUB PROD") == "fj-hub-prod")
    }

    @Test func explainsMatches() {
        let store = sandbox.store()
        let result = store.searchEngine.search("nw gate acc", in: store.connections).matches.first!
        #expect(result.parts.map(\.field) == ["short code", "tag alias", "env code"])
        #expect(result.parts.map(\.value) == ["NW", "gateway", "Acceptatie"])
    }
}
