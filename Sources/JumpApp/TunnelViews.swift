import AppKit
import JumpCore
import SwiftUI

extension TunnelManager.Status {
    var color: Color {
        switch self {
        case .running: .jOk
        case .connecting, .retrying: .orange
        case .failed: .jErr
        case .stopped: .jInk3
        }
    }

    var label: String {
        switch self {
        case .stopped: "Stopped"
        case .connecting: "Connecting…"
        case .running(let since): "Running since \(since.formatted(date: .omitted, time: .shortened))"
        case .retrying(let message), .failed(let message): message
        }
    }
}

struct TunnelsSection: View {
    let connection: JumpConnection
    @Environment(AppModel.self) private var model
    @State private var draft: JumpTunnel?

    var body: some View {
        InspectorSection(title: "Tunnels") {
            ForEach(model.tunnels.tunnels(of: connection)) { tunnel in
                TunnelRow(tunnel: tunnel)
                    .contextMenu {
                        Button("Edit…") { draft = tunnel }
                        Button("Copy Address") { model.copy(tunnel.localAddress) }
                        Divider()
                        Button("Delete", role: .destructive) { model.tunnels.remove(tunnel) }
                    }
            }
            if let draft {
                TunnelForm(tunnel: draft, onCancel: { self.draft = nil }) { saved in
                    do {
                        try model.tunnels.save(saved)
                        self.draft = nil
                    } catch {
                        model.show(error.localizedDescription, error: true)
                    }
                }
            } else {
                HStack(spacing: 14) {
                    Button("+ Port forward") { draft = JumpTunnel(connectionID: connection.id, kind: .forward, localPort: 8080, remotePort: 80) }
                    Button("+ SOCKS proxy") { draft = JumpTunnel(connectionID: connection.id, kind: .socks, localPort: 1080) }
                }
                .buttonStyle(.jLink)
            }
        }
    }
}

struct TunnelRow: View {
    let tunnel: JumpTunnel
    var showConnection = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let status = model.tunnels.status(tunnel)
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(status.color).frame(width: 8, height: 8).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(tunnel.title).fontWeight(.medium).lineLimit(1)
                Text(showConnection ? "\(model.connection(tunnel.connectionID)?.hostAlias ?? "?") · \(tunnel.localAddress)" : tunnel.localAddress)
                    .font(.mono(11.5))
                    .foregroundStyle(Color.jInk2)
                    .lineLimit(1)
                    .textSelection(.enabled)
                if status != .stopped {
                    Text(status.label)
                        .font(.system(size: 11))
                        .foregroundStyle(status.color == .jInk3 ? Color.jInk2 : status.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            if case .running = status {
                Button { model.copy(tunnel.localAddress) } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.jSubtle)
                    .help("Copy \(tunnel.localAddress)")
            }
            Button(status.isActive ? "Stop" : "Start") { model.tunnels.toggle(tunnel) }
                .buttonStyle(status.isActive ? .jSecondary : .jPrimary)
        }
        .font(.system(size: 13))
    }
}

struct TunnelForm: View {
    @State var tunnel: JumpTunnel
    let onCancel: () -> Void
    let onSave: (JumpTunnel) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tunnel.kind == .forward ? "Port forward" : "SOCKS proxy").font(.system(size: 12, weight: .semibold))
            TextField(tunnel.kind == .forward ? "Name, e.g. Postgres" : "Name, e.g. Internal web", text: $tunnel.name).jField()
            HStack(spacing: 6) {
                TextField("Local", value: $tunnel.localPort, format: .number.grouping(.never)).jField().frame(width: 70)
                if tunnel.kind == .forward {
                    Text("→").foregroundStyle(Color.jInk2)
                    TextField("Remote host", text: $tunnel.remoteHost).jField()
                    Text(":").foregroundStyle(Color.jInk2)
                    TextField("Port", value: $tunnel.remotePort, format: .number.grouping(.never)).jField().frame(width: 64)
                }
            }
            Text(tunnel.kind == .forward
                ? "localhost:\(tunnel.localPort) on this Mac reaches \(tunnel.remoteHost):\(tunnel.remotePort) as seen from the server."
                : "Point a browser or app at SOCKS 127.0.0.1:\(tunnel.localPort) to reach what the server can reach.")
                .font(.system(size: 11))
                .foregroundStyle(Color.jInk2)
                .fixedSize(horizontal: false, vertical: true)
            if let error = tunnel.validationError {
                Text(error).font(.system(size: 11)).foregroundStyle(Color.jErr)
            }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).buttonStyle(.jSecondary)
                Button("Save") { onSave(tunnel) }.buttonStyle(.jPrimary).disabled(tunnel.validationError != nil)
            }
        }
        .padding(10)
        .background(Color.jBg2, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.jLine))
    }
}

struct MenuBarLabel: View {
    let active: Int

    var body: some View {
        if active > 0 {
            HStack(spacing: 3) {
                Image(nsImage: Self.activeGlyph)
                Text("\(active)").monospacedDigit()
            }
        } else {
            Image(nsImage: Self.idleGlyph)
        }
    }

    private static let idleGlyph = glyph(active: false)
    private static let activeGlyph = glyph(active: true)

    private static func glyph(active: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let line = NSBezierPath()
            line.lineWidth = 1.7
            line.lineCapStyle = .round
            line.lineJoinStyle = .round
            line.move(to: NSPoint(x: 2.4, y: 7.0))
            line.line(to: NSPoint(x: 4.6, y: 4.9))
            line.line(to: NSPoint(x: 2.4, y: 2.8))
            line.move(to: NSPoint(x: 6.7, y: 4.8))
            line.curve(to: NSPoint(x: 13.4, y: 11.9), controlPoint1: NSPoint(x: 9.9, y: 5.3), controlPoint2: NSPoint(x: 11.4, y: 10.6))
            line.stroke()
            let dot = NSRect(x: 12.8, y: 11.3, width: 4, height: 4)
            if active {
                NSBezierPath(ovalIn: dot).fill()
            } else {
                let ring = NSBezierPath(ovalIn: dot.insetBy(dx: 0.5, dy: 0.5))
                ring.lineWidth = 1.0
                ring.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let tunnels = model.tunnels.saved.sorted { model.tunnels.status($0).isActive && !model.tunnels.status($1).isActive }
        let favorites = model.connections.filter { model.favorites.contains($0.id) }.prefix(8)
        VStack(alignment: .leading, spacing: 0) {
            MenuSection(title: model.tunnels.active.isEmpty ? "Tunnels" : "Tunnels · \(model.tunnels.active.count) active") {
                if tunnels.isEmpty {
                    Text("No tunnels yet. Add one under Tunnels in a connection's details.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.jInk2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(tunnels) { TunnelRow(tunnel: $0, showConnection: true) }
            }
            if !favorites.isEmpty {
                MenuSection(title: "Favourites") {
                    ForEach(Array(favorites)) { connection in
                        Button { model.connect(connection) } label: {
                            HStack(spacing: 8) {
                                EnvDot(env: model.environment(for: connection), size: 7)
                                Text(connection.hostAlias).font(.mono(12.5))
                                Spacer()
                                Image(systemName: "arrow.up.forward").font(.system(size: 10)).foregroundStyle(Color.jInk3)
                            }
                            .padding(.vertical, 3)
                        }
                        .buttonStyle(.jRow)
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Open \(Settings.appName)") {
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Button("Quick Jump") { model.launcherVisible = true }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.jSubtle)
            .padding(12)
        }
        .frame(width: 340)
        .background(Color.jBg)
    }
}

private struct MenuSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: title)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .jHairline(.bottom)
    }
}

struct TunnelsView: View {
    @Environment(AppModel.self) private var model
    @State private var activeOnly = false

    var body: some View {
        let shown = model.tunnels.saved.filter { !activeOnly || model.tunnels.status($0).isActive }
        let groups = Dictionary(grouping: shown) { tunnel in model.connection(tunnel.connectionID).flatMap(model.client(for:))?.id ?? "" }
        let clients = model.sortedClients.filter { groups[$0.id] != nil }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    JSegmented(options: [("All", false), ("Active", true)], selection: $activeOnly)
                    Spacer()
                    if !model.tunnels.active.isEmpty {
                        Button("Stop All") { model.tunnels.active.forEach(model.tunnels.stop) }.buttonStyle(.jSecondary)
                    }
                }
                ForEach(clients) { client in
                    TunnelGroup(client: client, tunnels: groups[client.id] ?? [])
                }
                if let loose = groups[""], !loose.isEmpty {
                    TunnelGroup(client: nil, tunnels: loose)
                }
                if shown.isEmpty {
                    ContentUnavailableView(
                        activeOnly ? "No active tunnels" : "No tunnels yet",
                        systemImage: "arrow.left.arrow.right",
                        description: Text(activeOnly ? "Start one here or from the menu bar." : "Open a connection and add a port forward or SOCKS proxy under Tunnels.")
                    )
                    .padding(.top, 40)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
    }
}

private struct TunnelGroup: View {
    let client: JumpClient?
    let tunnels: [JumpTunnel]
    @Environment(AppModel.self) private var model

    var body: some View {
        let byConnection = Dictionary(grouping: tunnels, by: \.connectionID)
        let connections = model.connections.filter { byConnection[$0.id] != nil }
        VStack(alignment: .leading, spacing: 8) {
            Button { if let client { model.openClient(client.id) } } label: {
                HStack(spacing: 8) {
                    ClientBadge(client: client)
                    Text(client?.name ?? "Other connections").font(.system(size: 14, weight: .semibold))
                }
            }
            .buttonStyle(.jRow)
            ForEach(connections) { connection in
                VStack(alignment: .leading, spacing: 8) {
                    Button { model.select(connection) } label: {
                        HStack(spacing: 6) {
                            EnvDot(env: model.environment(for: connection), size: 7)
                            Text(connection.hostAlias).font(.mono(12))
                            Text(connection.resolvedRole).font(.system(size: 12)).foregroundStyle(Color.jInk2)
                        }
                    }
                    .buttonStyle(.jRow)
                    ForEach(byConnection[connection.id] ?? []) { TunnelRow(tunnel: $0) }
                        .padding(.leading, 13)
                }
                .padding(12)
                .background(model.selection == connection.id ? Color.jAcc.opacity(0.06) : Color.jBg2, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.jLine))
            }
        }
    }
}
