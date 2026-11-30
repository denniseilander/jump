import Foundation

public struct JumpPaths: Sendable, Hashable {
    public var home: URL
    public var sshConfig: URL
    public var jumpConf: URL
    public var catalog: URL
    public var support: URL
    public var legacyHistory: URL
    public var legacyConfig: URL

    public init(home: URL, jumpConf: URL? = nil) {
        self.home = home
        sshConfig = home.appending(path: ".ssh/config")
        self.jumpConf = jumpConf ?? home.appending(path: ".ssh/config.d/jump.conf")
        catalog = home.appending(path: ".config/jump/catalog.json")
        support = home.appending(path: "Library/Application Support/Jump")
        legacyHistory = home.appending(path: ".config/jump/history.json")
        legacyConfig = home.appending(path: ".config/jump/config.json")
    }

    public static var current: JumpPaths {
        let env = ProcessInfo.processInfo.environment
        let home = env["JUMP_HOME"].map { URL(filePath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser
        let conf = env["JUMP_CONF"].map { URL(filePath: $0) }
            ?? UserDefaults(suiteName: Settings.suiteName)?.string(forKey: "jumpConfPath").map { URL(filePath: expandTilde($0, home: home)) }
        return JumpPaths(home: home, jumpConf: conf)
    }

    public var history: URL { support.appending(path: "history.json") }
    public var icons: URL { catalog.deletingLastPathComponent().appending(path: "icons") }

    public func iconURL(_ icon: String?) -> URL? {
        guard let icon, !icon.isEmpty else { return nil }
        if icon.hasPrefix("/") || icon.hasPrefix("~") { return expand(icon) }
        return catalog.deletingLastPathComponent().appending(path: icon)
    }
    public var favorites: URL { support.appending(path: "favorites.json") }
    public var tunnels: URL { support.appending(path: "tunnels.json") }
    public var backups: URL { support.appending(path: "Backups") }
    public var logs: URL { support.appending(path: "Logs") }

    public func expand(_ path: String) -> URL {
        URL(filePath: expandTilde(path, home: home))
    }

    public func abbreviate(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        let homePath = home.path(percentEncoded: false).replacingOccurrences(of: "/$", with: "", options: .regularExpression)
        return path.hasPrefix(homePath + "/") ? "~" + path.dropFirst(homePath.count) : path
    }
}

public func expandTilde(_ path: String, home: URL) -> String {
    let homePath = home.path(percentEncoded: false).replacingOccurrences(of: "/$", with: "", options: .regularExpression)
    if path == "~" { return homePath }
    if path.hasPrefix("~/") { return homePath + path.dropFirst(1) }
    return path
}
