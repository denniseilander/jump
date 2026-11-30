import JumpCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Color.clear.frame(height: 52).contentShape(Rectangle()).gesture(WindowDragGesture())
                .overlay(alignment: .trailing) {
                    if Settings.isDevBuild {
                        Text("DEV")
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(0.6)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange, in: RoundedRectangle(cornerRadius: 4))
                            .padding(.trailing, 14)
                            .help("Jump Dev — its own settings, URL scheme and shortcut")
                            .allowsHitTesting(false)
                    }
                }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Color.jInk3)
                TextField("Search · acme web prod", text: $model.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onKeyPress(.escape) { model.query = ""; return .handled }
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.jInk3) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(Color.jHov, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(searchFocused ? Color.jAcc : Color.jLine))
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
            .background {
                Button("") { searchFocused = true }.keyboardShortcut("f").opacity(0)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(spacing: 1) {
                        navRow("Favourites", "star.fill", .favorite, .favorites, count: model.favoriteConnections.count)
                        navRow("Recent", "clock", .jAcc, .recent, count: model.recentConnections.count)
                        navRow("History", "list.bullet", .jAcc, .history, count: model.history.count)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Clients & Projects")
                            Spacer()
                            Button { model.newClient() } label: { Image(systemName: "plus").font(.system(size: 11, weight: .medium)) }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.jInk2)
                                .help("New client or project")
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.jInk3)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)
                        let pinned = model.pinnedClients.compactMap(model.client)
                        if !pinned.isEmpty {
                            caption("Pinned", top: 2)
                            ForEach(pinned) { clientRow($0) }
                        }
                        if !model.recentClients.isEmpty {
                            caption("Recently used", top: 6)
                            ForEach(model.recentClients) { clientRow($0) }
                        }
                        if model.catalog.clients.isEmpty {
                            Button { model.newClient() } label: {
                                (Text("No clients yet · ").foregroundColor(.jInk3) + Text("New…").foregroundColor(.jAcc))
                                    .font(.system(size: 12))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                            }
                            .buttonStyle(.jRow)
                        } else {
                            navRow("All Clients & Projects", "square.grid.2x2.fill", .jAcc, .clients, count: model.catalog.clients.count)
                                .padding(.top, 2)
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Library")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.jInk3)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 4)
                        navRow("Environments", "square.split.2x1", .jAcc, .environments, count: model.catalog.environments.count)
                        navRow("Tags", "number", .jAcc, .tags, count: model.catalog.tags.count)
                        navRow(
                            "Identities", "key", .jErr, .identities,
                            count: model.missingIdentityCount > 0 ? "\(model.missingIdentityCount) missing" : "\(model.identities.count)",
                            countColor: model.missingIdentityCount > 0 ? .jErr : .jInk3
                        )
                        navRow(
                            "Tunnels", "arrow.left.arrow.right", .jOk, .tunnels,
                            count: model.tunnels.active.isEmpty ? "\(model.tunnels.saved.count)" : "\(model.tunnels.active.count) active",
                            countColor: model.tunnels.active.isEmpty ? .jInk3 : .jOk
                        )
                        navRow("Import SSH config", "square.and.arrow.down", .jAcc, .importSSH, count: nil)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
            .scrollIndicators(.never)
            SidebarFooter()
        }
    }

    private func caption(_ text: String, top: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 10.5))
            .foregroundStyle(Color.jInk3)
            .padding(.horizontal, 8)
            .padding(.top, top)
    }

    private func isCurrent(_ route: Route) -> Bool { model.query.isEmpty && model.route == route }

    private func navRow(_ title: String, _ icon: String, _ tint: Color, _ route: Route, count: Int?) -> some View {
        navRow(title, icon, tint, route, count: count.map(String.init), countColor: .jInk3)
    }

    private func navRow(_ title: String, _ icon: String, _ tint: Color, _ route: Route, count: String?, countColor: Color) -> some View {
        Button { model.go(route) } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 12)).foregroundStyle(tint).frame(width: 16)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                if let count { Text(count).font(.system(size: 12)).foregroundStyle(countColor) }
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(isCurrent(route) ? Color.jSel : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.jRow)
    }

    private func clientRow(_ client: JumpClient) -> some View {
        let selected = isCurrent(.client(client.id))
        let connections = model.connections(of: client)
        let envs = model.catalog.environments.filter { env in connections.contains { model.environment(for: $0)?.id == env.id } }
        let detail = ([String(connections.count)] + (client.kind == .project ? ["project"] : []) + [envs.map(\.code).joined(separator: " ")]).joined(separator: " · ")
        return Button { model.openClient(client.id) } label: {
            HStack(spacing: 10) {
                ClientBadge(client: client, selected: selected)
                VStack(alignment: .leading, spacing: 0) {
                    Text(client.name).fontWeight(.medium).lineLimit(1)
                    Text(detail).font(.system(size: 11)).foregroundStyle(Color.jInk2).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(selected ? Color.jSel : Color.clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.jRow)
        .contextMenu {
            Button(model.pinnedClients.contains(client.id) ? "Unpin" : "Pin to Sidebar") { model.togglePin(client) }
            Button("Add Connection…") { model.startNew(clientID: client.id) }
            Button("Edit Client…") { model.editClient(client) }
        }
    }
}

struct SidebarFooter: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 6) {
            Button {
                Settings.defaults.set("cli", forKey: "settings.tab")
                openSettings()
            } label: {
                HStack(spacing: 7) {
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Text(statusText).font(.system(size: 11.5)).foregroundStyle(model.cli.state == .missing ? Color.jErr : Color.jInk2).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.jRow)
            Button {
                Settings.defaults.set("general", forKey: "settings.tab")
                openSettings()
            } label: {
                Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(Color.jInk2).frame(width: 26, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.jRow)
            .help("Settings ⌘,")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .jHairline(.top)
    }

    private var statusColor: Color {
        switch model.cli.state {
        case .working: model.configExists ? Color(red: 0.157, green: 0.784, blue: 0.251) : .orange
        case .differentVersion, .legacy: .orange
        case .missing: .jErr
        }
    }

    private var statusText: String {
        let file = model.configExists ? "jump.conf synced" : "jump.conf missing"
        switch model.cli.state {
        case .working: return "CLI \(model.cli.version ?? "") · \(file)"
        case .differentVersion: return "CLI \(model.cli.version ?? "") ≠ app · \(file)"
        case .legacy: return "Legacy jump CLI · \(file)"
        case .missing: return "CLI not installed · Set up"
        }
    }
}
