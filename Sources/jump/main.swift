import ArgumentParser
import Foundation
import JumpCore

struct Jump: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "jump",
        abstract: "Find, manage and open SSH connections from ~/.ssh/config.d/jump.conf.",
        discussion: """
        Examples:
          jump acme web prod         connect when exactly one connection matches
          jump                       interactive picker (recent first)
          jump -                     reconnect to the last host
          jump copy acme db prod     copy the ssh command
          jump open acme web prod    show it in Jump SSH.app
        """,
        version: jumpVersion,
        subcommands: [
            Connect.self, List.self, Show.self, Scan.self, Explain.self, Aliases.self, Ping.self, TunnelCommand.self,
            Recent.self, History.self, Copy.self, Open.self,
            Init.self, Add.self, BulkAdd.self, Edit.self, Rename.self, Delete.self, Tag.self, Describe.self, SetClient.self,
            Clients.self, Tags.self, Environments.self, Doctor.self, Config.self, OpenConfig.self,
        ],
        defaultSubcommand: Connect.self
    )
}

struct OutputOptions: ParsableArguments {
    @Flag(help: "Machine-readable JSON output.") var json = false
    @Flag(help: "Disable colors and styling.") var plain = false
    @Flag(name: .customLong("no-color"), help: "Disable colors.") var noColor = false
    @Option(help: "Limit the number of results shown.") var limit: Int?

    func apply() {
        if plain || noColor { Terminal.color = false }
    }
}

enum Terminal {
    nonisolated(unsafe) static var color = isatty(STDOUT_FILENO) == 1 && ProcessInfo.processInfo.environment["NO_COLOR"] == nil
    static let interactive = isatty(STDIN_FILENO) == 1 && isatty(STDERR_FILENO) == 1

    static func style(_ code: String, _ s: String) -> String { color ? "\u{1B}[\(code)m\(s)\u{1B}[0m" : s }
    static func bold(_ s: String) -> String { style("1", s) }
    static func dim(_ s: String) -> String { style("2", s) }
    static func red(_ s: String) -> String { style("31", s) }
    static func green(_ s: String) -> String { style("32", s) }
    static func yellow(_ s: String) -> String { style("33", s) }

    static func err(_ s: String) {
        FileHandle.standardError.write(Data((s + "\n").utf8))
    }

    static func prompt(_ s: String, default value: String? = nil) -> String? {
        let suffix = value.map { $0.isEmpty ? "" : " [\($0)]" } ?? ""
        FileHandle.standardError.write(Data("\(s)\(suffix): ".utf8))
        guard let line = readLine()?.trimmingCharacters(in: .whitespaces) else { return nil }
        return line.isEmpty ? value : line
    }

    static func confirm(_ s: String) -> Bool {
        FileHandle.standardError.write(Data("\(s) [y/N] ".utf8))
        return readLine()?.trimmingCharacters(in: .whitespaces).lowercased() == "y"
    }

    static func pad(_ s: String, _ width: Int) -> String {
        s.count >= width ? s : s + String(repeating: " ", count: width - s.count)
    }
}

func printJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    print(String(decoding: try encoder.encode(value), as: UTF8.self))
}

func printTable(_ header: [String], _ rows: [[String]], indent: String = "") {
    let widths = header.indices.map { i in max(header[i].count, rows.map { $0[i].count }.max() ?? 0) }
    func line(_ cells: [String]) -> String {
        indent + cells.enumerated().map { i, cell in i == cells.count - 1 ? cell : Terminal.pad(cell, widths[i]) }.joined(separator: "  ")
    }
    print(Terminal.dim(line(header)))
    for row in rows { print(line(row)) }
}

func loadStore() throws -> JumpStore {
    let store = JumpStore()
    try store.load()
    return store
}

func label(_ c: JumpConnection, in catalog: Catalog) -> String {
    let client = catalog.client(for: c)?.name ?? c.clientName ?? c.shortCode ?? "—"
    let env = catalog.environment(code: c.environmentCode)?.name ?? c.environmentCode ?? "—"
    return "\(client) / \(c.resolvedRole) / \(env)"
}

func suggestedCommand(for c: JumpConnection, store: JumpStore) -> String {
    let client = store.catalog.client(for: c)?.code ?? c.shortCode
    let env = store.catalog.environment(code: c.environmentCode)?.code ?? c.environmentCode
    return ["jump", client, slug(c.resolvedRole), env].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
}

func filterConnections(_ connections: [JumpConnection], store: JumpStore, env: String?, tag: String?, client: String?) -> [JumpConnection] {
    var list = connections
    if let env {
        let target = store.catalog.environment(code: env)?.id
        list = list.filter { $0.environmentCode?.lowercased() == env.lowercased() || (target != nil && store.catalog.environment(code: $0.environmentCode)?.id == target) }
    }
    if let tag {
        let target = store.catalog.tag(named: tag)?.id
        list = list.filter { $0.tags.contains { $0.lowercased() == tag.lowercased() || (target != nil && store.catalog.tag(named: $0)?.id == target) } }
    }
    if let client {
        let needle = client.lowercased()
        list = list.filter { c in
            let found = store.catalog.client(for: c)
            return found?.code.lowercased() == needle || found?.name.lowercased() == needle || c.shortCode?.lowercased() == needle
        }
    }
    return list
}

struct ConnectionJSON: Encodable {
    let id: String
    let alias: String
    let hostname: String
    let user: String?
    let port: Int
    let identityFile: String?
    let proxyJump: String?
    let client: String?
    let code: String?
    let env: String?
    let role: String
    let tags: [String]
    let description: String?
    let favorite: Bool
    let lastUsed: Date?
    let score: Int?
    let missing: [String]?
    let line: Int

    init(_ c: JumpConnection, store: JumpStore, result: JumpSearchResult? = nil) {
        id = c.id
        alias = c.hostAlias
        hostname = c.hostname
        user = c.user
        port = c.port ?? 22
        identityFile = c.identityFile
        proxyJump = c.proxyJump
        client = store.catalog.client(for: c)?.name ?? c.clientName
        code = store.catalog.client(for: c)?.code ?? c.shortCode
        env = c.environmentCode
        role = c.resolvedRole
        tags = c.tags
        description = c.description
        favorite = store.favorites.contains(c.id)
        lastUsed = store.lastUsed[c.id]
        score = result?.score
        missing = result.map(\.missing)
        line = c.line
    }
}

func choose(from results: [JumpSearchResult], store: JumpStore, query: String, header: String) throws -> JumpConnection {
    if Terminal.interactive {
        guard let picked = Picker(store: store, query: query).run() else { throw ExitCode(130) }
        return picked
    }
    Terminal.err(header + "\n")
    for (index, result) in results.enumerated() {
        Terminal.err("\(Terminal.pad("\(index + 1).", 4))\(label(result.connection, in: store.catalog))  \(Terminal.dim(result.connection.hostAlias))")
    }
    Terminal.err("\nRefine the query, pass the exact Host alias, or run in a terminal to pick.")
    throw ExitCode(2)
}

func findConnection(_ words: [String], store: JumpStore) throws -> JumpConnection {
    let text = words.joined(separator: " ")
    if let exact = store.connections.first(where: { $0.hostAlias == text }) { return exact }
    switch store.resolve(text) {
    case .unique(let connection): return connection
    case .ambiguous(let results): return try choose(from: results, store: store, query: text, header: "Multiple connections found:")
    case .none(let close):
        Terminal.err("No connection matches “\(text)”.")
        for result in close { Terminal.err("  \(label(result.connection, in: store.catalog))  \(Terminal.dim(result.connection.hostAlias))") }
        throw ExitCode(1)
    }
}

func preflight(_ connection: JumpConnection, skip: Bool, store: JumpStore) throws {
    let seconds = Reachability.precheckSeconds
    guard !skip, seconds > 0 else { return }
    let result = Reachability.check(connection, timeout: seconds, known: store.connections)
    guard let error = result.error else { return }
    Terminal.err(Terminal.red("✗") + " \(connection.hostAlias) → \(result.route) — \(error)")
    Terminal.err(Terminal.dim("  VPN off, or a firewall in the way? Retry with --no-check to let ssh try anyway."))
    throw ExitCode(1)
}

func execSSH(hostAlias: String, connection: JumpConnection?, store: JumpStore) -> Never {
    if let connection { store.recordConnect(connection, source: .cli) }
    let args = ["ssh"] + Settings.sshArguments(hostAlias: hostAlias)
    let cArgs = args.map { strdup($0) } + [nil]
    execv("/usr/bin/ssh", cArgs)
    Terminal.err("jump: could not start /usr/bin/ssh: \(String(cString: strerror(errno)))")
    exit(1)
}

func lastConnection(_ store: JumpStore) -> JumpConnection? {
    store.history.lazy.compactMap { store.connection(id: $0.connectionID) ?? store.connection(id: $0.hostAlias) }.first
}

struct Connect: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "connect",
        abstract: "Search and connect (the default command). `jump -` reconnects to the last host."
    )

    @Argument(help: "Search terms: client code, role, environment, tag, alias…") var query: [String] = []
    @Flag(help: "Always choose from the picker, even when one connection matches.") var pick = false
    @Flag(name: .customLong("print"), help: "Print the ssh command instead of running it.") var printOnly = false
    @Flag(name: .customLong("no-check"), help: "Skip the quick reachability check before ssh.") var noCheck = false
    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        let text = query.joined(separator: " ")

        if text == "-" {
            guard let last = lastConnection(store) else {
                Terminal.err("No previous connection in history.")
                throw ExitCode(1)
            }
            return try finish(last, store: store)
        }

        if output.json {
            let outcome = store.searchEngine.search(text, in: store.connections, favorites: store.favorites, lastUsed: store.lastUsed)
            let results = text.isEmpty ? store.connections.map { JumpSearchResult(connection: $0) } : outcome.matches + outcome.closeMatches
            struct Out: Encodable { let query: String; let matches: [ConnectionJSON] }
            let limited = output.limit.map { Array(results.prefix($0)) } ?? results
            try printJSON(Out(query: text, matches: limited.map { ConnectionJSON($0.connection, store: store, result: $0) }))
            return
        }

        if text.isEmpty || pick {
            guard Terminal.interactive else {
                if text.isEmpty { return try List.render(store: store, connections: store.connections, output: output, query: "") }
                throw ValidationError("--pick needs an interactive terminal")
            }
            guard let picked = Picker(store: store, query: text).run() else { throw ExitCode(130) }
            return try finish(picked, store: store)
        }

        switch store.resolve(text) {
        case .unique(let found):
            try finish(found, store: store)
        case .ambiguous(let results):
            try finish(try choose(from: results, store: store, query: text, header: "Multiple connections found:"), store: store)
        case .none(let close):
            if query.count == 1, Validator.hostsOutsideJump(paths: store.paths).contains(text), !text.contains(where: { "*?!".contains($0) }) {
                if printOnly { return print(Settings.sshCommand(hostAlias: text)) }
                execSSH(hostAlias: text, connection: nil, store: store)
            }
            Terminal.err("No connection matches “\(text)”.")
            if !close.isEmpty {
                Terminal.err("\nClose matches:")
                for result in close {
                    Terminal.err("  \(label(result.connection, in: store.catalog))  \(Terminal.dim(result.connection.hostAlias))  \(Terminal.dim("missing " + result.missing.joined(separator: ", ")))")
                }
            }
            throw ExitCode(1)
        }
    }

    func finish(_ connection: JumpConnection, store: JumpStore) throws {
        if printOnly { return print(connection.sshCommand) }
        try preflight(connection, skip: noCheck, store: store)
        execSSH(hostAlias: connection.hostAlias, connection: connection, store: store)
    }
}

struct List: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List connections grouped by client, optionally filtered.")

    @Argument(help: "Optional search terms.") var query: [String] = []
    @Option(help: "Only this environment code.") var env: String?
    @Option(help: "Only connections with this tag.") var tag: String?
    @Option(help: "Only this client (name or code).") var client: String?
    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        let text = query.joined(separator: " ")
        let base = text.isEmpty
            ? store.connections
            : store.searchEngine.search(text, in: store.connections, favorites: store.favorites, lastUsed: store.lastUsed).matches.map(\.connection)
        try Self.render(store: store, connections: filterConnections(base, store: store, env: env, tag: tag, client: client), output: output, query: text)
    }

    static func render(store: JumpStore, connections all: [JumpConnection], output: OutputOptions, query: String) throws {
        let connections = output.limit.map { Array(all.prefix($0)) } ?? all
        if output.json { return try printJSON(connections.map { ConnectionJSON($0, store: store) }) }
        guard !connections.isEmpty else {
            Terminal.err(query.isEmpty ? "No connections found." : "No connection matches “\(query)”.")
            throw ExitCode(1)
        }
        let groups = Dictionary(grouping: connections) { store.catalog.client(for: $0)?.id ?? ($0.clientName ?? "—") }
        let order = store.catalog.clients.map(\.id) + groups.keys.filter { key in !store.catalog.clients.contains { $0.id == key } }.sorted()
        var first = true
        for key in order {
            guard let list = groups[key] else { continue }
            if !first { print("") }
            first = false
            let client = store.catalog.clients.first { $0.id == key }
            print(Terminal.bold(client.map { "\($0.name) (\($0.code))" } ?? key))
            printTable(["  ALIAS", "ROLE", "ENV", "USER@HOST", "TAGS"], list.map { c in
                [(store.favorites.contains(c.id) ? "★ " : "  ") + c.hostAlias, c.resolvedRole, c.environmentCode ?? "—", c.userAtHost, c.displayTags.joined(separator: ", ")]
            }, indent: "  ")
        }
    }
}

struct Show: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show one connection and its SSH config block.")

    @Argument(help: "Host alias or query.") var query: [String]
    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        let c = try findConnection(query, store: store)
        if output.json { return try printJSON(ConnectionJSON(c, store: store)) }
        let client = store.catalog.client(for: c)
        let env = store.catalog.environment(code: c.environmentCode)
        let fields: [(String, String?)] = [
            ("Client", client.map { "\($0.name) · \($0.code)" } ?? c.clientName),
            ("Environment", env.map { "\($0.name) · \($0.code)" } ?? c.environmentCode),
            ("Role", c.resolvedRole),
            ("Host alias", c.hostAlias),
            ("HostName", c.hostname),
            ("User", c.user),
            ("Port", String(c.port ?? 22)),
            ("Identity", c.identityFile),
            ("ProxyJump", c.proxyJump),
            ("Tags", c.displayTags.isEmpty ? nil : c.displayTags.joined(separator: ", ")),
            ("Description", c.description),
            ("Favourite", store.favorites.contains(c.id) ? "yes" : nil),
            ("Last used", store.lastUsed[c.id].map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) }),
            ("Source", "\(store.paths.abbreviate(store.paths.jumpConf)):\(c.line)"),
        ]
        print(Terminal.bold(label(c, in: store.catalog)) + "\n")
        for (key, value) in fields {
            guard let value, !value.isEmpty else { continue }
            print("  \(Terminal.dim(Terminal.pad(key, 13)))\(value)")
        }
        if let entry = store.document.entry(alias: c.hostAlias) {
            print("\n" + entry.renderedLines().map { "  " + $0 }.joined(separator: "\n"))
        }
        let command = suggestedCommand(for: c, store: store)
        let unique: Bool = if case .unique(let found) = store.resolve(String(command.dropFirst(5))), found.id == c.id { true } else { false }
        print("\n  \(Terminal.dim("$")) \(command)  \(Terminal.dim(unique ? "resolves uniquely" : "ambiguous — use jump \(c.hostAlias)"))")
    }
}

struct Scan: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Scan SSH config files and report what Jump sees.")

    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        let files = ImportScanner.defaultFiles(paths: store.paths)
        let scan = ImportScanner.scan(files: files, store: store)
        struct Out: Encodable {
            let sshConfig: String
            let includesJumpConf: Bool
            let files: [String: Int]
            let hosts: Int
            let managed: Int
            let native: Int
            let patterns: Int
            let invalid: Int
            let catalog: String
            let history: String
        }
        let out = Out(
            sshConfig: store.paths.sshConfig.path(percentEncoded: false),
            includesJumpConf: SSHInclude.isIncluded(paths: store.paths),
            files: Dictionary(uniqueKeysWithValues: scan.files.map { ($0.key.path(percentEncoded: false), $0.value) }),
            hosts: scan.candidates.count,
            managed: scan.managed.count,
            native: scan.native.count + scan.duplicates.count,
            patterns: scan.candidates.filter { $0.kind == .pattern }.count,
            invalid: scan.invalid.count,
            catalog: store.paths.catalog.path(percentEncoded: false),
            history: store.paths.history.path(percentEncoded: false)
        )
        if output.json { return try printJSON(out) }
        print(Terminal.bold("Jump scan") + "\n")
        let p = store.paths
        let rows: [(String, String)] = [
            ("SSH config", p.abbreviate(p.sshConfig) + (out.includesJumpConf ? "  includes jump.conf" : "  " + Terminal.yellow("does not include jump.conf"))),
        ] + files.map { ("File", "\(p.abbreviate($0))  \(scan.files[$0] ?? 0) hosts") } + [
            ("Hosts found", "\(out.hosts)"),
            ("Managed", "\(out.managed)"),
            ("Native", "\(out.native)" + (out.native > 0 ? "  enrich them in Jump SSH.app › Import SSH config" : "")),
            ("Patterns", "\(out.patterns)"),
            ("Invalid", "\(out.invalid)"),
            ("Catalog", p.abbreviate(p.catalog) + (store.catalogExists ? "" : "  (derived, not written yet — jump init)")),
            ("History", p.abbreviate(p.history)),
        ]
        for (key, value) in rows { print("  \(Terminal.dim(Terminal.pad(key, 13)))\(value)") }
    }
}

struct Explain: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Explain how a query is matched and ranked.")

    @Argument var query: [String]
    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        let text = query.joined(separator: " ")
        let outcome = store.searchEngine.search(text, in: store.connections, favorites: store.favorites, lastUsed: store.lastUsed)
        let ranked = outcome.matches + outcome.closeMatches
        if output.json {
            struct Part: Encodable { let token, field, value, strength: String }
            struct Row: Encodable { let alias: String; let score: Int; let full: Bool; let parts: [Part]; let missing: [String] }
            return try printJSON(ranked.prefix(output.limit ?? 10).map { r in
                Row(alias: r.connection.hostAlias, score: r.score, full: r.isFull,
                    parts: r.parts.map { Part(token: $0.token, field: $0.field, value: $0.value, strength: "\($0.strength)") }, missing: r.missing)
            })
        }
        print("Tokens: " + outcome.tokens.map { Terminal.bold($0) }.joined(separator: " ") + "\n")
        guard let best = ranked.first else {
            print("Nothing matches.")
            throw ExitCode(1)
        }
        print("Best match: \(Terminal.bold(best.connection.hostAlias))  \(Terminal.dim(label(best.connection, in: store.catalog)))\n")
        printTable(["TOKEN", "MATCHED", "FIELD", "HOW", "POINTS"],
                   best.parts.map { [$0.token, $0.value, $0.field, "\($0.strength)", "+\($0.strength.rawValue)"] } + best.missing.map { [$0, "—", "—", "no match", "0"] },
                   indent: "  ")
        print("\n  Score \(best.score) · \(outcome.matches.count) full match\(outcome.matches.count == 1 ? "" : "es")")
        let resolution: String = switch store.resolve(text) {
        case .unique(let c): Terminal.green("✓ connects directly to \(c.hostAlias)")
        case .ambiguous(let r): Terminal.yellow("! ambiguous — \(r.count) connections match, jump shows a picker")
        case .none: Terminal.red("✗ no full match")
        }
        print("  \(resolution)")
        if ranked.count > 1 {
            print("\nRanking")
            printTable(["#", "ALIAS", "SCORE", "MATCH"], ranked.prefix(output.limit ?? 8).enumerated().map { i, r in
                ["\(i + 1)", r.connection.hostAlias, "\(r.score)", r.isFull ? "full" : "missing " + r.missing.joined(separator: ", ")]
            }, indent: "  ")
        }
    }
}

struct Aliases: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print host aliases, one per line (for scripting).")

    @Option(help: "Only this environment code.") var env: String?
    @Option(help: "Only connections with this tag.") var tag: String?
    @Option(help: "Only this client (name or code).") var client: String?

    func run() throws {
        let store = try loadStore()
        for c in filterConnections(store.connections, store: store, env: env, tag: tag, client: client) { print(c.hostAlias) }
    }
}

struct Ping: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Check TCP reachability of a host (or its first ProxyJump hop).")

    @Argument(help: "Host alias or query.") var query: [String]
    @Option(help: "Timeout in seconds.") var timeout: Double = 5
    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        let c = try findConnection(query, store: store)
        let result = Reachability.check(c, timeout: timeout, known: store.connections)
        let route = "\(c.hostAlias) → \(result.route)"
        if output.json {
            struct Out: Encodable { let alias, host: String; let port: Int; let via: String?; let reachable: Bool; let ms: Int; let error: String?; let skipped: Bool }
            try printJSON(Out(alias: c.hostAlias, host: result.host, port: result.port, via: result.via, reachable: result.reachable,
                              ms: result.milliseconds, error: result.error, skipped: result.skipped))
        } else if result.skipped {
            print(Terminal.yellow("!") + " \(c.hostAlias) uses a ProxyCommand — Jump can't check it without running ssh")
        } else if let error = result.error {
            print(Terminal.red("✗") + " \(route) — \(error)")
            print(Terminal.dim("  hint: check VPN or firewall rules"))
        } else {
            print(Terminal.green("✓") + " \(route) reachable in \(result.milliseconds) ms")
        }
        if !result.reachable { throw ExitCode(1) }
    }
}

struct TunnelCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "tunnel",
        abstract: "Open the saved tunnels of a connection, or the ones you pass, until Ctrl-C.",
        discussion: """
          jump tunnel nw db prod                  the tunnels saved for it in the app
          jump tunnel nw db prod -L 5433:5432     localhost:5433 → localhost:5432 on the server
          jump tunnel nw gateway acc -D 1080      SOCKS proxy on 127.0.0.1:1080
          """
    )

    @Argument(help: "Host alias or query.") var query: [String]
    @Option(name: .customShort("L"), help: "Forward a local port: local:remote or local:host:remote.") var forward: [String] = []
    @Option(name: .customShort("D"), help: "Open a SOCKS proxy on this local port.") var socks: [Int] = []

    func run() throws {
        let store = try loadStore()
        let c = try findConnection(query, store: store)
        var tunnels: [JumpTunnel] = []
        for spec in forward {
            guard let tunnel = JumpTunnel.parseForward(spec, connectionID: c.id) else {
                throw ValidationError("-L \(spec): use local:remote or local:host:remote, e.g. 5433:5432")
            }
            tunnels.append(tunnel)
        }
        tunnels += socks.map { JumpTunnel(connectionID: c.id, kind: .socks, localPort: $0) }
        if tunnels.isEmpty { tunnels = store.tunnels(of: c) }
        guard !tunnels.isEmpty else {
            Terminal.err("No saved tunnels for \(c.hostAlias). Add one in the app, or pass -L 5433:5432 or -D 1080.")
            throw ExitCode(1)
        }
        if let error = tunnels.compactMap(\.validationError).first { throw ValidationError(error) }
        for tunnel in tunnels { print(Terminal.green("→") + " \(tunnel.title)  \(Terminal.dim(tunnel.localAddress))") }
        print(Terminal.dim("  via \(c.hostAlias) · Ctrl-C stops"))
        fflush(stdout)
        let args = ["ssh"] + JumpTunnel.sshArguments(alias: c.hostAlias, tunnels: tunnels, interactive: true)
        let cArgs = args.map { strdup($0) } + [nil]
        execv("/usr/bin/ssh", cArgs)
        Terminal.err("jump: could not start /usr/bin/ssh: \(String(cString: strerror(errno)))")
        throw ExitCode(1)
    }
}

struct RecentItem: Encodable {
    let alias: String
    let target: String
    let lastUsed: Date
    let count: Int
}

func recentItems(_ store: JumpStore) -> [(item: RecentItem, connection: JumpConnection?)] {
    var order: [String] = []
    var byKey: [String: (date: Date, count: Int, alias: String)] = [:]
    for entry in store.history {
        let key = store.connection(id: entry.connectionID)?.id ?? entry.hostAlias
        if let existing = byKey[key] {
            byKey[key] = (existing.date, existing.count + entry.count, existing.alias)
        } else {
            order.append(key)
            byKey[key] = (entry.connectedAt, entry.count, entry.hostAlias)
        }
    }
    return order.compactMap { key in
        guard let value = byKey[key] else { return nil }
        let connection = store.connection(id: key)
        return (RecentItem(alias: connection?.hostAlias ?? value.alias, target: connection?.userAtHost ?? value.alias, lastUsed: value.date, count: value.count), connection)
    }
}

struct Recent: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List recent hosts; `jump recent 2` connects to the 2nd.")

    @Argument(help: "Connect to the nth recent host.") var index: Int?
    @Flag(name: .customLong("print"), help: "Print the ssh command instead of running it.") var printOnly = false
    @Flag(name: .customLong("no-check"), help: "Skip the quick reachability check before ssh.") var noCheck = false
    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        let items = Array(recentItems(store).prefix(output.limit ?? 10))
        if let index {
            guard items.indices.contains(index - 1) else { throw ValidationError("invalid index \(index) (1-\(items.count))") }
            let item = items[index - 1]
            if printOnly { return print(Settings.sshCommand(hostAlias: item.item.alias)) }
            if let connection = item.connection { try preflight(connection, skip: noCheck, store: store) }
            execSSH(hostAlias: item.item.alias, connection: item.connection, store: store)
        }
        if output.json { return try printJSON(items.map(\.item)) }
        guard !items.isEmpty else { return print("No connections yet.") }
        printTable(["#", "ALIAS", "TARGET", "LAST USED", "COUNT"], items.enumerated().map { i, pair in
            ["\(i + 1)", pair.item.alias, pair.item.target, shortAgo(pair.item.lastUsed), "\(pair.item.count)"]
        })
    }
}

func shortAgo(_ date: Date) -> String {
    let seconds = Date().timeIntervalSince(date)
    if seconds < 60 { return "just now" }
    if seconds < 3600 { return "\(Int(seconds / 60))m ago" }
    if seconds < 86_400 { return "\(Int(seconds / 3600))h ago" }
    if seconds < 7 * 86_400 { return "\(Int(seconds / 86_400))d ago" }
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter.string(from: date)
}

struct History: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show connection history (app, Quick Jump and CLI).")

    @Flag(help: "Remove all history entries.") var clear = false
    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        if clear {
            guard !Terminal.interactive || Terminal.confirm("Clear all \(store.history.count) history entries?") else { throw ExitCode(1) }
            store.clearHistory()
            return print("History cleared.")
        }
        let entries = Array(store.history.prefix(output.limit ?? 50))
        if output.json {
            struct Out: Encodable { let alias: String; let connectedAt: Date; let source: String }
            return try printJSON(entries.map { Out(alias: $0.hostAlias, connectedAt: $0.connectedAt, source: $0.source.rawValue) })
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        printTable(["WHEN", "ALIAS", "CONNECTION", "SOURCE"], entries.map { e in
            let c = store.connection(id: e.connectionID) ?? store.connection(id: e.hostAlias)
            return [formatter.string(from: e.connectedAt), e.hostAlias, c.map { label($0, in: store.catalog) } ?? "no longer in jump.conf", e.source.rawValue]
        })
    }
}

func copyToClipboard(_ text: String) throws {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/pbcopy")
    let pipe = Pipe()
    process.standardInput = pipe
    try process.run()
    pipe.fileHandleForWriting.write(Data(text.utf8))
    try pipe.fileHandleForWriting.close()
    process.waitUntilExit()
}

struct Copy: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Copy the SSH command for a connection to the clipboard.")

    @Argument var query: [String]
    @Flag(name: .customLong("user-host"), help: "Copy user@host instead.") var userHost = false
    @Flag(name: .customLong("jump"), help: "Copy the jump command instead.") var jumpCommand = false

    func run() throws {
        let store = try loadStore()
        let c = try findConnection(query, store: store)
        let text = userHost ? c.userAtHost : jumpCommand ? suggestedCommand(for: c, store: store) : c.sshCommand
        try copyToClipboard(text)
        print("Copied: \(text)")
    }
}

func openInApp(path: String, query: [URLQueryItem] = []) throws {
    var components = URLComponents()
    components.scheme = Settings.urlScheme
    components.host = "open"
    components.path = path
    components.queryItems = query.isEmpty ? nil : query
    guard let url = components.url else { throw ValidationError("could not build jump:// URL") }
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/open")
    process.arguments = [url.absoluteString]
    process.standardError = Pipe()
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        Terminal.err("Could not open Jump SSH.app — is it installed? (\(url.absoluteString))")
        throw ExitCode(1)
    }
}

struct Open: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Show a connection, client or search in Jump SSH.app.")

    @Argument(help: "Host alias, client code or query; empty opens the app.") var query: [String] = []
    @Flag(help: "Open the editor for the connection.") var edit = false
    @Flag(help: "Show the query as a search in the app instead of resolving it.") var search = false

    func run() throws {
        let text = query.joined(separator: " ")
        if text.isEmpty { return try openInApp(path: "/") }
        if search { return try openInApp(path: "/search", query: [URLQueryItem(name: "q", value: text)]) }
        let store = try loadStore()
        if !edit, let client = store.catalog.clients.first(where: { $0.code.lowercased() == text.lowercased() || $0.name.lowercased() == text.lowercased() }) {
            return try openInApp(path: "/client/\(client.id)")
        }
        let c = try findConnection(query, store: store)
        try openInApp(path: "/connection/\(c.hostAlias)", query: edit ? [URLQueryItem(name: "action", value: "edit")] : [])
    }
}

struct Init: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Create jump.conf and catalog.json, and make OpenSSH include jump.conf.")

    @Flag(name: [.short, .long], help: "Don't ask before adding the Include line.") var yes = false

    func run() throws {
        let store = JumpStore()
        try store.load()
        let p = store.paths
        if store.revision.exists {
            print(Terminal.green("✓") + " \(p.abbreviate(p.jumpConf)) exists")
        } else {
            try store.mutate { $0 = SSHConfigDocument(parsing: "# Managed by Jump. Hand edits are detected and kept.\n") }
            print(Terminal.green("✓") + " created \(p.abbreviate(p.jumpConf)) (600)")
        }
        if SSHInclude.isIncluded(paths: p) {
            print(Terminal.green("✓") + " ~/.ssh/config includes it")
        } else if yes || (Terminal.interactive && Terminal.confirm("Add “\(SSHInclude.includeLine)” to the top of ~/.ssh/config?")) {
            try SSHInclude.addInclude(paths: p)
            print(Terminal.green("✓") + " added Include to ~/.ssh/config (backup: ~/.ssh/config.jump-backup)")
        } else {
            print(Terminal.yellow("!") + " ~/.ssh/config does not include jump.conf. Add this line at the top:\n  \(SSHInclude.includeLine)")
        }
        if !store.catalogExists {
            try store.saveCatalog(store.catalog)
            print(Terminal.green("✓") + " wrote \(p.abbreviate(p.catalog)) (\(store.catalog.clients.count) clients, \(store.catalog.environments.count) environments, \(store.catalog.tags.count) tags)")
        } else {
            print(Terminal.green("✓") + " \(p.abbreviate(p.catalog)) exists")
        }
    }
}

func ask(_ value: String?, _ question: String, flag: String, default fallback: String? = nil) throws -> String {
    if let value, !value.isEmpty { return value }
    guard Terminal.interactive else {
        if let fallback, !fallback.isEmpty { return fallback }
        throw ValidationError("missing --\(flag)")
    }
    guard let answer = Terminal.prompt(question, default: fallback), !answer.isEmpty else { throw ExitCode(1) }
    return answer
}

func suggestedCode(_ name: String) -> String {
    let words = name.split(whereSeparator: \.isWhitespace)
    return words.count > 1 ? words.map { String($0.prefix(1)) }.joined().uppercased() : String(name.prefix(3)).lowercased()
}

func registerClientIfNew(_ name: String, code: String, store: JumpStore) throws {
    var catalog = store.catalogFile ?? store.catalog
    guard !catalog.clients.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return }
    catalog.clients.append(JumpClient(name: name, code: code))
    try store.saveCatalog(catalog)
}

struct Add: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Add a managed connection (asks for anything not passed as a flag).")

    @Option(help: "Client or project name or short code.") var client: String?
    @Option(help: "Short code for a new client (derived from the name when omitted).") var code: String?
    @Option(help: "Environment code, e.g. acc or prod.") var env: String?
    @Option(help: "Role, e.g. Gateway or Database.") var role: String?
    @Option(help: "HostName (IP address or DNS name).") var host: String?
    @Option(help: "Remote user.") var user: String?
    @Option var port: Int?
    @Option(help: "IdentityFile path.") var identity: String?
    @Option(help: "ProxyJump host alias.") var proxy: String?
    @Option(help: "Extra comma-separated tags.") var tags: String?
    @Option(help: "Host alias; derived from code-role-env when omitted.") var alias: String?
    @Option var description: String?
    @Flag(help: "Show the entry without writing it.") var dryRun = false

    func run() throws {
        let store = try loadStore()
        if client == nil, Terminal.interactive, !store.catalog.clients.isEmpty {
            Terminal.err(Terminal.dim("Clients: " + store.catalog.clients.map { "\($0.code)=\($0.name)" }.joined(separator: ", ")))
        }
        let clientInput = try ask(client, "Client", flag: "client")
        let known = store.catalog.clients.first { $0.name.caseInsensitiveCompare(clientInput) == .orderedSame || $0.code.caseInsensitiveCompare(clientInput) == .orderedSame }
        let name = known?.name ?? clientInput
        let code = try known?.code ?? ask(self.code, "Short code for \(name)", flag: "code", default: suggestedCode(name))
        let envInput = try ask(env, "Environment [\(store.catalog.environments.map(\.code).joined(separator: "/"))]", flag: "env")
        let envCode = store.catalog.environment(code: envInput)?.code ?? envInput
        let roleValue = try ask(role, "Role (e.g. Gateway, Web, Database)", flag: "role")
        let hostValue = try ask(host, "HostName", flag: "host")
        let siblings = known.map { store.catalog.connections(of: $0, in: store.connections) } ?? []
        let userDefault = Dictionary(grouping: siblings.compactMap(\.user), by: { $0 }).max { $0.value.count < $1.value.count }?.key
        let userValue = try ask(user, "User", flag: "user", default: userDefault)
        let identityValue = identity ?? (Terminal.interactive && host == nil ? Terminal.prompt("IdentityFile", default: Settings.defaultIdentity) : Settings.defaultIdentity)
        var seen = Set<String>()
        let allTags = ([code, slug(roleValue)] + JumpMetadata.splitList(tags).map { $0.lowercased() } + [envCode]).filter { seen.insert($0.lowercased()).inserted }
        let connection = JumpConnection(
            hostAlias: alias ?? [code, roleValue, envCode].map(slug).joined(separator: "-"),
            hostname: hostValue, user: userValue, port: port ?? 22,
            identityFile: identityValue?.isEmpty == true ? nil : identityValue, proxyJump: proxy,
            shortCode: code, clientName: name, environmentCode: envCode, role: roleValue, tags: allTags,
            description: description ?? "\(roleValue) connection for \(name) [\(envCode)]"
        )
        let check = DraftValidation(connection: connection, clientChosen: true, originalAlias: nil, existing: store.connections, paths: store.paths)
        guard check.isValid else {
            for (field, message) in check.errors.sorted(by: { $0.key < $1.key }) { Terminal.err(Terminal.red("✗ ") + "\(field): \(message)") }
            throw ExitCode(1)
        }
        for message in check.warnings.values { Terminal.err(Terminal.yellow("! ") + message) }
        if dryRun { return print(connection.makeEntry(assignID: false, writeShortCode: store.writeShortCodes).renderedLines().joined(separator: "\n")) }
        try store.save(connection, replacing: nil)
        try registerClientIfNew(name, code: code, store: store)
        print(Terminal.green("✓") + " added \(connection.hostAlias) to \(store.paths.abbreviate(store.paths.jumpConf))")
        print(Terminal.dim("  $ \(suggestedCommand(for: connection, store: store))"))
    }
}

struct BulkAdd: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "bulk-add",
        abstract: "Add one connection per environment from a template. Use {env} as placeholder."
    )

    @Option(help: "Client or project name or short code.") var client: String?
    @Option(help: "Short code for a new client (derived from the name when omitted).") var code: String?
    @Option(help: "Role, e.g. Gateway.") var role: String?
    @Option(help: "Comma-separated environment codes, e.g. prod,acc,test.") var envs: String?
    @Option(name: .customLong("host"), help: "HostName template, e.g. {env}-gateway.example.nl.") var hostTemplate: String?
    @Option(name: .customLong("user"), help: "User template, e.g. deploy_{env}.") var userTemplate: String?
    @Option(help: "IdentityFile path.") var identity: String?
    @Option var port: Int = 22
    @Option(help: "Extra comma-separated tags.") var tags: String?
    @Flag(help: "Show what would be written.") var dryRun = false

    func run() throws {
        let store = try loadStore()
        if Terminal.interactive, hostTemplate == nil { Terminal.err(Terminal.dim("Templates: use {env} as placeholder.")) }
        let clientInput = try ask(client, "Client", flag: "client")
        let known = store.catalog.clients.first { $0.name.caseInsensitiveCompare(clientInput) == .orderedSame || $0.code.caseInsensitiveCompare(clientInput) == .orderedSame }
        let name = known?.name ?? clientInput
        let code = try known?.code ?? ask(self.code, "Short code for \(name)", flag: "code", default: suggestedCode(name))
        let roleValue = try ask(role, "Role", flag: "role")
        let envList = JumpMetadata.splitList(try ask(envs, "Environments", flag: "envs", default: store.catalog.environments.map(\.code).joined(separator: ",")).replacingOccurrences(of: " ", with: ","))
        let hostValue = try ask(hostTemplate, "HostName template (e.g. {env}-\(slug(roleValue)).example.nl)", flag: "host")
        let userValue = try ask(userTemplate, "User template (e.g. deploy_{env})", flag: "user")
        let identityValue = identity ?? (Terminal.interactive ? Terminal.prompt("IdentityFile", default: Settings.defaultIdentity) : Settings.defaultIdentity)
        var created: [JumpConnection] = []
        for envInput in envList {
            let envCode = store.catalog.environment(code: envInput)?.code ?? envInput
            let aliasValue = [code, roleValue, envCode].map(slug).joined(separator: "-")
            if store.connections.contains(where: { $0.hostAlias == aliasValue }) {
                print(Terminal.yellow("-") + " skip \(aliasValue) (exists)")
                continue
            }
            var seen = Set<String>()
            let allTags = ([code, slug(roleValue)] + JumpMetadata.splitList(tags) + [envCode]).filter { seen.insert($0.lowercased()).inserted }
            let connection = JumpConnection(
                hostAlias: aliasValue, hostname: hostValue.replacingOccurrences(of: "{env}", with: envCode),
                user: userValue.replacingOccurrences(of: "{env}", with: envCode), port: port,
                identityFile: identityValue?.isEmpty == true ? nil : identityValue,
                shortCode: code, clientName: name, environmentCode: envCode, role: roleValue, tags: allTags,
                description: "\(roleValue) connection for \(name) [\(envCode)]"
            )
            let check = DraftValidation(connection: connection, clientChosen: true, originalAlias: nil, existing: store.connections + created, paths: store.paths)
            guard check.isValid else {
                Terminal.err(Terminal.red("✗ ") + "\(aliasValue): " + check.errors.values.joined(separator: "; "))
                throw ExitCode(1)
            }
            created.append(connection)
        }
        if dryRun {
            for c in created { print(c.makeEntry(assignID: false, writeShortCode: store.writeShortCodes).renderedLines().joined(separator: "\n") + "\n") }
            return
        }
        guard !created.isEmpty else { return print("Nothing to add.") }
        try store.mutate { doc in
            for c in created { doc.append(c.makeEntry(writeShortCode: store.writeShortCodes)) }
        }
        try registerClientIfNew(name, code: code, store: store)
        print(Terminal.green("✓") + " added \(created.count) host\(created.count == 1 ? "" : "s"): \(created.map(\.hostAlias).joined(separator: ", "))")
    }
}

struct Edit: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Edit a connection in $EDITOR (or in Jump SSH.app with --app), then validate.")

    @Argument(help: "Host alias or query.") var query: [String]
    @Flag(help: "Open the editor in Jump SSH.app instead.") var app = false

    func run() throws {
        let store = try loadStore()
        let c = try findConnection(query, store: store)
        if app { return try openInApp(path: "/connection/\(c.hostAlias)", query: [URLQueryItem(name: "action", value: "edit")]) }
        let editor = ProcessInfo.processInfo.environment["VISUAL"] ?? ProcessInfo.processInfo.environment["EDITOR"] ?? "vi"
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "\(editor) +\(c.line) \"$1\"", "jump-edit", store.paths.jumpConf.path(percentEncoded: false)]
        try process.run()
        process.waitUntilExit()
        try store.load()
        let errors = Validator(paths: store.paths).validate(document: store.document, catalog: store.catalog, catalogExists: store.catalogExists).filter { $0.severity == .error }
        if errors.isEmpty { return print(Terminal.green("✓") + " jump.conf is valid") }
        for issue in errors { Terminal.err(Terminal.red("✗ ") + "jump.conf:\(issue.line ?? 0)  \(issue.message)") }
        throw ExitCode(1)
    }
}

func modify(_ alias: String, store: JumpStore, _ change: (inout JumpConnection) -> Void) throws -> JumpConnection {
    guard var c = store.connections.first(where: { $0.hostAlias == alias }) else {
        Terminal.err("No connection with Host alias \(alias).")
        throw ExitCode(1)
    }
    change(&c)
    try store.save(c, replacing: alias)
    return c
}

struct Rename: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Rename a Host alias (ProxyJump references follow).")

    @Argument var old: String
    @Argument var new: String

    func run() throws {
        let store = try loadStore()
        if let problem = Validator.hostAliasProblem(new) { throw ValidationError(problem) }
        if store.connections.contains(where: { $0.hostAlias == new }) { throw ValidationError("\(new) already exists") }
        _ = try modify(old, store: store) { $0.hostAlias = new }
        print(Terminal.green("✓") + " renamed \(old) → \(new)")
    }
}

struct Delete: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Delete a connection (a backup is kept).")

    @Argument(help: "Host alias.") var alias: String
    @Flag(name: [.short, .long], help: "Don't ask for confirmation.") var yes = false

    func run() throws {
        let store = try loadStore()
        guard let c = store.connections.first(where: { $0.hostAlias == alias }) else {
            Terminal.err("No connection with Host alias \(alias).")
            throw ExitCode(1)
        }
        if !yes {
            guard Terminal.interactive else { throw ValidationError("pass --yes to delete without a prompt") }
            guard Terminal.confirm("Delete \(label(c, in: store.catalog)) (\(alias))?") else { throw ExitCode(1) }
        }
        try store.delete(alias: alias)
        print(Terminal.green("✓") + " deleted \(alias) · backup in \(store.paths.abbreviate(store.paths.backups))")
    }
}

struct Tag: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Add tags to a connection (or remove them with --remove).")

    @Argument var alias: String
    @Argument var tags: [String]
    @Flag(help: "Remove these tags instead.") var remove = false

    func run() throws {
        let store = try loadStore()
        let names = tags.flatMap { JumpMetadata.splitList($0) }.map { $0.lowercased() }
        let c = try modify(alias, store: store) { c in
            if remove {
                c.tags.removeAll { names.contains($0.lowercased()) }
            } else {
                for name in names where !c.tags.contains(where: { $0.lowercased() == name }) { c.tags.append(name) }
            }
        }
        print(Terminal.green("✓") + " \(alias): \(c.displayTags.joined(separator: ", "))")
    }
}

struct Describe: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Set the description of a connection.")

    @Argument var alias: String
    @Argument var text: [String]

    func run() throws {
        let store = try loadStore()
        let value = text.joined(separator: " ")
        _ = try modify(alias, store: store) { $0.description = value.isEmpty ? nil : value }
        print(Terminal.green("✓") + " \(alias): \(value)")
    }
}

struct SetClient: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "set-client", abstract: "Set the client name for every connection with a short code.")

    @Argument var code: String
    @Argument var name: [String]

    func run() throws {
        let store = try loadStore()
        let value = name.joined(separator: " ")
        guard !value.isEmpty else { throw ValidationError("give a client name") }
        let matches = store.connections.filter { $0.shortCode?.lowercased() == code.lowercased() }
        guard !matches.isEmpty else {
            Terminal.err("No connections with app=\(code).")
            throw ExitCode(1)
        }
        try store.rewriteConnections(where: { $0.shortCode?.lowercased() == code.lowercased() }) { $0.clientName = value }
        var catalog = store.catalogFile ?? store.catalog
        if let index = catalog.clients.firstIndex(where: { $0.code.lowercased() == code.lowercased() }) {
            catalog.clients[index].name = value
        } else {
            catalog.clients.append(JumpClient(name: value, code: code))
        }
        try store.saveCatalog(catalog)
        print(Terminal.green("✓") + " \(matches.count) connection\(matches.count == 1 ? "" : "s") now belong to \(value) (\(code)); host aliases unchanged")
    }
}

struct Clients: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List clients and projects.")

    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        if output.json { return try printJSON(store.catalog.clients) }
        printTable(["CODE", "NAME", "TYPE", "CONN", "ENVIRONMENTS", "ALIASES"], store.catalog.clients.map { client in
            let list = store.catalog.connections(of: client, in: store.connections)
            let envs = store.catalog.environments.filter { env in list.contains { store.catalog.environment(code: $0.environmentCode)?.id == env.id } }
            return [client.code, client.name, client.kind.rawValue, "\(list.count)", envs.map(\.code).joined(separator: " "), client.aliases.joined(separator: ", ")]
        })
    }
}

struct Tags: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List tags and their search aliases.")

    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        if output.json { return try printJSON(store.catalog.tags) }
        printTable(["TAG", "ALIASES", "USED BY", "DESCRIPTION"], store.catalog.tags.map { tag in
            [tag.name, tag.aliases.joined(separator: ", "), "\(store.catalog.connections(of: tag, in: store.connections).count)", tag.description ?? ""]
        })
    }
}

struct Environments: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "List environments.")

    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        if output.json { return try printJSON(store.catalog.environments) }
        printTable(["CODE", "NAME", "ALIASES", "USED BY"], store.catalog.environments.map { env in
            [env.code, env.name, env.aliases.joined(separator: ", "), "\(store.catalog.connections(of: env, in: store.connections).count)"]
        })
    }
}

struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Validate jump.conf, catalog.json and the SSH setup.")

    @OptionGroup var output: OutputOptions

    func run() throws {
        output.apply()
        let store = try loadStore()
        let report = JumpCore.Doctor.run(store: store)
        if output.json {
            struct Check: Encodable { let status, message: String }
            struct Issue: Encodable { let severity, message: String; let line: Int? }
            struct Out: Encodable { let checks: [Check]; let issues: [Issue] }
            try printJSON(Out(checks: report.checks.map { Check(status: $0.status.rawValue, message: $0.message) },
                              issues: report.issues.map { Issue(severity: $0.severity.rawValue, message: $0.message, line: $0.line) }))
        } else {
            print(report.rendered(color: Terminal.color))
        }
        if report.hasErrors { throw ExitCode(1) }
    }
}

struct Config: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "View or change preferences shared with Jump SSH.app.",
        discussion: "jump config · jump config get terminal · jump config set connect-timeout 25 · jump config unset terminal"
    )

    @Argument(help: "get, set or unset (omit to show everything).") var action: String?
    @Argument var key: String?
    @Argument var value: String?

    static let keys: [(name: String, defaultsKey: String, meaning: String)] = [
        ("default-identity", "ssh.defaultIdentity", "IdentityFile for new connections"),
        ("connect-timeout", "ssh.connectTimeout", "ssh -o ConnectTimeout=N (0 = off)"),
        ("precheck", "ssh.precheckSeconds", "seconds to check a host is reachable before ssh (0 = off)"),
        ("terminal", "terminal.app", "Warp, Terminal, iTerm2, Ghostty, WezTerm or Custom command"),
        ("write-short-codes", "ssh.writeShortCodes", "write app= metadata (true/false)"),
        ("match-hosts", "search.matchHosts", "search host names, IPs and users"),
        ("match-descriptions", "search.matchDescriptions", "search descriptions"),
        ("close-matches", "search.showCloseMatches", "list results missing one term"),
        ("keep-history", "history.keep", "record connections"),
        ("history-days", "history.retentionDays", "days of history to keep"),
    ]

    func current(_ defaultsKey: String) -> String {
        let d = Settings.defaults
        switch defaultsKey {
        case "ssh.defaultIdentity": return Settings.defaultIdentity
        case "ssh.connectTimeout": return Settings.connectTimeout.map(String.init) ?? "off"
        case "ssh.precheckSeconds": return Reachability.precheckSeconds == 0 ? "off" : Reachability.precheckSeconds.formatted()
        case "history.retentionDays": return String(Settings.historyRetentionDays)
        case "terminal.app": return d.string(forKey: defaultsKey) ?? "Warp if installed, else Terminal"
        default:
            guard let object = d.object(forKey: defaultsKey) else { return "true" }
            if let bool = object as? Bool { return bool ? "true" : "false" }
            return "\(object)"
        }
    }

    func run() throws {
        guard let action else {
            printTable(["KEY", "VALUE", "MEANING"], Self.keys.map { [$0.name, current($0.defaultsKey), $0.meaning] })
            let p = JumpPaths.current
            print("")
            printTable(["FILE", "PATH"], [
                ["jump.conf", p.abbreviate(p.jumpConf)], ["ssh config", p.abbreviate(p.sshConfig)], ["catalog", p.abbreviate(p.catalog)],
                ["history", p.abbreviate(p.history)], ["backups", p.abbreviate(p.backups)],
            ])
            return
        }
        guard let key, let entry = Self.keys.first(where: { $0.name == key }) else {
            throw ValidationError("unknown key — one of: \(Self.keys.map(\.name).joined(separator: ", "))")
        }
        let d = Settings.defaults
        switch action {
        case "get":
            print(current(entry.defaultsKey))
        case "set":
            guard let value else { throw ValidationError("jump config set \(key) <value>") }
            if ["true", "false"].contains(value.lowercased()) {
                d.set(value.lowercased() == "true", forKey: entry.defaultsKey)
            } else if let number = Int(value) {
                d.set(number, forKey: entry.defaultsKey)
            } else {
                d.set(value, forKey: entry.defaultsKey)
            }
            print("\(key) = \(current(entry.defaultsKey))")
        case "unset":
            d.removeObject(forKey: entry.defaultsKey)
            print("\(key) = \(current(entry.defaultsKey)) (default)")
        default:
            throw ValidationError("use get, set or unset")
        }
    }
}

struct OpenConfig: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "open-config", abstract: "Open a config file in $EDITOR (or the default text editor).")

    @Flag(help: "jump.conf (default).") var managed = false
    @Flag(help: "~/.ssh/config.") var ssh = false
    @Flag(help: "catalog.json.") var catalog = false
    @Flag(help: "history.json.") var history = false

    func run() throws {
        let p = JumpPaths.current
        let url = ssh ? p.sshConfig : catalog ? p.catalog : history ? p.history : p.jumpConf
        let process = Process()
        if let editor = ProcessInfo.processInfo.environment["VISUAL"] ?? ProcessInfo.processInfo.environment["EDITOR"], Terminal.interactive {
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", "\(editor) \"$1\"", "jump-open", url.path(percentEncoded: false)]
        } else {
            process.executableURL = URL(filePath: "/usr/bin/open")
            process.arguments = ["-t", url.path(percentEncoded: false)]
        }
        try process.run()
        process.waitUntilExit()
    }
}

Jump.main()
