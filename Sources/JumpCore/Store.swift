import CryptoKit
import Foundation

public struct ConfigRevision: Hashable, Sendable {
    public let hash: String
    public let exists: Bool

    public static let missing = ConfigRevision(hash: "", exists: false)

    public init(hash: String, exists: Bool) {
        self.hash = hash
        self.exists = exists
    }

    public init(text: String) {
        hash = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        exists = true
    }
}

public enum StoreError: Error, LocalizedError, Equatable {
    case externallyModified
    case invalid([ValidationIssue])
    case notFound(String)

    public var errorDescription: String? {
        switch self {
        case .externallyModified: "jump.conf changed outside Jump since it was loaded"
        case .invalid(let issues): issues.map(\.message).joined(separator: "\n")
        case .notFound(let alias): "No connection named \(alias)"
        }
    }
}

public struct LocalState: Codable, Hashable, Sendable {
    public var favoriteConnections: [String] = []
    public var pinnedClients: [String] = []
    public var legacyHistoryMerged = false

    public init() {}

    enum CodingKeys: String, CodingKey { case favoriteConnections = "connections", pinnedClients, legacyHistoryMerged }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        favoriteConnections = try c.decodeIfPresent([String].self, forKey: .favoriteConnections) ?? []
        pinnedClients = try c.decodeIfPresent([String].self, forKey: .pinnedClients) ?? []
        legacyHistoryMerged = try c.decodeIfPresent(Bool.self, forKey: .legacyHistoryMerged) ?? false
    }
}

public final class JumpStore: @unchecked Sendable {
    public let paths: JumpPaths
    public private(set) var document = SSHConfigDocument()
    public private(set) var revision = ConfigRevision.missing
    public private(set) var catalogFile: Catalog?
    public private(set) var catalogError: String?
    public private(set) var catalog = Catalog()
    public private(set) var connections: [JumpConnection] = []
    public private(set) var history: [JumpHistoryEntry] = []
    public private(set) var local = LocalState()
    public var historyLimit = 250
    public var backupLimit = 10
    public var backupsEnabled = true
    public var writeShortCodes = true

    public init(paths: JumpPaths = .current) {
        self.paths = paths
    }

    public var catalogExists: Bool { catalogFile != nil }
    public var favorites: Set<String> { Set(local.favoriteConnections) }

    public var lastUsed: [String: Date] {
        var result: [String: Date] = [:]
        for entry in history where result[entry.connectionID] == nil { result[entry.connectionID] = entry.connectedAt }
        return result
    }

    public func load() throws {
        try loadConfig()
        loadCatalog()
        loadLocal()
    }

    public func loadConfig() throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.jumpConf.path(percentEncoded: false)) else {
            document = SSHConfigDocument()
            revision = .missing
            refreshConnections()
            return
        }
        let text = try String(contentsOf: paths.jumpConf, encoding: .utf8)
        document = SSHConfigDocument(parsing: text)
        revision = ConfigRevision(text: text)
        refreshConnections()
    }

    public func diskRevision() -> ConfigRevision {
        guard let text = try? String(contentsOf: paths.jumpConf, encoding: .utf8) else { return .missing }
        return ConfigRevision(text: text)
    }

    public var hasExternalChanges: Bool { diskRevision() != revision }

    public func loadCatalog() {
        catalogError = nil
        if let data = try? Data(contentsOf: paths.catalog) {
            do {
                catalogFile = try Catalog.decode(data)
            } catch {
                catalogFile = nil
                catalogError = "\(error)"
            }
        } else {
            catalogFile = nil
        }
        refreshConnections()
    }

    func refreshConnections() {
        connections = document.entries.filter { !$0.isPattern }.map(JumpConnection.init(entry:))
        catalog = (catalogFile ?? Catalog()).completed(with: connections)
    }

    public func connection(id: String) -> JumpConnection? {
        connections.first { $0.id == id } ?? connections.first { $0.hostAlias == id }
    }

    public var searchEngine: SearchEngine { SearchEngine(catalog: catalog, options: Settings.searchOptions) }

    public func resolve(_ query: String) -> Resolution {
        Resolver(engine: searchEngine).resolve(query, in: connections, favorites: favorites, lastUsed: lastUsed)
    }

    @discardableResult
    public func mutate(expecting expected: ConfigRevision? = nil, _ change: (inout SSHConfigDocument) throws -> Void) throws -> SSHConfigDocument {
        let current = diskRevision()
        if current != (expected ?? revision) { throw StoreError.externallyModified }
        var updated = document
        try change(&updated)
        let issues = Validator(paths: paths).validate(document: updated, catalog: catalog, catalogExists: catalogExists)
            .filter { $0.severity == .error && !preexisting(issue: $0) }
        if !issues.isEmpty { throw StoreError.invalid(issues) }
        let text = updated.serialized()
        try writeConfig(text)
        document = SSHConfigDocument(parsing: text)
        revision = ConfigRevision(text: text)
        let before = connections
        refreshConnections()
        migrateLocalIDs(before: before)
        return document
    }

    private func preexisting(issue: ValidationIssue) -> Bool {
        Validator(paths: paths).validate(document: document, catalog: catalog, catalogExists: catalogExists).contains(issue)
    }

    public func save(_ connection: JumpConnection, replacing originalAlias: String?, updateProxyReferences: Bool = true) throws {
        let before = connections
        let previousID = originalAlias.flatMap { alias in connections.first { $0.hostAlias == alias }?.id }
        try mutate { doc in
            if let originalAlias {
                guard doc.update(alias: originalAlias, { connection.apply(to: &$0, writeShortCode: writeShortCodes) }) else {
                    throw StoreError.notFound(originalAlias)
                }
                if updateProxyReferences, originalAlias != connection.hostAlias {
                    doc.updateAll { entry in
                        if entry.value("ProxyJump") == originalAlias { entry.set("ProxyJump", connection.hostAlias) }
                    }
                }
            } else {
                doc.append(connection.makeEntry(writeShortCode: writeShortCodes))
            }
        }
        if let previousID, let saved = connections.first(where: { $0.hostAlias == connection.hostAlias }) {
            migrateLocalIDs(before: before, extra: [previousID: saved.id])
        }
    }

    public func delete(alias: String) throws {
        try mutate { doc in
            guard doc.remove(alias: alias) else { throw StoreError.notFound(alias) }
            doc.updateAll { entry in
                if entry.value("ProxyJump") == alias { entry.set("ProxyJump", nil) }
            }
        }
    }

    public func rewriteConnections(where predicate: (JumpConnection) -> Bool, _ transform: (inout JumpConnection) -> Void) throws {
        try mutate { doc in
            doc.updateAll { entry in
                guard !entry.isPattern else { return }
                var connection = JumpConnection(entry: entry)
                guard predicate(connection) else { return }
                transform(&connection)
                connection.apply(to: &entry, writeShortCode: writeShortCodes)
            }
        }
    }

    func writeConfig(_ text: String) throws {
        let fm = FileManager.default
        let url = paths.jumpConf
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if backupsEnabled, fm.fileExists(atPath: url.path(percentEncoded: false)) { try backup() }
        try atomicWrite(Data(text.utf8), to: url, permissions: 0o600)
    }

    func atomicWrite(_ data: Data, to url: URL, permissions: Int) throws {
        let fm = FileManager.default
        let existing = (try? fm.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.posixPermissions] as? Int
        let temp = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: temp.path(percentEncoded: false), contents: data, attributes: [.posixPermissions: existing ?? permissions]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if rename(temp.path(percentEncoded: false), url.path(percentEncoded: false)) != 0 {
            try? fm.removeItem(at: temp)
            throw CocoaError(.fileWriteUnknown)
        }
    }

    public var backupFiles: [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: paths.backups, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension == "backup" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func backup() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.backups, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd'T'HHmmss.SSS"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let target = paths.backups.appending(path: "jump.conf.\(formatter.string(from: Date())).backup")
        try? fm.removeItem(at: target)
        try fm.copyItem(at: paths.jumpConf, to: target)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path(percentEncoded: false))
        for old in backupFiles.dropFirst(backupLimit) { try? fm.removeItem(at: old) }
    }

    public func restore(backup url: URL) throws {
        let text = try String(contentsOf: url, encoding: .utf8)
        try mutate { $0 = SSHConfigDocument(parsing: text) }
    }

    public func saveIcon(_ png: Data, clientID: String) throws -> String {
        try FileManager.default.createDirectory(at: paths.icons, withIntermediateDirectories: true)
        let name = "\(slug(clientID).isEmpty ? "client" : slug(clientID)).png"
        try atomicWrite(png, to: paths.icons.appending(path: name), permissions: 0o644)
        return "icons/\(name)"
    }

    public func removeIcon(_ icon: String?) {
        guard let url = paths.iconURL(icon), url.standardizedFileURL.path(percentEncoded: false).hasPrefix(paths.icons.standardizedFileURL.path(percentEncoded: false)) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    public func saveCatalog(_ catalog: Catalog) throws {
        try FileManager.default.createDirectory(at: paths.catalog.deletingLastPathComponent(), withIntermediateDirectories: true)
        try atomicWrite(try catalog.encoded(), to: paths.catalog, permissions: 0o644)
        catalogFile = catalog
        catalogError = nil
        refreshConnections()
    }

    public func loadLocal() {
        if let data = try? Data(contentsOf: paths.favorites), let state = try? JSONDecoder().decode(LocalState.self, from: data) {
            local = state
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: paths.history), let entries = try? decoder.decode([JumpHistoryEntry].self, from: data) {
            history = entries
        } else {
            history = []
        }
        if !local.legacyHistoryMerged {
            mergeLegacyHistory()
        }
    }

    func mergeLegacyHistory() {
        let legacy = importLegacyHistory()
        guard !legacy.isEmpty else { return }
        for old in legacy {
            if let index = history.firstIndex(where: { $0.hostAlias == old.hostAlias && abs($0.connectedAt.timeIntervalSince(old.connectedAt)) < 1 }) {
                history[index].count = max(history[index].count, old.count)
            } else {
                history.append(old)
            }
        }
        history.sort { $0.connectedAt > $1.connectedAt }
        local.legacyHistoryMerged = true
        try? saveHistory()
        try? saveLocal()
    }

    public func connectCount(_ id: String) -> Int {
        history.filter { $0.connectionID == id }.reduce(0) { $0 + $1.count }
    }

    func importLegacyHistory() -> [JumpHistoryEntry] {
        guard let data = try? Data(contentsOf: paths.legacyHistory),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else { return [] }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        return raw.compactMap { alias, value -> JumpHistoryEntry? in
            guard let stamp = value["last_used_at"] as? String,
                  let date = formatter.date(from: stamp) ?? plain.date(from: stamp) else { return nil }
            let id = connection(id: alias)?.id ?? alias
            return JumpHistoryEntry(connectionID: id, hostAlias: alias, connectedAt: date, source: .cli, count: max(1, value["connect_count"] as? Int ?? 1))
        }.sorted { $0.connectedAt > $1.connectedAt }
    }

    public func saveLocal() throws {
        try FileManager.default.createDirectory(at: paths.support, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try atomicWrite(try encoder.encode(local), to: paths.favorites, permissions: 0o600)
    }

    func saveHistory() throws {
        try FileManager.default.createDirectory(at: paths.support, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        try atomicWrite(try encoder.encode(history), to: paths.history, permissions: 0o600)
    }

    public func recordConnect(_ connection: JumpConnection, source: ConnectionSource) {
        guard Settings.keepHistory else { return }
        history.insert(JumpHistoryEntry(connectionID: connection.id, hostAlias: connection.hostAlias, source: source), at: 0)
        let cutoff = Date().addingTimeInterval(-Double(Settings.historyRetentionDays) * 86_400)
        history = Array(history.filter { $0.connectedAt >= cutoff }.prefix(historyLimit))
        try? saveHistory()
    }

    public func clearHistory() {
        history = []
        try? saveHistory()
    }

    public func setFavorite(_ id: String, _ favorite: Bool) {
        local.favoriteConnections.removeAll { $0 == id }
        if favorite { local.favoriteConnections.append(id) }
        try? saveLocal()
    }

    public func setPinned(_ clientID: String, _ pinned: Bool) {
        local.pinnedClients.removeAll { $0 == clientID }
        if pinned { local.pinnedClients.append(clientID) }
        try? saveLocal()
    }

    func migrateLocalIDs(before: [JumpConnection], extra: [String: String] = [:]) {
        var renames = extra
        for new in connections where new.hasStableID {
            if before.contains(where: { $0.id == new.hostAlias && !$0.hasStableID }) { renames[new.hostAlias] = new.id }
        }
        renames = renames.filter { $0.key != $0.value }
        guard !renames.isEmpty else { return }
        local.favoriteConnections = local.favoriteConnections.map { renames[$0] ?? $0 }
        history = history.map { entry in
            guard let id = renames[entry.connectionID] else { return entry }
            return JumpHistoryEntry(connectionID: id, hostAlias: entry.hostAlias, connectedAt: entry.connectedAt, source: entry.source, count: entry.count)
        }
        try? saveLocal()
        try? saveHistory()
        let tunnels = self.tunnels
        if tunnels.contains(where: { renames[$0.connectionID] != nil }) {
            try? saveTunnels(tunnels.map { tunnel in
                var tunnel = tunnel
                tunnel.connectionID = renames[tunnel.connectionID] ?? tunnel.connectionID
                return tunnel
            })
        }
    }
}
