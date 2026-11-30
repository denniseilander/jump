import Foundation

public struct JumpConnection: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var hostAlias: String
    public var hostname: String
    public var user: String?
    public var port: Int?
    public var identityFile: String?
    public var proxyJump: String?

    public var shortCode: String?
    public var clientName: String?
    public var environmentCode: String?
    public var role: String?
    public var tags: [String]
    public var description: String?

    public var additionalOptions: [SSHOption]
    public var line: Int
    public var isManaged: Bool

    public init(
        id: String = "", hostAlias: String, hostname: String, user: String? = nil, port: Int? = nil,
        identityFile: String? = nil, proxyJump: String? = nil, shortCode: String? = nil, clientName: String? = nil,
        environmentCode: String? = nil, role: String? = nil, tags: [String] = [], description: String? = nil,
        additionalOptions: [SSHOption] = [], line: Int = 0, isManaged: Bool = true
    ) {
        self.id = id.isEmpty ? hostAlias : id
        self.hostAlias = hostAlias
        self.hostname = hostname
        self.user = user
        self.port = port
        self.identityFile = identityFile
        self.proxyJump = proxyJump
        self.shortCode = shortCode
        self.clientName = clientName
        self.environmentCode = environmentCode
        self.role = role
        self.tags = tags
        self.description = description
        self.additionalOptions = additionalOptions
        self.line = line
        self.isManaged = isManaged
    }

    public var hasStableID: Bool { id != hostAlias }

    public var displayTags: [String] {
        let hidden = Set([shortCode, environmentCode].compactMap { $0?.lowercased() })
        return tags.filter { !hidden.contains($0.lowercased()) }
    }

    public var resolvedRole: String {
        if let role, !role.isEmpty { return role }
        var parts = hostAlias.split(separator: "-").map(String.init)
        if let code = shortCode?.lowercased(), parts.count > 1, parts.first?.lowercased() == code { parts.removeFirst() }
        if let env = environmentCode?.lowercased(), parts.count > 1, parts.last?.lowercased() == env { parts.removeLast() }
        let name = parts.joined(separator: " ")
        return name.isEmpty ? hostAlias : name.prefix(1).uppercased() + name.dropFirst()
    }

    public var sshCommand: String { Settings.sshCommand(hostAlias: hostAlias) }
    public var userAtHost: String { [user, hostname].compactMap { $0 }.joined(separator: "@") }

    static let managedKeys: Set<String> = ["hostname", "user", "port", "identityfile", "proxyjump"]

    public init(entry: HostEntry) {
        let metadata = entry.metadata
        self.init(
            id: metadata?["id"] ?? "",
            hostAlias: entry.alias,
            hostname: entry.value("HostName") ?? "",
            user: entry.value("User"),
            port: entry.value("Port").flatMap(Int.init),
            identityFile: entry.value("IdentityFile"),
            proxyJump: entry.value("ProxyJump"),
            shortCode: metadata?["app"],
            clientName: metadata?["client"],
            environmentCode: metadata?["env"],
            role: metadata?["role"],
            tags: JumpMetadata.splitList(metadata?["tags"]),
            description: metadata?["description"],
            additionalOptions: entry.options.filter { !Self.managedKeys.contains($0.key.lowercased()) },
            line: entry.line,
            isManaged: entry.isManaged
        )
    }

    public func apply(to entry: inout HostEntry, assignID: Bool = true, writeShortCode: Bool = true) {
        entry.setAlias(hostAlias)
        entry.set("HostName", hostname)
        entry.set("User", user)
        entry.set("Port", port.map(String.init))
        entry.set("IdentityFile", identityFile)
        entry.set("ProxyJump", proxyJump)

        let known = Set(additionalOptions.map { $0.key.lowercased() })
        for option in entry.options where !Self.managedKeys.contains(option.key.lowercased()) && !known.contains(option.key.lowercased()) {
            entry.set(option.key, nil)
        }
        for key in Set(additionalOptions.map(\.key)) {
            let values = additionalOptions.filter { $0.key == key }.map(\.value)
            let existing = entry.options.filter { $0.key.caseInsensitiveCompare(key) == .orderedSame }.map(\.value)
            if existing == values { continue }
            if values.count == 1 {
                entry.set(key, values[0])
            } else {
                entry.set(key, nil)
                for value in values { entry.body.append(SSHConfigLine(option: SSHOption(key: key, value: value))) }
            }
        }

        var metadata = entry.metadata ?? JumpMetadata()
        let order = ["id", "app", "client", "env", "role", "tags", "description"]
        if metadata.fields.isEmpty {
            for key in order { metadata[key] = "" }
        }
        metadata["id"] = assignID ? (hasStableID ? id : Self.newID()) : (hasStableID ? id : nil)
        if metadata.keys.first != "id", let value = metadata["id"] {
            metadata["id"] = nil
            metadata = JumpMetadata(fields: [.init(key: "id", value: value)] + metadata.fields)
        }
        metadata["app"] = writeShortCode ? nonEmpty(shortCode) : nil
        metadata["client"] = nonEmpty(clientName)
        metadata["env"] = nonEmpty(environmentCode)
        metadata["role"] = nonEmpty(role)
        metadata["tags"] = tags.isEmpty ? nil : tags.joined(separator: ",")
        metadata["description"] = nonEmpty(description)
        entry.setMetadata(metadata)
    }

    public func makeEntry(assignID: Bool = true, writeShortCode: Bool = true) -> HostEntry {
        var entry = HostEntry(patterns: [hostAlias])
        apply(to: &entry, assignID: assignID, writeShortCode: writeShortCode)
        return entry
    }

    public static func newID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        return value
    }
}

public struct JumpClient: Identifiable, Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case client = "Client"
        case project = "Internal project"
    }

    public var id: String
    public var name: String
    public var code: String
    public var aliases: [String]
    public var description: String?
    public var kind: Kind
    public var icon: String?

    public init(id: String? = nil, name: String, code: String, aliases: [String] = [], description: String? = nil, kind: Kind = .client, icon: String? = nil) {
        self.id = id ?? slug(name)
        self.name = name
        self.code = code
        self.aliases = aliases
        self.description = description
        self.kind = kind
        self.icon = icon
    }

    enum CodingKeys: String, CodingKey { case id, name, code, aliases, description, kind = "type", icon }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? slug(name)
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
        description = try c.decodeIfPresent(String.self, forKey: .description)
        kind = try c.decodeIfPresent(Kind.self, forKey: .kind) ?? .client
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
    }

    public func matches(connection: JumpConnection) -> Bool {
        if let name = connection.clientName, name.caseInsensitiveCompare(self.name) == .orderedSame { return true }
        if connection.clientName == nil, let code = connection.shortCode, code.caseInsensitiveCompare(self.code) == .orderedSame { return true }
        return false
    }
}

public struct JumpEnvironment: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var code: String
    public var aliases: [String]
    public var hue: Double

    public init(id: String? = nil, name: String, code: String, aliases: [String] = [], hue: Double = 250) {
        self.id = id ?? code
        self.name = name
        self.code = code
        self.aliases = aliases
        self.hue = hue
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? code
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? code
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
        hue = try c.decodeIfPresent(Double.self, forKey: .hue) ?? 250
    }

    public static let palette: [Double] = [250, 185, 145, 65, 25, 320]

    public static func standard(code: String) -> JumpEnvironment {
        switch code.lowercased() {
        case "dev": JumpEnvironment(name: "Development", code: code, aliases: ["development"], hue: 250)
        case "test": JumpEnvironment(name: "Test", code: code, aliases: ["testing"], hue: 185)
        case "staging", "stage": JumpEnvironment(name: "Staging", code: code, aliases: ["stage"], hue: 145)
        case "acc": JumpEnvironment(name: "Acceptatie", code: code, aliases: ["acceptance", "accept"], hue: 65)
        case "prod": JumpEnvironment(name: "Production", code: code, aliases: ["production", "live"], hue: 25)
        default: JumpEnvironment(name: code.prefix(1).uppercased() + code.dropFirst(), code: code, hue: 320)
        }
    }
}

public struct JumpTag: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var aliases: [String]
    public var description: String?

    public init(id: String? = nil, name: String, aliases: [String] = [], description: String? = nil) {
        self.id = id ?? name
        self.name = name
        self.aliases = aliases
        self.description = description
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? name
        aliases = try c.decodeIfPresent([String].self, forKey: .aliases) ?? []
        description = try c.decodeIfPresent(String.self, forKey: .description)
    }
}

public enum ConnectionSource: String, Codable, Sendable {
    case app, launcher, cli
}

public struct JumpHistoryEntry: Codable, Hashable, Sendable {
    public let connectionID: String
    public var hostAlias: String
    public let connectedAt: Date
    public let source: ConnectionSource
    public var count: Int

    public init(connectionID: String, hostAlias: String, connectedAt: Date = Date(), source: ConnectionSource, count: Int = 1) {
        self.connectionID = connectionID
        self.hostAlias = hostAlias
        self.connectedAt = connectedAt
        self.source = source
        self.count = count
    }

    enum CodingKeys: String, CodingKey { case connectionID, hostAlias, connectedAt, source, count }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        connectionID = try c.decode(String.self, forKey: .connectionID)
        hostAlias = try c.decode(String.self, forKey: .hostAlias)
        connectedAt = try c.decode(Date.self, forKey: .connectedAt)
        source = try c.decode(ConnectionSource.self, forKey: .source)
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 1
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(connectionID, forKey: .connectionID)
        try c.encode(hostAlias, forKey: .hostAlias)
        try c.encode(connectedAt, forKey: .connectedAt)
        try c.encode(source, forKey: .source)
        if count != 1 { try c.encode(count, forKey: .count) }
    }
}

public func slug(_ value: String) -> String {
    let lowered = value.lowercased().trimmingCharacters(in: .whitespaces)
    var out = ""
    var lastDash = true
    for scalar in lowered.unicodeScalars {
        if CharacterSet.alphanumerics.contains(scalar), scalar.isASCII {
            out.unicodeScalars.append(scalar)
            lastDash = false
        } else if !lastDash {
            out.append("-")
            lastDash = true
        }
    }
    while out.hasSuffix("-") { out.removeLast() }
    return out
}
