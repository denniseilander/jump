import Foundation

public struct ReachabilityResult: Sendable {
    public let host: String
    public let port: Int
    public let via: String?
    public let error: String?
    public let milliseconds: Int
    public let skipped: Bool

    public var reachable: Bool { error == nil }

    public var route: String {
        "\(host):\(port)" + (via.map { " (first hop \($0))" } ?? "")
    }
}

public enum Reachability {
    public static var precheckSeconds: Double {
        guard Settings.defaults.object(forKey: "ssh.precheckSeconds") != nil else { return 3 }
        return max(0, Settings.defaults.double(forKey: "ssh.precheckSeconds"))
    }

    public static func check(_ connection: JumpConnection, timeout: Double, known: [JumpConnection] = []) -> ReachabilityResult {
        let effective = sshEffective(connection.hostAlias)
        if let command = effective["proxycommand"], command.lowercased() != "none" {
            return ReachabilityResult(host: connection.hostname, port: connection.port ?? 22, via: nil, error: nil, milliseconds: 0, skipped: true)
        }
        let resolved = effective["hostname"].flatMap { $0 == connection.hostAlias.lowercased() ? nil : $0 }
        var host = resolved ?? connection.hostname
        var port = resolved == nil ? connection.port ?? 22 : Int(effective["port"] ?? "") ?? connection.port ?? 22
        var via: String?
        if let proxy = resolved == nil ? connection.proxyJump : effective["proxyjump"], !proxy.isEmpty, proxy.lowercased() != "none" {
            let hop = String(proxy.split(separator: ",").first ?? "")
            let hostPart = String(hop.split(separator: "@").last ?? Substring(hop))
            let name = String(hostPart.split(separator: ":").first ?? Substring(hostPart))
            if let hop = known.first(where: { $0.hostAlias == name }) {
                host = hop.hostname.isEmpty ? name : hop.hostname
                port = hop.port ?? 22
            } else {
                let hopConfig = sshEffective(name)
                host = hopConfig["hostname"] ?? name
                port = Int(hopConfig["port"] ?? "") ?? Int(hostPart.split(separator: ":").dropFirst().first ?? "") ?? 22
            }
            via = name
        }
        let start = Date()
        let error = tcpCheck(host: host, port: port, timeout: timeout)
        return ReachabilityResult(host: host, port: port, via: via, error: error, milliseconds: Int(Date().timeIntervalSince(start) * 1000), skipped: false)
    }

    public static func sshEffective(_ alias: String) -> [String: String] {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ssh")
        process.arguments = ["-G", alias]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        var out: [String: String] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1)
            if parts.count == 2, out[String(parts[0])] == nil { out[String(parts[0])] = String(parts[1]) }
        }
        return out
    }

    public static func tcpCheck(host: String, port: Int, timeout: Double) -> String? {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: IPPROTO_TCP,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &info) == 0, let first = info else { return "could not resolve \(host)" }
        defer { freeaddrinfo(info) }
        var lastError = "connection failed"
        var pointer: UnsafeMutablePointer<addrinfo>? = first
        while let ai = pointer {
            pointer = ai.pointee.ai_next
            let fd = socket(ai.pointee.ai_family, ai.pointee.ai_socktype, ai.pointee.ai_protocol)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            if connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen) == 0 { return nil }
            guard errno == EINPROGRESS else {
                lastError = String(cString: strerror(errno))
                continue
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            if poll(&pfd, 1, Int32(timeout * 1000)) == 0 {
                lastError = "no answer within \(timeout.formatted()) s"
                continue
            }
            var error: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length)
            if error == 0 { return nil }
            lastError = String(cString: strerror(error))
        }
        return lastError
    }
}

public struct SSHTestResult: Equatable, Sendable {
    public let ok: Bool
    public let message: String
    public let hint: String?
}

extension Reachability {
    public static func sshTest(entry: [String], alias: String, paths: JumpPaths, timeout: Int = 8) -> SSHTestResult {
        let dir = FileManager.default.temporaryDirectory.appending(path: "jump-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = dir.appending(path: "config")
        let known = dir.appending(path: "known_hosts")
        let text = (entry + ["", "Match all", "  Include \"\(paths.sshConfig.path(percentEncoded: false))\""]).joined(separator: "\n") + "\n"
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try text.write(to: config, atomically: true, encoding: .utf8)
        } catch {
            return SSHTestResult(ok: false, message: error.localizedDescription, hint: nil)
        }
        let realKnown = paths.home.appending(path: ".ssh/known_hosts").path(percentEncoded: false)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ssh")
        process.arguments = [
            "-F", config.path(percentEncoded: false),
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=\(timeout)",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "UserKnownHostsFile=\"\(known.path(percentEncoded: false))\" \"\(realKnown)\"",
            "-o", "ClearAllForwardings=yes",
            "-o", "ControlPath=none",
            "-T", "-n", alias, "true",
        ]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return SSHTestResult(ok: false, message: "Could not start /usr/bin/ssh", hint: nil) }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(timeout * 2), execute: killer)
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()
        if process.terminationReason == .uncaughtSignal {
            return SSHTestResult(ok: false, message: "No answer within \(timeout * 2) s", hint: "VPN off, or a first hop that never answers?")
        }
        if process.terminationStatus != 255 {
            return SSHTestResult(ok: true, message: "Logged in", hint: nil)
        }
        let line = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last { !$0.isEmpty && !$0.hasPrefix("Warning: Permanently added") } ?? "ssh failed"
        return SSHTestResult(ok: false, message: line, hint: hint(for: line))
    }

    static func hint(for line: String) -> String? {
        let lower = line.lowercased()
        if lower.contains("permission denied") { return "Server answers, but refuses this user or key. Check User and Identity, or run ssh-add if the key has a passphrase." }
        if lower.contains("timed out") { return "No answer. VPN off, or wrong HostName, Port or ProxyJump?" }
        if lower.contains("could not resolve") { return "HostName doesn't resolve. Typo, or a name that only resolves on the VPN?" }
        if lower.contains("connection refused") { return "Host is up, but nothing listens on that port." }
        if lower.contains("host key verification failed") || lower.contains("identification has changed") { return "The server's host key differs from the one in known_hosts." }
        return nil
    }
}
