import Foundation

public enum Settings {
    public static let suiteName = ProcessInfo.processInfo.environment["JUMP_DEFAULTS"]
        ?? (Bundle.main.object(forInfoDictionaryKey: "JumpDefaultsSuite") as? String)
        ?? "io.github.denniseilander.jump"

    public static let urlScheme = ProcessInfo.processInfo.environment["JUMP_URL_SCHEME"]
        ?? (Bundle.main.object(forInfoDictionaryKey: "JumpURLScheme") as? String)
        ?? "jump"

    public static var isDevBuild: Bool { suiteName.hasSuffix(".dev") }

    public static var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Jump SSH"
    }
    public static var defaults: UserDefaults { UserDefaults(suiteName: suiteName) ?? .standard }

    public static var searchOptions: SearchOptions {
        SearchOptions(
            matchHosts: bool("search.matchHosts", default: true),
            matchDescriptions: bool("search.matchDescriptions", default: true),
            showCloseMatches: bool("search.showCloseMatches", default: true)
        )
    }

    public static var keepHistory: Bool { bool("history.keep", default: true) }

    public static var historyRetentionDays: Int {
        let value = defaults.integer(forKey: "history.retentionDays")
        return value > 0 ? value : 90
    }

    public static var defaultIdentity: String {
        defaults.string(forKey: "ssh.defaultIdentity") ?? legacy?.defaultIdentity ?? "~/.ssh/id_ed25519"
    }

    public static var connectTimeout: Int? {
        let value = defaults.integer(forKey: "ssh.connectTimeout")
        if value > 0 { return value }
        return defaults.object(forKey: "ssh.connectTimeout") == nil ? legacy?.connectTimeout : nil
    }

    public static func sshArguments(hostAlias: String) -> [String] {
        (connectTimeout.map { ["-o", "ConnectTimeout=\($0)"] } ?? []) + [hostAlias]
    }

    public static func sshCommand(hostAlias: String) -> String {
        (["ssh"] + sshArguments(hostAlias: hostAlias)).joined(separator: " ")
    }

    struct LegacyConfig: Decodable {
        let defaultIdentity: String?
        let connectTimeout: Int?

        enum CodingKeys: String, CodingKey {
            case defaultIdentity = "default_identity"
            case connectTimeout = "connect_timeout"
        }
    }

    static var legacy: LegacyConfig? {
        guard let data = try? Data(contentsOf: JumpPaths.current.legacyConfig) else { return nil }
        return try? JSONDecoder().decode(LegacyConfig.self, from: data)
    }

    static func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
    }
}
