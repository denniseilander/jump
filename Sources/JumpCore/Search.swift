import Foundation

public struct SearchOptions: Codable, Hashable, Sendable {
    public var matchHosts: Bool
    public var matchDescriptions: Bool
    public var showCloseMatches: Bool

    public init(matchHosts: Bool = true, matchDescriptions: Bool = true, showCloseMatches: Bool = true) {
        self.matchHosts = matchHosts
        self.matchDescriptions = matchDescriptions
        self.showCloseMatches = showCloseMatches
    }
}

public struct MatchPart: Hashable, Sendable {
    public enum Strength: Int, Sendable, Comparable {
        case substring = 1, wordPrefix, prefix, exact
        public static func < (a: Strength, b: Strength) -> Bool { a.rawValue < b.rawValue }
    }

    public let token: String
    public let field: String
    public let value: String
    public let strength: Strength

    public var isExact: Bool { strength == .exact }
    public var explanation: String { "\(token) \(isExact ? "=" : "≈") \(value)" }
}

public struct JumpSearchResult: Identifiable, Hashable, Sendable {
    public let connection: JumpConnection
    public let parts: [MatchPart]
    public let missing: [String]
    public let score: Int
    public var id: String { connection.id }

    public init(connection: JumpConnection, parts: [MatchPart] = [], missing: [String] = [], score: Int = 0) {
        self.connection = connection
        self.parts = parts
        self.missing = missing
        self.score = score
    }

    public var isFull: Bool { missing.isEmpty }

    public var explanation: String {
        let matched = parts.map { "\($0.explanation) (\($0.field))" }
        let missed = missing.map { "no match for \($0)" }
        return (missed + matched).joined(separator: " · ")
    }
}

public struct SearchOutcome: Sendable {
    public let tokens: [String]
    public let matches: [JumpSearchResult]
    public let closeMatches: [JumpSearchResult]

    public var tokenExplanations: [MatchPart] {
        guard let first = matches.first else { return [] }
        return first.parts
    }
}

public struct SearchEngine: Sendable {
    public var catalog: Catalog
    public var options: SearchOptions

    public init(catalog: Catalog, options: SearchOptions = SearchOptions()) {
        self.catalog = catalog
        self.options = options
    }

    public static func tokenize(_ query: String) -> [String] {
        query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public func search(
        _ query: String,
        in connections: [JumpConnection],
        favorites: Set<String> = [],
        lastUsed: [String: Date] = [:]
    ) -> SearchOutcome {
        let tokens = Self.tokenize(query)
        guard !tokens.isEmpty else { return SearchOutcome(tokens: [], matches: [], closeMatches: []) }

        var envForToken: [String: Set<String>] = [:]
        var clientForToken: [String: Set<String>] = [:]
        for token in tokens {
            let envs = catalog.environments.filter { env in
                env.code.lowercased() == token || env.name.lowercased() == token || env.aliases.contains { $0.lowercased() == token }
            }
            if !envs.isEmpty { envForToken[token] = Set(envs.map(\.id)) }
            let clients = catalog.clients.filter { $0.code.lowercased() == token || $0.name.lowercased() == token }
            if !clients.isEmpty { clientForToken[token] = Set(clients.map(\.id)) }
        }

        var results: [JumpSearchResult] = []
        for connection in connections {
            let client = catalog.client(for: connection)
            let env = catalog.environment(code: connection.environmentCode)
            let fields = fields(for: connection, client: client, env: env)
            var parts: [MatchPart] = []
            var missing: [String] = []
            var score = 0
            for token in tokens {
                if let ids = envForToken[token], !ids.contains(env?.id ?? "") { missing.append(token); continue }
                if let ids = clientForToken[token], !ids.contains(client?.id ?? "") { missing.append(token); continue }
                var best: MatchPart?
                for field in fields {
                    guard let strength = Self.strength(of: token, in: field.value) else { continue }
                    if best == nil || strength > best!.strength {
                        best = MatchPart(token: token, field: field.kind, value: field.display, strength: strength)
                    }
                }
                if let best {
                    parts.append(best)
                    score += best.strength.rawValue
                    if best.field == "host alias", best.isExact { score += 2 }
                } else {
                    missing.append(token)
                }
            }
            if !parts.isEmpty {
                results.append(JumpSearchResult(connection: connection, parts: parts, missing: missing, score: score))
            }
        }

        results.sort { a, b in
            if a.parts.count != b.parts.count { return a.parts.count > b.parts.count }
            if a.score != b.score { return a.score > b.score }
            let favA = favorites.contains(a.connection.id), favB = favorites.contains(b.connection.id)
            if favA != favB { return favA }
            let lastA = lastUsed[a.connection.id] ?? .distantPast, lastB = lastUsed[b.connection.id] ?? .distantPast
            if lastA != lastB { return lastA > lastB }
            return a.connection.hostAlias < b.connection.hostAlias
        }

        let matches = results.filter(\.isFull)
        let close = options.showCloseMatches && tokens.count > 1
            ? Array(results.filter { !$0.isFull && $0.parts.count >= tokens.count - 1 }.prefix(5))
            : []
        return SearchOutcome(tokens: tokens, matches: matches, closeMatches: close)
    }

    struct Field {
        let kind: String
        let value: String
        let display: String
    }

    func fields(for connection: JumpConnection, client: JumpClient?, env: JumpEnvironment?) -> [Field] {
        var fields: [Field] = []
        func add(_ kind: String, _ value: String?, _ display: String? = nil) {
            guard let value, !value.isEmpty else { return }
            fields.append(Field(kind: kind, value: value.lowercased(), display: display ?? value))
        }
        add("host alias", connection.hostAlias)
        add("short code", client?.code ?? connection.shortCode)
        add("client", client?.name ?? connection.clientName)
        for alias in client?.aliases ?? [] { add("client alias", alias, client?.name) }
        add("env code", env?.code ?? connection.environmentCode, env?.name)
        add("environment", env?.name)
        for alias in env?.aliases ?? [] { add("env alias", alias, env?.name) }
        add("role", connection.resolvedRole)
        for name in connection.tags {
            let tag = catalog.tag(named: name)
            add("tag", tag?.name ?? name)
            for alias in tag?.aliases ?? [] { add("tag alias", alias, tag?.name) }
        }
        if options.matchHosts {
            add("host", connection.hostname)
            add("user", connection.user)
        }
        if options.matchDescriptions { add("description", connection.description, "description") }
        return fields
    }

    static func strength(of token: String, in value: String) -> MatchPart.Strength? {
        if value == token { return .exact }
        if value.hasPrefix(token) { return .prefix }
        if value.split(whereSeparator: { " -_.".contains($0) }).contains(where: { $0.hasPrefix(token) }) { return .wordPrefix }
        if token.count >= 3, value.contains(token) { return .substring }
        return nil
    }
}

public enum Resolution: Sendable {
    case unique(JumpConnection)
    case ambiguous([JumpSearchResult])
    case none(closeMatches: [JumpSearchResult])
}

public struct Resolver: Sendable {
    public let engine: SearchEngine

    public init(engine: SearchEngine) {
        self.engine = engine
    }

    public func resolve(
        _ query: String,
        in connections: [JumpConnection],
        favorites: Set<String> = [],
        lastUsed: [String: Date] = [:]
    ) -> Resolution {
        let tokens = SearchEngine.tokenize(query)
        if tokens.count == 1, let exact = connections.first(where: { $0.hostAlias.lowercased() == tokens[0] }) {
            return .unique(exact)
        }
        let outcome = engine.search(query, in: connections, favorites: favorites, lastUsed: lastUsed)
        switch outcome.matches.count {
        case 0: return .none(closeMatches: outcome.closeMatches)
        case 1: return .unique(outcome.matches[0].connection)
        default: return .ambiguous(outcome.matches)
        }
    }
}
