import JumpCore
import SwiftUI

struct InspectorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.inspector {
            case .none:
                Text("No selection")
                    .foregroundStyle(Color.jInk3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(30)
            case .editor:
                if model.editor != nil { ConnectionEditor() } else { EmptyView() }
            case .connection(let id):
                if let connection = model.connection(id) { ConnectionDetail(connection: connection) } else { EmptyView() }
            case .client(let id):
                if let client = model.client(id) { ClientDetail(client: client) } else { EmptyView() }
            case .environment(let id):
                if let env = model.environment(id) { EnvironmentEditor(env: env).id(env.id) } else { EmptyView() }
            case .tag(let id):
                if let tag = model.tag(id) { TagEditor(tag: tag).id(tag.id) } else { EmptyView() }
            case .identity(let path):
                if let identity = model.identity(path) { IdentityDetail(identity: identity) } else { EmptyView() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct InspectorSection<Content: View>: View {
    var title: String?
    var header = false
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { SectionLabel(text: title) }
            content
        }
        .padding(.horizontal, 18)
        .padding(.top, header ? 18 : 12)
        .padding(.bottom, header ? 14 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .jHairline(.bottom)
    }
}

struct ConnectionDetail: View {
    let connection: JumpConnection
    @Environment(AppModel.self) private var model

    var body: some View {
        let client = model.client(for: connection)
        let env = model.environment(for: connection)
        let identity = connection.identityFile.flatMap(model.identity)
        let jumpHostFor = model.connections.filter { $0.proxyJump == connection.hostAlias }.count
        let command = model.cliCommand(for: connection)
        ScrollView {
            VStack(spacing: 0) {
                InspectorSection(header: true) {
                    Text([client?.name ?? connection.clientName, client?.code ?? connection.shortCode].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11.5)).foregroundStyle(Color.jInk2)
                    HStack(spacing: 8) {
                        Text(connection.resolvedRole).font(.system(size: 20, weight: .bold))
                        if let env {
                            HStack(spacing: 4) { EnvDot(env: env, size: 7); Text(env.name) }
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Color.chip, in: Capsule())
                        }
                        Spacer()
                        Button { model.toggleFavorite(connection) } label: {
                            Image(systemName: model.favorites.contains(connection.id) ? "star.fill" : "star")
                                .font(.system(size: 18))
                                .foregroundStyle(model.favorites.contains(connection.id) ? Color.favorite : Color.jInk2)
                        }
                        .buttonStyle(.plain)
                        .help("Favourite")
                    }
                    HStack(spacing: 6) {
                        ConnectButton(connection: connection)
                        Button("Edit ⌘E") { model.startEdit(connection) }.buttonStyle(.j(.secondary, height: 28)).fixedSize()
                        Menu {
                            Button("Copy \(model.cliCommand(for: connection))") { model.copy(model.cliCommand(for: connection)) }
                            Button("Copy ssh command") { model.copy(connection.sshCommand) }
                            Button("Copy hostname") { model.copy(connection.hostname) }
                            Button("Copy user@host") { model.copy(connection.userAtHost) }
                            Divider()
                            Button("Duplicate…") { model.duplicate(connection) }
                            Button("Show in jump.conf") { model.sheet = .rawConfig(highlight: connection.hostAlias) }
                            Button("Reveal config in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.paths.jumpConf]) }
                            Divider()
                            Button("Delete…", role: .destructive) { model.sheet = .deleteConnection(connection.id) }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.jInk)
                                .frame(width: 30, height: 28)
                                .background(Color.jField, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.jLine2))
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                    .padding(.top, 6)
                }
                if !connection.isManaged {
                    InspectorSection {
                        Text("No `# jump:` metadata yet. Edit it to add a client, environment and tags — only the metadata line is written.")
                            .font(.system(size: 12)).foregroundStyle(Color.jInk2)
                    }
                }
                InspectorSection {
                    KeyValueGrid {
                        KeyValueRow("Host alias", connection.hostAlias, mono: true)
                        KeyValueRow("HostName", connection.hostname, mono: true)
                        KeyValueRow("User", connection.user ?? "—")
                        KeyValueRow("Port", connection.port.map(String.init) ?? "22")
                        KeyValueRow("Identity") {
                            if let path = connection.identityFile {
                                HStack(spacing: 6) {
                                    Circle().fill(identity?.exists == false ? Color.jErr : Color.jOk).frame(width: 7, height: 7)
                                    Text(path)
                                    if identity?.exists == false { Text("missing").foregroundStyle(Color.jErr) }
                                }
                            } else {
                                Text("SSH default").foregroundStyle(Color.jInk2)
                            }
                        }
                        KeyValueRow("ProxyJump") {
                            HStack(spacing: 6) {
                                if let proxy = connection.proxyJump {
                                    Button(proxy) { if let target = model.connection(proxy) { model.select(target) } }
                                        .buttonStyle(.jLink)
                                } else {
                                    Text("None").foregroundStyle(Color.jInk2)
                                }
                                if jumpHostFor > 0 { Text("Jump host for \(jumpHostFor)").font(.system(size: 11.5)).foregroundStyle(Color.jInk2) }
                            }
                        }
                        if !connection.additionalOptions.isEmpty {
                            KeyValueRow("Advanced", Array(Set(connection.additionalOptions.map(\.key))).sorted().joined(separator: ", "))
                        }
                    }
                }
                InspectorSection {
                    if !connection.displayTags.isEmpty {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Tags").foregroundStyle(Color.jInk2).frame(width: 88, alignment: .leading)
                            FlowLayout { ForEach(connection.displayTags, id: \.self) { Chip(text: $0) } }
                        }
                    }
                    if let description = connection.description, !description.isEmpty {
                        Text(description)
                    }
                }
                InspectorSection(title: "Commands") {
                    FlowLayout(spacing: 10) {
                        ForEach(model.commandTemplates) { template in
                            Button(template.name) { model.sheet = .command(connection.id, template) }
                                .buttonStyle(.jLink)
                        }
                    }
                }
                TunnelsSection(connection: connection)
                InspectorSection(title: "From the terminal") {
                    TerminalBlock(lines: [command])
                    let unique = model.resolvesUniquely(connection)
                    Text(unique ? "Resolves uniquely" : "Ambiguous — jump will ask. `jump \(connection.hostAlias)` always works.")
                        .font(.system(size: 12))
                        .foregroundStyle(unique ? Color.jOk : Color.orange)
                }
                InspectorSection {
                    KeyValueGrid {
                        KeyValueRow("Last used") {
                            HStack(spacing: 4) {
                                Text(relative(model.lastUsed(connection)))
                                Text("· \(model.historyCount(connection)) in history").foregroundStyle(Color.jInk2)
                            }
                        }
                        KeyValueRow("Config") {
                            Button("jump.conf:\(connection.line) · Show") { model.sheet = .rawConfig(highlight: connection.hostAlias) }
                                .buttonStyle(.jLink)
                        }
                    }
                }
            }
        }
    }
}

struct ConnectButton: View {
    let connection: JumpConnection
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            Button { model.connect(connection) } label: {
                Text(TerminalChoice.current == .custom ? "Connect" : "Connect in \(TerminalChoice.current.name)")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.jRow)
            Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1, height: 28)
            Menu {
                ForEach(TerminalChoice.allCases.filter { $0.isInstalled && $0 != .custom }) { choice in
                    Button("Connect in \(choice.name)") {
                        Settings.defaults.set(choice.rawValue, forKey: "terminal.app")
                        model.connect(connection)
                    }
                }
                Divider()
                Button("Copy ssh \(connection.hostAlias)") { model.copy(connection.sshCommand) }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
        }
        .foregroundStyle(.white)
        .background(Color.jAcc, in: RoundedRectangle(cornerRadius: 6))
        .fixedSize()
    }
}

struct ClientDetail: View {
    let client: JumpClient
    @Environment(AppModel.self) private var model

    var body: some View {
        let list = model.connections(of: client)
        let envCounts = model.catalog.environments.map { env in (env, list.filter { model.environment(for: $0)?.id == env.id }.count) }.filter { $0.1 > 0 }
        var tagCounts: [(String, Int)] {
            var counts: [String: Int] = [:]
            for c in list { for t in c.displayTags { counts[t, default: 0] += 1 } }
            return counts.sorted { $0.value > $1.value }
        }
        let recent = list.compactMap { c in model.lastUsed(c).map { (c, $0) } }.sorted { $0.1 > $1.1 }.prefix(3)
        let pinned = model.pinnedClients.contains(client.id)
        ScrollView {
            VStack(spacing: 0) {
                InspectorSection(header: true) {
                    HStack {
                        Text(client.kind == .client ? "Client" : "Internal project").font(.system(size: 11.5)).foregroundStyle(Color.jInk2)
                        Spacer()
                        Button { model.togglePin(client) } label: {
                            Label(pinned ? "Pinned" : "Pin", systemImage: pinned ? "star.fill" : "star")
                                .foregroundStyle(pinned ? Color.favorite : Color.jInk2)
                        }
                        .buttonStyle(.plain)
                        Button("Edit…") { model.editClient(client) }
                    }
                    Text(client.name).font(.system(size: 20, weight: .bold))
                    if let description = client.description, !description.isEmpty { Text(description).foregroundStyle(Color.jInk2) }
                }
                InspectorSection {
                    KeyValueGrid {
                        KeyValueRow("Short code", client.code, mono: true)
                        KeyValueRow("Aliases", client.aliases.isEmpty ? "—" : client.aliases.joined(separator: ", "))
                        KeyValueRow("Connections", "\(list.count)")
                    }
                }
                if !envCounts.isEmpty {
                    InspectorSection(title: "Environments in use") {
                        ForEach(envCounts, id: \.0.id) { env, count in
                            HStack(spacing: 6) {
                                EnvDot(env: env, size: 7)
                                Text(env.name)
                                Spacer()
                                Text("\(count)").foregroundStyle(Color.jInk2)
                            }
                        }
                    }
                }
                if !tagCounts.isEmpty {
                    InspectorSection(title: "Tags in use") {
                        FlowLayout(spacing: 4) { ForEach(tagCounts, id: \.0) { Chip(text: $0.0, count: $0.1) } }
                    }
                }
                if !recent.isEmpty {
                    InspectorSection(title: "Recent") {
                        ForEach(Array(recent), id: \.0.id) { connection, date in
                            Button { model.select(connection) } label: {
                                HStack {
                                    Text("\(connection.resolvedRole) · \(model.environment(for: connection)?.code ?? "")")
                                    Spacer()
                                    Text(relative(date)).foregroundStyle(Color.jInk2)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                let tunnels = model.tunnels.saved.filter { tunnel in list.contains { $0.id == tunnel.connectionID } }
                if !tunnels.isEmpty {
                    InspectorSection(title: "Tunnels") {
                        ForEach(tunnels) { TunnelRow(tunnel: $0, showConnection: true) }
                    }
                }
                InspectorSection(title: "From the terminal") {
                    TerminalBlock(lines: ["jump \(client.code) <role> <env>", "jump list \(client.code)"], copyable: false)
                }
                InspectorSection {
                    HStack {
                        Button("Add Connection…") { model.startNew(clientID: client.id) }
                        Button("Delete Client…", role: .destructive) { model.sheet = .deleteClient(client.id) }
                            .buttonStyle(.jDanger)
                    }
                }
            }
        }
    }
}

struct EnvironmentEditor: View {
    let env: JumpEnvironment
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var code = ""
    @State private var aliases = ""
    @State private var hue: Double = 250

    var body: some View {
        let users = model.catalog.connections(of: env, in: model.connections)
        let clients = Array(Set(users.compactMap { model.client(for: $0)?.name })).sorted()
        let dirty = name != env.name || code != env.code || aliases != env.aliases.joined(separator: ", ") || hue != env.hue
        let codeProblem = code.isEmpty ? "Required" : code.contains(where: \.isWhitespace) ? "No spaces" : (model.catalog.environments.contains { $0.id != env.id && $0.code.lowercased() == code.lowercased() } ? "Already used" : nil)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    Circle().fill(Color.oklch(0.66, 0.15, hue)).frame(width: 12, height: 12)
                    Text(name.isEmpty ? env.name : name).font(.system(size: 18, weight: .bold))
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow { Text("Name").foregroundStyle(Color.jInk2).gridColumnAlignment(.trailing); TextField("", text: $name).jField() }
                    GridRow { Text("Code").foregroundStyle(Color.jInk2); TextField("", text: $code).jField(mono: true) }
                    if let codeProblem { GridRow { Text(""); Text(codeProblem).font(.system(size: 11.5)).foregroundStyle(Color.jErr) } }
                    GridRow { Text("Aliases").foregroundStyle(Color.jInk2); TextField("", text: $aliases).jField() }
                    GridRow {
                        Text("Colour").foregroundStyle(Color.jInk2)
                        HStack(spacing: 8) {
                            ForEach(JumpEnvironment.palette, id: \.self) { value in
                                Circle().fill(Color.oklch(0.66, 0.15, value)).frame(width: 18, height: 18)
                                    .overlay(Circle().strokeBorder(Color.primary, lineWidth: value == hue ? 2 : 0).padding(-3))
                                    .onTapGesture { hue = value }
                            }
                        }
                    }
                }
                Text(code != env.code && !users.isEmpty
                     ? "Saving rewrites env=\(env.code) → env=\(code) in \(users.count) entr\(users.count == 1 ? "y" : "ies"). Host aliases stay as they are."
                     : "Changing the code rewrites env= in \(users.count) entr\(users.count == 1 ? "y" : "ies"). Search: `jump <client> <role> \(code)`")
                    .font(.system(size: 12))
                    .foregroundStyle(code != env.code ? .orange : Color.jInk2)
                HStack {
                    Button("Revert") { load() }.disabled(!dirty)
                    Button("Save") {
                        model.saveEnvironment(env.id, JumpEnvironment(id: env.id, name: name, code: code, aliases: JumpMetadata.splitList(aliases), hue: hue))
                    }
                    .buttonStyle(.jPrimary)
                    .disabled(!dirty || codeProblem != nil || name.isEmpty)
                    .keyboardShortcut("s")
                }
                SectionLabel(text: "Used by · \(users.count)")
                Text(clients.isEmpty ? "No connections" : clients.joined(separator: ", ")).font(.system(size: 13))
                Button("Remove Environment…", role: .destructive) { model.sheet = .removeEnvironment(env.id) }
                    .buttonStyle(.jDanger)
            }
            .padding(18)
        }
        .onAppear(perform: load)
    }

    private func load() {
        name = env.name
        code = env.code
        aliases = env.aliases.joined(separator: ", ")
        hue = env.hue
    }
}

struct TagEditor: View {
    let tag: JumpTag
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var aliases = ""
    @State private var description = ""
    @State private var mergeTarget = ""

    var body: some View {
        let users = model.catalog.connections(of: tag, in: model.connections)
        let dirty = name != tag.name || aliases != tag.aliases.joined(separator: ", ") || description != (tag.description ?? "")
        let clean = name.trimmingCharacters(in: .whitespaces).lowercased()
        let problem = clean.isEmpty ? "Required" : clean.contains(where: { $0.isWhitespace || $0 == "," }) ? "No spaces or commas" : (model.catalog.tags.contains { $0.id != tag.id && $0.name == clean } ? "Another tag has this name — merge instead" : nil)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("# \(name.isEmpty ? tag.name : name)").font(.system(size: 18, weight: .bold))
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow { Text("Name").foregroundStyle(Color.jInk2).gridColumnAlignment(.trailing); TextField("", text: $name).jField() }
                    if let problem { GridRow { Text(""); Text(problem).font(.system(size: 11.5)).foregroundStyle(Color.jErr) } }
                    GridRow { Text("Aliases").foregroundStyle(Color.jInk2); TextField("", text: $aliases).jField() }
                    GridRow { Text("Description").foregroundStyle(Color.jInk2); TextField("", text: $description).jField() }
                }
                Text("Renaming updates every connection. The old name is kept as an alias so people who type it still match. Try `jump \(clean.isEmpty ? tag.name : clean) prod`")
                    .font(.system(size: 12)).foregroundStyle(Color.jInk2)
                HStack {
                    Button("Revert") { load() }.disabled(!dirty)
                    Button(name != tag.name && !users.isEmpty ? "Save · rewrite \(users.count)" : "Save") {
                        model.saveTag(tag.id, JumpTag(id: tag.id, name: clean, aliases: JumpMetadata.splitList(aliases), description: description.isEmpty ? nil : description))
                    }
                    .buttonStyle(.jPrimary)
                    .disabled(!dirty || problem != nil)
                }
                SectionLabel(text: "Used by · \(users.count)")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(users) { connection in
                        Button { model.select(connection) } label: {
                            HStack(spacing: 6) {
                                EnvDot(env: model.environment(for: connection), size: 7)
                                Text(model.title(connection))
                                Spacer()
                                Text(connection.hostAlias).font(.mono(11)).foregroundStyle(Color.jInk2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack {
                    JPopupMenu(options: [("Merge into…", "")] + model.catalog.tags.filter { $0.id != tag.id }.map { ($0.name, $0.id) }, selection: $mergeTarget)
                    Button("Merge…") { model.mergeTag(tag.id, into: mergeTarget) }.disabled(mergeTarget.isEmpty)
                }
                Button("Remove Tag…", role: .destructive) { model.sheet = .removeTag(tag.id) }
                    .buttonStyle(.jDanger)
            }
            .padding(18)
        }
        .onAppear(perform: load)
    }

    private func load() {
        name = tag.name
        aliases = tag.aliases.joined(separator: ", ")
        description = tag.description ?? ""
    }
}

struct IdentityDetail: View {
    let identity: JumpIdentity
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(identity.name).font(.mono(18, weight: .bold))
                KeyValueGrid {
                    KeyValueRow("Private key", identity.path, mono: true)
                    KeyValueRow("Public key", identity.publicKeyPath ?? "—", mono: true)
                    KeyValueRow("Exists") {
                        Text(identity.exists ? "Yes" : "No — connections using it will fail").foregroundStyle(identity.exists ? .primary : Color.jErr)
                    }
                    KeyValueRow("Permissions") {
                        HStack(spacing: 6) {
                            Text(identity.permissions ?? "—").font(.mono(12.5))
                            if identity.permissionsTooOpen { Text("too open · run chmod 600").foregroundStyle(Color.orange) }
                        }
                    }
                    KeyValueRow("Type", identity.type)
                    KeyValueRow("Fingerprint", identity.fingerprint ?? "—", mono: true)
                }
                SectionLabel(text: "Used by · \(identity.usedBy.count)").padding(.top, 6)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(identity.usedBy) { connection in
                        Button { model.select(connection) } label: {
                            HStack(spacing: 6) {
                                EnvDot(env: model.environment(for: connection), size: 7)
                                Text(model.title(connection))
                                Spacer()
                                Text(connection.hostAlias).font(.mono(11)).foregroundStyle(Color.jInk2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(18)
        }
    }
}
