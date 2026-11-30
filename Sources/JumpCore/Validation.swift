import Foundation

public struct ValidationIssue: Hashable, Sendable, Identifiable {
    public enum Severity: String, Sendable, Comparable {
        case info, warning, error
        public static func < (a: Severity, b: Severity) -> Bool {
            [.info, .warning, .error].firstIndex(of: a)! < [.info, .warning, .error].firstIndex(of: b)!
        }
    }

    public enum Code: String, Sendable {
        case duplicateHost, invalidHost, invalidPort, malformedMetadata, duplicateID
        case missingIdentity, unknownTag, unknownClient, unknownEnvironment, missingProxyJump
        case missingHostName
    }

    public let severity: Severity
    public let code: Code
    public let message: String
    public let alias: String?
    public let line: Int?

    public var id: String { "\(code.rawValue)|\(alias ?? "")|\(message)" }

    public init(_ severity: Severity, _ code: Code, _ message: String, alias: String? = nil, line: Int? = nil) {
        self.severity = severity
        self.code = code
        self.message = message
        self.alias = alias
        self.line = line
    }

    public static func == (a: ValidationIssue, b: ValidationIssue) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct Validator: Sendable {
    public let paths: JumpPaths
    public var knownHosts: Set<String>

    public init(paths: JumpPaths, knownHosts: Set<String>? = nil) {
        self.paths = paths
        self.knownHosts = knownHosts ?? Self.hostsOutsideJump(paths: paths)
    }

    public static func hostsOutsideJump(paths: JumpPaths) -> Set<String> {
        guard let text = try? String(contentsOf: paths.sshConfig, encoding: .utf8) else { return [] }
        return Set(SSHConfigDocument(parsing: text).entries.flatMap(\.patterns))
    }

    public func validate(document: SSHConfigDocument, catalog: Catalog, catalogExists: Bool) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        let entries = document.entries.filter { !$0.isPattern }
        var aliasCount: [String: Int] = [:]
        var idCount: [String: Int] = [:]
        for entry in entries {
            aliasCount[entry.alias, default: 0] += 1
            if let id = entry.metadata?["id"] { idCount[id, default: 0] += 1 }
        }
        let aliases = Set(entries.map(\.alias))
        var reportedAliases = Set<String>()
        var reportedIDs = Set<String>()

        for entry in entries {
            let alias = entry.alias
            let line = entry.line
            if aliasCount[alias, default: 0] > 1, reportedAliases.insert(alias).inserted {
                issues.append(.init(.error, .duplicateHost, "Host \(alias) is defined \(aliasCount[alias]!) times", alias: alias, line: line))
            }
            if let id = entry.metadata?["id"], idCount[id, default: 0] > 1, reportedIDs.insert(id).inserted {
                issues.append(.init(.error, .duplicateID, "Jump id \(id) is used by more than one entry", alias: alias, line: line))
            }
            if let error = entry.metadataError {
                issues.append(.init(.error, .malformedMetadata, "Broken # jump: metadata above \(alias): \(error)", alias: alias, line: line - 1))
            }
            if let message = Self.hostAliasProblem(alias) {
                issues.append(.init(.error, .invalidHost, "Host \(alias): \(message)", alias: alias, line: line))
            }
            if let port = entry.value("Port"), Int(port).map({ !(1...65535).contains($0) }) ?? true {
                issues.append(.init(.error, .invalidPort, "\(alias): port \(port) is not 1–65535", alias: alias, line: line))
            }
            let connection = JumpConnection(entry: entry)
            if let identity = connection.identityFile, !FileManager.default.fileExists(atPath: paths.expand(identity).path(percentEncoded: false)) {
                issues.append(.init(.warning, .missingIdentity, "\(alias): IdentityFile \(identity) doesn't exist", alias: alias, line: line))
            }
            if let proxy = connection.proxyJump {
                let targets = proxy.split(separator: ",").map { hop in
                    String(hop.split(separator: "@").last ?? hop).split(separator: ":").first.map(String.init) ?? String(hop)
                }
                for target in targets where !aliases.contains(target) && !knownHosts.contains(target) && !target.contains(".") && Self.ipv4(target) == nil {
                    issues.append(.init(.warning, .missingProxyJump, "\(alias): ProxyJump target \(target) not found", alias: alias, line: line))
                }
            }
            guard catalogExists, connection.isManaged else { continue }
            if let env = connection.environmentCode, catalog.environment(code: env) == nil {
                issues.append(.init(.warning, .unknownEnvironment, "\(alias): environment \(env) is not registered", alias: alias, line: line))
            }
            if connection.clientName != nil || connection.shortCode != nil, catalog.client(for: connection) == nil {
                issues.append(.init(.warning, .unknownClient, "\(alias): client \(connection.clientName ?? connection.shortCode ?? "") is not registered", alias: alias, line: line))
            }
            for tag in connection.displayTags where catalog.tag(named: tag) == nil {
                issues.append(.init(.warning, .unknownTag, "\(alias): tag \(tag) is not registered", alias: alias, line: line))
            }
        }
        return issues
    }

    public static func hostAliasProblem(_ alias: String) -> String? {
        if alias.isEmpty { return "Required" }
        if alias.contains(where: \.isWhitespace) { return "Host alias cannot contain spaces" }
        if alias.contains(where: { "*?!".contains($0) }) { return "Wildcards make this a pattern, not a connection" }
        if alias.contains(where: { "\"'`$;&|<>\\#".contains($0) }) { return "Host alias contains characters OpenSSH or a shell would interpret" }
        return nil
    }

    static func ipv4(_ value: String) -> [Int]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let numbers = parts.compactMap { $0.allSatisfy(\.isNumber) && !$0.isEmpty ? Int($0) : nil }
        return numbers.count == 4 && numbers.allSatisfy { $0 <= 255 } ? numbers : nil
    }

    public static func isValidHostName(_ host: String) -> Bool {
        if host.isEmpty { return false }
        if host.allSatisfy({ $0.isNumber || $0 == "." }) { return ipv4(host) != nil }
        if host.contains(":") { return host.allSatisfy { $0.isHexDigit || $0 == ":" || $0 == "." } }
        if host.hasPrefix("%") || host.contains("%h") { return true }
        if host.range(of: #"^\d+\.[\d.]*[a-zA-Z]"#, options: .regularExpression) != nil { return false }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        return host.count <= 253 && labels.allSatisfy { label in
            !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-"
                && label.allSatisfy { ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") && $0.isASCII }
        }
    }
}

public struct DraftValidation: Sendable {
    public var errors: [String: String] = [:]
    public var warnings: [String: String] = [:]
    public var hostSuggestion: String?
    public var freeAlias: String?
    public var isValid: Bool { errors.isEmpty }

    public init(connection draft: JumpConnection, clientChosen: Bool, originalAlias: String?, existing: [JumpConnection], paths: JumpPaths) {
        if !clientChosen { errors["client"] = "Choose a client or project" }
        if (draft.role ?? "").trimmingCharacters(in: .whitespaces).isEmpty { errors["role"] = "Give it a role, e.g. Gateway or Database" }
        if let problem = Validator.hostAliasProblem(draft.hostAlias) {
            errors["alias"] = problem
        } else if let duplicate = existing.first(where: { $0.hostAlias == draft.hostAlias && $0.hostAlias != originalAlias }) {
            errors["alias"] = "Already used by \(duplicate.clientName ?? duplicate.shortCode ?? "another connection") · \(duplicate.resolvedRole)"
            var n = 2
            while existing.contains(where: { $0.hostAlias == "\(draft.hostAlias)-\(n)" }) { n += 1 }
            freeAlias = "\(draft.hostAlias)-\(n)"
        }
        if draft.hostname.isEmpty {
            errors["host"] = "Required"
        } else if !Validator.isValidHostName(draft.hostname) {
            let fix = draft.hostname.replacingOccurrences(of: "l", with: "1").replacingOccurrences(of: "o", with: "0").replacingOccurrences(of: "O", with: "0")
            hostSuggestion = Validator.isValidHostName(fix) && fix != draft.hostname ? fix : nil
            errors["host"] = "Not a valid IP address or hostname" + (hostSuggestion.map { ". Did you mean \($0)?" } ?? "")
        }
        if let user = draft.user, user.contains(where: \.isWhitespace) { errors["user"] = "User cannot contain spaces" }
        if (draft.user ?? "").isEmpty { errors["user"] = "Required" }
        if let port = draft.port, !(1...65535).contains(port) { errors["port"] = "Port must be 1–65535" }
        if let identity = draft.identityFile, !identity.isEmpty,
           !FileManager.default.fileExists(atPath: paths.expand(identity).path(percentEncoded: false)) {
            warnings["identity"] = "\(identity) doesn't exist on disk"
        }
        if let proxy = draft.proxyJump, proxy == draft.hostAlias { errors["proxy"] = "A connection cannot jump through itself" }
    }
}
