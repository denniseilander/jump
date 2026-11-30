import Foundation

public struct JumpTunnel: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case forward
        case socks
    }

    public var id: String
    public var connectionID: String
    public var kind: Kind
    public var localPort: Int
    public var remoteHost: String
    public var remotePort: Int
    public var name: String

    public init(id: String = UUID().uuidString, connectionID: String, kind: Kind, localPort: Int, remoteHost: String = "localhost", remotePort: Int = 0, name: String = "") {
        self.id = id
        self.connectionID = connectionID
        self.kind = kind
        self.localPort = localPort
        self.remoteHost = remoteHost
        self.remotePort = remotePort
        self.name = name
    }

    public var forwardArguments: [String] {
        switch kind {
        case .forward: ["-L", "127.0.0.1:\(localPort):\(remoteHost):\(remotePort)"]
        case .socks: ["-D", "127.0.0.1:\(localPort)"]
        }
    }

    public var localAddress: String {
        switch kind {
        case .forward: "localhost:\(localPort)"
        case .socks: "socks5://127.0.0.1:\(localPort)"
        }
    }

    public var summary: String {
        switch kind {
        case .forward: "\(localPort) → \(remoteHost):\(remotePort)"
        case .socks: "SOCKS proxy on \(localPort)"
        }
    }

    public var title: String { name.isEmpty ? summary : name }

    public var validationError: String? {
        if !(1...65535).contains(localPort) { return "Local port must be 1–65535" }
        guard kind == .forward else { return nil }
        if remoteHost.trimmingCharacters(in: .whitespaces).isEmpty || remoteHost.contains(where: \.isWhitespace) { return "Remote host is required, without spaces" }
        if !(1...65535).contains(remotePort) { return "Remote port must be 1–65535" }
        return nil
    }

    public static func sshArguments(alias: String, tunnels: [JumpTunnel], interactive: Bool) -> [String] {
        var arguments = ["-N", "-o", "ExitOnForwardFailure=yes", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3", "-o", "ConnectTimeout=10"]
        if !interactive { arguments += ["-o", "BatchMode=yes"] }
        return arguments + tunnels.flatMap(\.forwardArguments) + [alias]
    }

    public static func parseForward(_ spec: String, connectionID: String) -> JumpTunnel? {
        let parts = spec.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch parts.count {
        case 2:
            guard let local = Int(parts[0]), let remote = Int(parts[1]) else { return nil }
            return JumpTunnel(connectionID: connectionID, kind: .forward, localPort: local, remotePort: remote)
        case 3:
            guard let local = Int(parts[0]), let remote = Int(parts[2]) else { return nil }
            return JumpTunnel(connectionID: connectionID, kind: .forward, localPort: local, remoteHost: parts[1], remotePort: remote)
        default:
            return nil
        }
    }
}

public extension JumpStore {
    var tunnels: [JumpTunnel] {
        guard let data = try? Data(contentsOf: paths.tunnels) else { return [] }
        return (try? JSONDecoder().decode([JumpTunnel].self, from: data)) ?? []
    }

    func tunnels(of connection: JumpConnection) -> [JumpTunnel] {
        tunnels.filter { $0.connectionID == connection.id }
    }

    func saveTunnels(_ tunnels: [JumpTunnel]) throws {
        try FileManager.default.createDirectory(at: paths.support, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try atomicWrite(try encoder.encode(tunnels), to: paths.tunnels, permissions: 0o600)
    }
}
