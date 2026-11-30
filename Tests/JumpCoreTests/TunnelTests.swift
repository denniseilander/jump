import Foundation
import Testing
@testable import JumpCore

@Suite struct TunnelTests {
    @Test func bindsEveryForwardToLoopbackOnly() {
        let db = JumpTunnel(connectionID: "A1", kind: .forward, localPort: 5433, remoteHost: "db.internal", remotePort: 5432)
        let proxy = JumpTunnel(connectionID: "A1", kind: .socks, localPort: 1080)

        let arguments = JumpTunnel.sshArguments(alias: "nw-db-prod", tunnels: [db, proxy], interactive: false)

        #expect(arguments.contains("BatchMode=yes"))
        #expect(arguments.suffix(5) == ["-L", "127.0.0.1:5433:db.internal:5432", "-D", "127.0.0.1:1080", "nw-db-prod"])
        #expect(!JumpTunnel.sshArguments(alias: "x", tunnels: [proxy], interactive: true).contains("BatchMode=yes"))
    }

    @Test func parsesTheShortAndTheLongForwardSpec() {
        #expect(JumpTunnel.parseForward("5433:5432", connectionID: "A1")?.forwardArguments == ["-L", "127.0.0.1:5433:localhost:5432"])
        #expect(JumpTunnel.parseForward("8080:web.internal:80", connectionID: "A1")?.remoteHost == "web.internal")
        #expect(JumpTunnel.parseForward("8080", connectionID: "A1") == nil)
        #expect(JumpTunnel.parseForward("a:b", connectionID: "A1") == nil)
    }

    @Test func storesTunnelsOnlyReadableByTheUser() throws {
        let sandbox = Sandbox()
        let store = sandbox.store()
        let tunnel = JumpTunnel(connectionID: "A1", kind: .socks, localPort: 1080)

        try store.saveTunnels([tunnel])

        #expect(store.tunnels == [tunnel])
        let permissions = try FileManager.default.attributesOfItem(atPath: sandbox.paths.tunnels.path(percentEncoded: false))[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }
}
