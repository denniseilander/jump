import Foundation
import JumpCore

@Observable
@MainActor
final class TunnelManager {
    enum Status: Equatable {
        case stopped
        case connecting
        case running(since: Date)
        case retrying(String)
        case failed(String)

        var isActive: Bool {
            switch self {
            case .connecting, .running, .retrying: true
            case .stopped, .failed: false
            }
        }
    }

    private(set) var saved: [JumpTunnel]
    private(set) var statuses: [String: Status] = [:]
    @ObservationIgnored private var processes: [String: Process] = [:]
    @ObservationIgnored private var stopping: Set<String> = []
    @ObservationIgnored private var attempts: [String: Int] = [:]
    @ObservationIgnored private let store: JumpStore
    @ObservationIgnored var alias: (String) -> String? = { _ in nil }

    init(store: JumpStore) {
        self.store = store
        saved = store.tunnels
        stopLeftovers()
    }

    private var pidFile: URL { store.paths.support.appending(path: "tunnels.pids") }

    private func recordPIDs() {
        let pids = processes.values.map { String($0.processIdentifier) }.joined(separator: "\n")
        try? pids.write(to: pidFile, atomically: true, encoding: .utf8)
    }

    private func stopLeftovers() {
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8) else { return }
        for pid in text.split(separator: "\n").compactMap({ pid_t($0) }) {
            var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            if proc_pidpath(pid, &path, UInt32(path.count)) > 0, String(cString: path) == "/usr/bin/ssh" { kill(pid, SIGTERM) }
        }
        try? FileManager.default.removeItem(at: pidFile)
    }

    func refresh() { saved = store.tunnels }

    var active: [JumpTunnel] { saved.filter { status($0).isActive } }

    func status(_ tunnel: JumpTunnel) -> Status { statuses[tunnel.id] ?? .stopped }

    func tunnels(of connection: JumpConnection) -> [JumpTunnel] { saved.filter { $0.connectionID == connection.id } }

    func save(_ tunnel: JumpTunnel) throws {
        var next = saved
        if let index = next.firstIndex(where: { $0.id == tunnel.id }) { next[index] = tunnel } else { next.append(tunnel) }
        try store.saveTunnels(next)
        saved = next
    }

    func remove(_ tunnel: JumpTunnel) {
        stop(tunnel)
        let next = saved.filter { $0.id != tunnel.id }
        try? store.saveTunnels(next)
        saved = next
    }

    func toggle(_ tunnel: JumpTunnel) {
        status(tunnel).isActive ? stop(tunnel) : start(tunnel)
    }

    func start(_ tunnel: JumpTunnel) {
        guard processes[tunnel.id] == nil else { return }
        guard let alias = alias(tunnel.connectionID) else {
            statuses[tunnel.id] = .failed("The connection no longer exists")
            return
        }
        if let other = active.first(where: { $0.localPort == tunnel.localPort && $0.id != tunnel.id }) {
            statuses[tunnel.id] = .failed("Port \(tunnel.localPort) is in use by \(other.title)")
            return
        }
        if Self.isListening(port: tunnel.localPort) {
            statuses[tunnel.id] = .failed("Port \(tunnel.localPort) is already in use on this Mac")
            return
        }
        stopping.remove(tunnel.id)
        attempts[tunnel.id] = 0
        statuses[tunnel.id] = .connecting
        launch(tunnel, alias: alias)
    }

    func stop(_ tunnel: JumpTunnel) {
        stopping.insert(tunnel.id)
        if let process = processes[tunnel.id] {
            process.terminate()
        } else {
            statuses[tunnel.id] = .stopped
        }
    }

    func stopAll() {
        for (id, process) in processes {
            stopping.insert(id)
            process.terminate()
            process.waitUntilExit()
        }
    }

    private func launch(_ tunnel: JumpTunnel, alias: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ssh")
        process.arguments = JumpTunnel.sshArguments(alias: alias, tunnels: [tunnel], interactive: false)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        process.standardError = errors
        process.terminationHandler = { [weak self] _ in
            let output = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let message = output.split(whereSeparator: \.isNewline).last.map(String.init)
            Task { @MainActor in self?.exited(tunnel, message: message) }
        }
        do {
            try process.run()
        } catch {
            statuses[tunnel.id] = .failed(error.localizedDescription)
            return
        }
        processes[tunnel.id] = process
        recordPIDs()
        Task { await waitUntilListening(tunnel, process: process) }
    }

    private func waitUntilListening(_ tunnel: JumpTunnel, process: Process) async {
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline, processes[tunnel.id] === process {
            if Self.isListening(port: tunnel.localPort) {
                statuses[tunnel.id] = .running(since: Date())
                attempts[tunnel.id] = 0
                return
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    private func exited(_ tunnel: JumpTunnel, message: String?) {
        processes[tunnel.id] = nil
        recordPIDs()
        if stopping.remove(tunnel.id) != nil {
            statuses[tunnel.id] = .stopped
            return
        }
        switch status(tunnel) {
        case .running, .retrying:
            let attempt = (attempts[tunnel.id] ?? 0) + 1
            attempts[tunnel.id] = attempt
            let delay = min(60, 1 << min(attempt, 6))
            statuses[tunnel.id] = .retrying("Lost the connection, retrying in \(delay) s" + (message.map { " · \($0)" } ?? ""))
            Task {
                try? await Task.sleep(for: .seconds(delay))
                guard case .retrying = status(tunnel), !stopping.contains(tunnel.id), let alias = alias(tunnel.connectionID) else { return }
                launch(tunnel, alias: alias)
            }
        default:
            statuses[tunnel.id] = .failed(message ?? "ssh exited before the tunnel was up")
        }
    }

    nonisolated static func isListening(port: Int) -> Bool {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socket >= 0 else { return false }
        defer { close(socket) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(UInt16(port).bigEndian)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }
}
