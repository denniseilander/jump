import Foundation

public struct Catalog: Codable, Hashable, Sendable {
    public static let schemaVersion = 1

    public var schemaVersion: Int
    public var clients: [JumpClient]
    public var environments: [JumpEnvironment]
    public var tags: [JumpTag]

    public init(clients: [JumpClient] = [], environments: [JumpEnvironment] = [], tags: [JumpTag] = []) {
        self.schemaVersion = Self.schemaVersion
        self.clients = clients
        self.environments = environments
        self.tags = tags
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.schemaVersion
        clients = try c.decodeIfPresent([JumpClient].self, forKey: .clients) ?? []
        environments = try c.decodeIfPresent([JumpEnvironment].self, forKey: .environments) ?? []
        tags = try c.decodeIfPresent([JumpTag].self, forKey: .tags) ?? []
    }

    public static func decode(_ data: Data) throws -> Catalog {
        try JSONDecoder().decode(Catalog.self, from: data)
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public func client(for connection: JumpConnection) -> JumpClient? {
        clients.first { $0.matches(connection: connection) }
    }

    public func environment(code: String?) -> JumpEnvironment? {
        guard let code = code?.lowercased(), !code.isEmpty else { return nil }
        return environments.first { $0.code.lowercased() == code } ?? environments.first { $0.aliases.contains { $0.lowercased() == code } }
    }

    @discardableResult
    public mutating func appendEnvironment(_ environment: JumpEnvironment) -> JumpEnvironment {
        var environment = environment
        let base = environment.id
        var n = 2
        while environments.contains(where: { $0.id == environment.id }) {
            environment.id = "\(base)-\(n)"
            n += 1
        }
        environments.append(environment)
        return environment
    }

    public func tag(named name: String) -> JumpTag? {
        let name = name.lowercased()
        return tags.first { $0.name.lowercased() == name } ?? tags.first { $0.aliases.contains { $0.lowercased() == name } }
    }

    public func completed(with connections: [JumpConnection]) -> Catalog {
        var result = self
        for connection in connections where connection.isManaged {
            if result.client(for: connection) == nil, let name = connection.clientName ?? connection.shortCode {
                var id = slug(name)
                if id.isEmpty || result.clients.contains(where: { $0.id == id }) { id += "-\(result.clients.count)" }
                result.clients.append(JumpClient(id: id, name: name, code: connection.shortCode ?? slug(name)))
            }
            if let env = connection.environmentCode, !env.isEmpty, result.environment(code: env) == nil {
                result.appendEnvironment(.standard(code: env))
            }
            for tag in connection.displayTags where result.tag(named: tag) == nil {
                result.tags.append(JumpTag(name: tag.lowercased()))
            }
        }
        let order = ["dev", "test", "staging", "acc", "prod"]
        if environments.isEmpty {
            result.environments.sort { (order.firstIndex(of: $0.code) ?? 99) < (order.firstIndex(of: $1.code) ?? 99) }
        }
        return result
    }

    public func connections(of client: JumpClient, in connections: [JumpConnection]) -> [JumpConnection] {
        connections.filter { self.client(for: $0)?.id == client.id }
    }

    public func connections(of environment: JumpEnvironment, in connections: [JumpConnection]) -> [JumpConnection] {
        connections.filter { self.environment(code: $0.environmentCode)?.id == environment.id }
    }

    public func connections(of tag: JumpTag, in connections: [JumpConnection]) -> [JumpConnection] {
        connections.filter { $0.displayTags.contains { self.tag(named: $0)?.id == tag.id } }
    }
}
