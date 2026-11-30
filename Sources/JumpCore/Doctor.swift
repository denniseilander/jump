import Foundation

public let jumpVersion = "1.0.0"

public struct DoctorCheck: Hashable, Sendable {
    public enum Status: String, Sendable { case ok, warning, error }
    public let status: Status
    public let message: String
}

public struct DoctorReport: Sendable {
    public let checks: [DoctorCheck]
    public let issues: [ValidationIssue]

    public var hasErrors: Bool { checks.contains { $0.status == .error } }

    public func rendered(color: Bool = false) -> String {
        func mark(_ status: DoctorCheck.Status) -> String {
            let symbol = status == .ok ? "✓" : status == .warning ? "!" : "✗"
            guard color else { return symbol }
            let code = status == .ok ? "32" : status == .warning ? "33" : "31"
            return "\u{1B}[\(code)m\(symbol)\u{1B}[0m"
        }
        var lines = ["Jump Doctor", ""]
        for check in checks where check.status == .ok { lines.append("\(mark(.ok)) \(check.message)") }
        let problems = checks.filter { $0.status != .ok }
        if !problems.isEmpty {
            lines.append("")
            for check in problems { lines.append("\(mark(check.status)) \(check.message)") }
        }
        if !issues.isEmpty {
            lines.append("")
            for issue in issues.sorted(by: { ($0.line ?? 0) < ($1.line ?? 0) }) {
                let where_ = issue.line.map { "jump.conf:\($0)  " } ?? ""
                lines.append("   \(where_)\(issue.message)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

public enum SSHInclude {
    public static func isIncluded(paths: JumpPaths) -> Bool {
        guard let text = try? String(contentsOf: paths.sshConfig, encoding: .utf8) else { return false }
        let target = paths.jumpConf.path(percentEncoded: false)
        let sshDir = paths.home.appending(path: ".ssh").path(percentEncoded: false)
        for option in SSHConfigDocument(parsing: text).nodes.compactMap({ node -> SSHOption? in
            if case .line(let raw) = node { return SSHOption.parse(raw) }
            return nil
        }) where option.key.lowercased() == "include" {
            for pattern in option.value.split(whereSeparator: \.isWhitespace).map(String.init) {
                var expanded = expandTilde(pattern, home: paths.home)
                if !expanded.hasPrefix("/") { expanded = sshDir + "/" + expanded }
                if fnmatch(expanded, target, 0) == 0 { return true }
            }
        }
        return false
    }

    public static let includeLine = "Include ~/.ssh/config.d/*.conf"

    public static func addInclude(paths: JumpPaths) throws {
        let existing = (try? String(contentsOf: paths.sshConfig, encoding: .utf8)) ?? ""
        let text = includeLine + "\n\n" + existing
        try FileManager.default.createDirectory(at: paths.sshConfig.deletingLastPathComponent(), withIntermediateDirectories: true)
        let backup = paths.sshConfig.deletingLastPathComponent().appending(path: "config.jump-backup")
        if !existing.isEmpty { try? existing.write(to: backup, atomically: true, encoding: .utf8) }
        try text.write(to: paths.sshConfig, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.sshConfig.path(percentEncoded: false))
    }
}

public enum Doctor {
    public static func run(store: JumpStore, cliVersion: String? = nil) -> DoctorReport {
        let paths = store.paths
        var checks: [DoctorCheck] = []
        let fm = FileManager.default
        if fm.fileExists(atPath: paths.jumpConf.path(percentEncoded: false)) {
            checks.append(.init(status: .ok, message: "\(paths.abbreviate(paths.jumpConf)) exists"))
        } else {
            checks.append(.init(status: .error, message: "\(paths.abbreviate(paths.jumpConf)) not found"))
        }
        for (url, label) in [(paths.sshConfig, "~/.ssh/config"), (paths.jumpConf, paths.abbreviate(paths.jumpConf))] {
            guard let mode = (try? fm.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.posixPermissions] as? Int else { continue }
            if mode & 0o077 == 0 {
                checks.append(.init(status: .ok, message: "\(label) permissions \(String(mode, radix: 8))"))
            } else {
                checks.append(.init(status: .warning, message: "\(label) has permissions \(String(mode, radix: 8)) — run chmod 600 \(label)"))
            }
        }
        if !fm.isExecutableFile(atPath: "/usr/bin/ssh") {
            checks.append(.init(status: .error, message: "/usr/bin/ssh not found"))
        }
        if SSHInclude.isIncluded(paths: paths) {
            checks.append(.init(status: .ok, message: "SSH config includes \(paths.abbreviate(paths.jumpConf))"))
        } else {
            checks.append(.init(status: .error, message: "~/.ssh/config does not Include \(paths.abbreviate(paths.jumpConf)) — add: \(SSHInclude.includeLine)"))
        }
        if let error = store.catalogError {
            checks.append(.init(status: .error, message: "catalog.json is invalid: \(error)"))
        } else if store.catalogExists {
            checks.append(.init(status: .ok, message: "catalog.json valid"))
        } else {
            checks.append(.init(status: .warning, message: "no catalog.json yet — clients, environments and tags are derived from jump.conf"))
        }
        let catalog = store.catalog
        checks.append(.init(status: .ok, message: "\(store.connections.count) connections"))
        checks.append(.init(status: .ok, message: "\(catalog.clients.count) clients"))
        checks.append(.init(status: .ok, message: "\(catalog.environments.count) environments"))
        checks.append(.init(status: .ok, message: "\(catalog.tags.count) tags"))

        let issues = Validator(paths: paths).validate(document: store.document, catalog: catalog, catalogExists: store.catalogExists)
        let grouped = Dictionary(grouping: issues, by: \.code)
        let labels: [(ValidationIssue.Code, String, String)] = [
            (.duplicateHost, "duplicate Host alias", "duplicate Host aliases"),
            (.duplicateID, "duplicate Jump ID", "duplicate Jump IDs"),
            (.malformedMetadata, "broken metadata line", "broken metadata lines"),
            (.invalidHost, "invalid Host alias", "invalid Host aliases"),
            (.invalidPort, "invalid port", "invalid ports"),
            (.missingIdentity, "missing identity file", "missing identity files"),
            (.missingProxyJump, "missing ProxyJump target", "missing ProxyJump targets"),
            (.unknownClient, "unknown client", "unknown clients"),
            (.unknownEnvironment, "unknown environment", "unknown environments"),
            (.unknownTag, "unknown tag", "unknown tags"),
        ]
        for (code, one, many) in labels {
            guard let list = grouped[code], let first = list.first else { continue }
            checks.append(.init(status: first.severity == .error ? .error : .warning, message: "\(list.count) \(list.count == 1 ? one : many)"))
        }
        if let cliVersion {
            let same = cliVersion == jumpVersion
            checks.append(.init(status: same ? .ok : .warning, message: same ? "CLI \(cliVersion) matches app" : "CLI \(cliVersion) differs from app \(jumpVersion)"))
        }
        return DoctorReport(checks: checks, issues: issues)
    }
}
