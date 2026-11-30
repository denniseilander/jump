import Foundation

public struct ImportCandidate: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case managed
        case native
        case duplicate(of: String)
        case invalid(String)
        case pattern
    }

    public let file: URL
    public let entry: HostEntry
    public let kind: Kind
    public var clientName: String
    public var environmentCode: String
    public var role: String
    public var tags: String
    public var include: Bool
    public var hint: String

    public var id: String { file.path(percentEncoded: false) + "#" + entry.alias + "#\(entry.line)" }
    public var alias: String { entry.alias }
    public var connection: JumpConnection { JumpConnection(entry: entry) }
}

public struct ImportScan: Sendable {
    public var files: [URL: Int]
    public var candidates: [ImportCandidate]

    public var managed: [ImportCandidate] { candidates.filter { $0.kind == .managed } }
    public var native: [ImportCandidate] { candidates.filter { $0.kind == .native } }
    public var duplicates: [ImportCandidate] { candidates.filter { if case .duplicate = $0.kind { true } else { false } } }
    public var invalid: [ImportCandidate] { candidates.filter { if case .invalid = $0.kind { true } else { false } } }
}

public enum ImportScanner {
    public static func defaultFiles(paths: JumpPaths) -> [URL] {
        var files = [paths.sshConfig]
        let dir = paths.home.appending(path: ".ssh/config.d")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? []
        for name in names.sorted() where !name.hasPrefix(".") {
            let url = dir.appending(path: name)
            if url.standardizedFileURL != paths.jumpConf.standardizedFileURL { files.append(url) }
        }
        files.append(paths.jumpConf)
        return files.filter { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) }
    }

    public static func scan(files: [URL], store: JumpStore) -> ImportScan {
        var counts: [URL: Int] = [:]
        var candidates: [ImportCandidate] = []
        let managed = store.connections
        let catalog = store.catalog
        for file in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let entries = SSHConfigDocument(parsing: text).entries
            counts[file] = entries.count
            let isJumpConf = file.standardizedFileURL == store.paths.jumpConf.standardizedFileURL
            for entry in entries {
                var kind: ImportCandidate.Kind
                let connection = JumpConnection(entry: entry)
                if entry.isPattern {
                    kind = .pattern
                } else if isJumpConf || entry.isManaged {
                    kind = .managed
                } else if let port = entry.value("Port"), Int(port).map({ !(1...65535).contains($0) }) ?? true {
                    kind = .invalid("Port \(port) is not a number. OpenSSH would also refuse this entry.")
                } else if let problem = Validator.hostAliasProblem(entry.alias) {
                    kind = .invalid(problem)
                } else if let twin = managed.first(where: { $0.hostAlias == entry.alias }) {
                    kind = .duplicate(of: twin.hostAlias)
                } else if let twin = managed.first(where: { !connection.hostname.isEmpty && $0.hostname == connection.hostname && $0.user == connection.user }) {
                    kind = .duplicate(of: twin.hostAlias)
                } else {
                    kind = .native
                }
                var candidate = ImportCandidate(
                    file: file, entry: entry, kind: kind, clientName: "", environmentCode: "", role: "",
                    tags: "", include: false, hint: ""
                )
                if kind == .native { suggest(&candidate, catalog: catalog, managed: managed) }
                candidates.append(candidate)
            }
        }
        return ImportScan(files: counts, candidates: candidates)
    }

    static let gitHosts = ["github.com", "gitlab.com", "bitbucket.org", "ssh.dev.azure.com"]

    static func suggest(_ candidate: inout ImportCandidate, catalog: Catalog, managed: [JumpConnection]) {
        let connection = candidate.connection
        let host = connection.hostname.isEmpty ? connection.hostAlias : connection.hostname
        if gitHosts.contains(where: { host.hasSuffix($0) || connection.hostAlias.hasSuffix($0) }) {
            candidate.hint = "Git host, not a server — left out by default"
            return
        }
        let words = connection.hostAlias.lowercased().split(whereSeparator: { "-_.".contains($0) }).map(String.init)
        var remaining = words
        if let client = catalog.clients.first(where: { client in
            words.contains(client.code.lowercased()) || client.aliases.contains { words.contains($0.lowercased()) }
                || words.contains(slug(client.name))
        }) {
            candidate.clientName = client.name
            remaining.removeAll { $0 == client.code.lowercased() || $0 == slug(client.name) || client.aliases.map { $0.lowercased() }.contains($0) }
            candidate.hint = "Name matches \(client.name)"
        } else if let sibling = managed.first(where: { m in
            m.identityFile == connection.identityFile && m.user == connection.user && connection.user != nil
        }), let client = catalog.client(for: sibling) {
            candidate.clientName = client.name
            candidate.hint = "User and key match \(client.name)"
        }
        if let env = catalog.environments.first(where: { env in
            words.contains(env.code.lowercased()) || env.aliases.contains { words.contains($0.lowercased()) }
        }) {
            candidate.environmentCode = env.code
            remaining.removeAll { $0 == env.code.lowercased() || env.aliases.map { $0.lowercased() }.contains($0) }
        } else if candidate.clientName.isEmpty == false {
            candidate.environmentCode = "prod"
        }
        if let first = remaining.first {
            candidate.role = first.prefix(1).uppercased() + first.dropFirst()
            if catalog.tag(named: first) != nil { candidate.tags = first }
        }
        candidate.include = !candidate.clientName.isEmpty && !candidate.environmentCode.isEmpty && !candidate.role.isEmpty
        if candidate.hint.isEmpty { candidate.hint = "No match — assign it or leave it out" }
    }
}

public extension JumpStore {
    func importEntries(_ candidates: [ImportCandidate], clientCode: (String) -> String) throws -> Int {
        let chosen = candidates.filter { $0.include && !$0.clientName.isEmpty && !$0.environmentCode.isEmpty && !$0.role.isEmpty }
        guard !chosen.isEmpty else { return 0 }
        var catalog = catalogFile ?? self.catalog
        for candidate in chosen where !catalog.clients.contains(where: { $0.name.caseInsensitiveCompare(candidate.clientName) == .orderedSame }) {
            catalog.clients.append(JumpClient(name: candidate.clientName, code: clientCode(candidate.clientName)))
        }
        for candidate in chosen {
            if catalog.environment(code: candidate.environmentCode) == nil { catalog.environments.append(.standard(code: candidate.environmentCode)) }
            for tag in candidate.tags.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map({ $0.lowercased() }) where catalog.tag(named: tag) == nil {
                catalog.tags.append(JumpTag(name: tag))
            }
        }
        try mutate { doc in
            for candidate in chosen {
                var entry = candidate.entry
                let client = catalog.clients.first { $0.name.caseInsensitiveCompare(candidate.clientName) == .orderedSame }
                let env = catalog.environment(code: candidate.environmentCode)
                let extra = candidate.tags.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map { $0.lowercased() }
                let code = client?.code ?? ""
                var tags = [code.lowercased()] + extra + [env?.code ?? candidate.environmentCode]
                tags = tags.filter { !$0.isEmpty }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
                var metadata = JumpMetadata()
                metadata["id"] = JumpConnection.newID()
                if writeShortCodes { metadata["app"] = code }
                metadata["client"] = client?.name ?? candidate.clientName
                metadata["env"] = env?.code ?? candidate.environmentCode
                metadata["role"] = candidate.role
                metadata["tags"] = tags.joined(separator: ",")
                metadata["description"] = "\(candidate.role) connection for \(client?.name ?? candidate.clientName) [\(env?.code ?? candidate.environmentCode)]"
                entry.setMetadata(metadata)
                doc.append(entry)
            }
        }
        let bySource = Dictionary(grouping: chosen, by: \.file)
        for (file, list) in bySource where file.standardizedFileURL != paths.jumpConf.standardizedFileURL {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var doc = SSHConfigDocument(parsing: text)
            for candidate in list { _ = doc.remove(alias: candidate.alias) }
            let backupURL = paths.backups.appending(path: "\(file.lastPathComponent).\(Int(Date().timeIntervalSince1970)).backup")
            try FileManager.default.createDirectory(at: paths.backups, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(at: file, to: backupURL)
            try atomicWrite(Data(doc.serialized().utf8), to: file, permissions: 0o600)
        }
        try saveCatalog(catalog)
        return chosen.count
    }
}
