import JumpCore
import SwiftUI

struct ClientView: View {
    let clientID: String
    @Environment(AppModel.self) private var model

    var body: some View {
        if let client = model.client(clientID) {
            let connections = model.connections(of: client)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header(client)
                    if connections.isEmpty {
                        empty(client)
                    } else if model.clientLayout == .grid {
                        ClientGrid(client: client, connections: connections)
                    } else {
                        ClientList(connections: connections)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 18)
                .padding(.bottom, 28)
            }
        } else {
            ContentUnavailableView("Client not found", systemImage: "questionmark")
        }
    }

    private func header(_ client: JumpClient) -> some View {
        HStack(spacing: 14) {
            ClientBadge(client: client, large: true)
            VStack(alignment: .leading, spacing: 3) {
                Text(client.name).font(.system(size: 20, weight: .bold))
                Text(([client.kind.rawValue, "short code \(client.code)"] + (client.aliases.isEmpty ? [] : ["aliases \(client.aliases.joined(separator: ", "))"])).joined(separator: " · "))
                    .foregroundStyle(Color.jInk2)
            }
        }
    }

    private func empty(_ client: JumpClient) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "server.rack").font(.system(size: 28)).foregroundStyle(Color.jInk2)
            Text("No connections for \(client.name) yet").font(.headline)
            Text("Add the first one — Jump suggests a host alias like \(slug(client.code))-gateway-acc and writes the metadata for you.")
                .foregroundStyle(Color.jInk2)
                .multilineTextAlignment(.center)
            HStack {
                Button("Add Connection") { model.startNew(clientID: client.id) }.buttonStyle(.jPrimary)
                Button("Import from SSH config") { model.go(.importSSH) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(40)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(Color.hairline))
    }
}

struct ClientGrid: View {
    let client: JumpClient
    let connections: [JumpConnection]
    @Environment(AppModel.self) private var model
    @State private var addingRole = false
    @State private var newRole = ""

    static let preferredRoles = ["Gateway", "Bastion", "Hub", "Web", "Intranet", "API", "Backend", "Database", "Worker", "CI", "SFTP"]

    var body: some View {
        @Bindable var model = model
        let usedEnvs = Set(connections.compactMap { model.environment(for: $0)?.id })
        let envs = model.showAllEnvironments ? model.catalog.environments : model.catalog.environments.filter { usedEnvs.contains($0.id) }
        let unknownEnv = connections.contains { model.environment(for: $0) == nil }
        let roles = orderedRoles
        let columns = [GridItem(.fixed(130), alignment: .leading)] + envs.map { _ in GridItem(.flexible(minimum: 150), spacing: 10) }
        let hidden = model.catalog.environments.count - envs.count

        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                Text("")
                ForEach(envs) { env in
                    HStack(spacing: 6) {
                        EnvDot(env: env)
                        Text(env.name).fontWeight(.semibold)
                        Text(env.code).font(.mono(11)).foregroundStyle(Color.jInk2)
                    }
                    .font(.system(size: 12))
                }
                ForEach(roles, id: \.self) { role in
                    let inRole = connections.filter { $0.resolvedRole == role }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(role).fontWeight(.semibold)
                        Text("\(inRole.count) connection\(inRole.count == 1 ? "" : "s")").font(.system(size: 11)).foregroundStyle(Color.jInk2)
                    }
                    ForEach(envs) { env in
                        let cell = inRole.filter { model.environment(for: $0)?.id == env.id }
                        if cell.isEmpty {
                            EmptyCell(role: role, env: env)
                        } else {
                            VStack(spacing: 6) {
                                ForEach(cell) { ConnectionCard(connection: $0) }
                            }
                        }
                    }
                }
            }
            if unknownEnv {
                Text("Some connections use an environment that isn't registered — they appear in the list view.")
                    .font(.system(size: 12)).foregroundStyle(Color.jInk2)
            }
            HStack(spacing: 16) {
                if addingRole {
                    TextField("Role, e.g. Database", text: $newRole)
                        .jField()
                        .frame(width: 180)
                        .onSubmit {
                            let role = newRole.trimmingCharacters(in: .whitespaces)
                            addingRole = false
                            newRole = ""
                            if !role.isEmpty { model.startNew(clientID: client.id, envID: envs.first?.id, role: role) }
                        }
                } else {
                    Button("+ Connection with another role…") { addingRole = true }
                        .buttonStyle(.jLink)
                }
                if hidden > 0 || model.showAllEnvironments {
                    Button(model.showAllEnvironments ? "Hide unused environments" : "Show \(hidden) unused environment\(hidden == 1 ? "" : "s")") {
                        model.showAllEnvironments.toggle()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.jInk2)
                }
                Spacer(minLength: 8)
                Text("Click to inspect · double-click to connect · empty cell to add")
                    .foregroundStyle(Color.jInk2)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
            }
            .font(.system(size: 12))
            .padding(.top, 4)
        }
    }

    private var orderedRoles: [String] {
        let roles = Set(connections.map(\.resolvedRole))
        let preferred = Self.preferredRoles.filter(roles.contains)
        return preferred + roles.subtracting(preferred).sorted()
    }
}

struct ConnectionCard: View {
    let connection: JumpConnection
    @Environment(AppModel.self) private var model

    var body: some View {
        let selected = model.selection == connection.id && model.inspector != .none
        let editing = model.editor?.originalAlias == connection.hostAlias
        let dimmed = model.editor != nil && !editing
        VStack(alignment: .leading, spacing: 3) {
            Text(connection.hostAlias).font(.mono(12, weight: .medium)).lineLimit(1).truncationMode(.middle)
            Text(connection.userAtHost).font(.system(size: 11.5)).foregroundStyle(Color.jInk2).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 2)
            HStack(spacing: 6) {
                if model.favorites.contains(connection.id) { Image(systemName: "star.fill").foregroundStyle(Color.favorite) }
                if editing {
                    Circle().fill(Color.jAcc).frame(width: 7, height: 7)
                    Text("Editing").foregroundStyle(Color.jAcc)
                } else if let identity = connection.identityFile, model.identity(identity)?.exists == false {
                    Text("key missing").foregroundStyle(Color.jErr)
                } else {
                    Text(relative(model.lastUsed(connection))).foregroundStyle(Color.jInk2)
                }
            }
            .font(.system(size: 11))
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
        .background(selected || editing ? Color.jAcc.opacity(0.1) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected || editing ? Color.jAcc : Color.hairline, lineWidth: selected || editing ? 2 : 1))
        .opacity(dimmed ? 0.55 : 1)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.connect(connection) }
        .onTapGesture { model.select(connection) }
        .help("Double-click to connect")
        .contextMenu { ConnectionMenu(connection: connection) }
    }
}

struct ConnectionMenu: View {
    let connection: JumpConnection
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Connect in \(TerminalChoice.current.name)") { model.connect(connection) }
        Button("Copy SSH Command") { model.copy(connection.sshCommand) }
        Button("Copy \(model.cliCommand(for: connection))") { model.copy(model.cliCommand(for: connection)) }
        Button("Copy user@host") { model.copy(connection.userAtHost) }
        Divider()
        Button("Edit…") { model.startEdit(connection) }
        Button("Duplicate…") { model.duplicate(connection) }
        Button(model.favorites.contains(connection.id) ? "Remove from Favourites" : "Add to Favourites") { model.toggleFavorite(connection) }
        Button("Show in jump.conf") { model.sheet = .rawConfig(highlight: connection.hostAlias) }
        Divider()
        Button("Delete…", role: .destructive) { model.sheet = .deleteConnection(connection.id) }
    }
}

struct EmptyCell: View {
    let role: String
    let env: JumpEnvironment
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let adding = model.quickAdd.map { $0.role == role && $0.envID == env.id } ?? false
        Button {
            model.openQuickAdd(role: role, envID: env.id)
        } label: {
            Text(adding ? "New \(role) · \(env.code)" : "+ Add")
                .font(.system(size: 12, weight: adding ? .semibold : .regular))
                .foregroundStyle(adding ? Color.jAcc : Color.jInk2)
                .frame(maxWidth: .infinity, minHeight: 74)
                .background(adding ? Color.jAcc.opacity(0.1) : (hovering ? Color.primary.opacity(0.04) : Color.clear), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(style: StrokeStyle(lineWidth: adding ? 2 : 1, dash: [4])).foregroundStyle(adding ? Color.jAcc : Color.hairline))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Add \(role) for \(env.name)")
        .popover(isPresented: Binding(get: { adding }, set: { if !$0 { model.quickAdd = nil } }), arrowEdge: .bottom) {
            QuickAddPopover()
        }
    }
}

struct QuickAddPopover: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focus: Field?

    enum Field { case alias, host, user }

    var body: some View {
        if let quick = model.quickAdd {
            let draft = model.quickDraft(quick)
            let check = model.validation(for: draft)
            let client = model.client(quick.clientID)
            let env = model.environment(quick.envID)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text("New connection").fontWeight(.semibold)
                    Chip(text: client?.code ?? "")
                    Chip(text: quick.role)
                    HStack(spacing: 4) { EnvDot(env: env, size: 7); Text(env?.name ?? "") }
                        .font(.system(size: 11.5))
                }
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                    field("Host alias", text: binding(\.alias), field: .alias, mono: true, error: check.errors["alias"])
                    field("HostName", text: binding(\.host), field: .host, mono: true, error: model.quickAdd?.host.isEmpty == true ? nil : check.errors["host"], placeholder: "10.0.0.20 or host.example.com")
                    field("User", text: binding(\.user), field: .user, mono: false, error: nil)
                    GridRow {
                        Text("ProxyJump").foregroundStyle(Color.jInk2).gridColumnAlignment(.trailing)
                        Text(quick.proxy.map { "\($0) · same environment" } ?? "None").foregroundStyle(Color.jInk2).font(.system(size: 12))
                    }
                    GridRow {
                        Text("Tags").foregroundStyle(Color.jInk2)
                        Text(quick.tags.isEmpty ? "None" : quick.tags.joined(separator: ", ") + " · from the other \(quick.role) connections")
                            .foregroundStyle(Color.jInk2).font(.system(size: 12))
                    }
                }
                HStack {
                    Button("More options…") { model.quickMoreOptions() }.buttonStyle(.jLink)
                    Spacer()
                    Button("Cancel") { model.quickAdd = nil }.keyboardShortcut(.cancelAction)
                    Button("Create") { model.quickCreate() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!check.isValid)
                }
            }
            .padding(16)
            .frame(width: 380)
            .onAppear { focus = .host }
        }
    }

    private func binding(_ key: WritableKeyPath<QuickAddState, String>) -> Binding<String> {
        Binding(get: { model.quickAdd?[keyPath: key] ?? "" }, set: { model.quickAdd?[keyPath: key] = $0 })
    }

    @ViewBuilder
    private func field(_ label: String, text: Binding<String>, field: Field, mono: Bool, error: String?, placeholder: String = "") -> some View {
        GridRow {
            Text(label).foregroundStyle(Color.jInk2).gridColumnAlignment(.trailing)
            TextField(placeholder, text: text)
                .jField(mono: mono)
                .focused($focus, equals: field)
                .onSubmit { model.quickCreate() }
        }
        if let error {
            GridRow {
                Text("")
                Text(error).font(.system(size: 11.5)).foregroundStyle(Color.jErr)
            }
        }
    }
}

struct ClientList: View {
    let connections: [JumpConnection]
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 1) {
            ForEach(sorted) { connection in
                ConnectionRow(connection: connection, primary: connection.resolvedRole, secondary: nil, meta: relative(model.lastUsed(connection)))
            }
        }
    }

    private var sorted: [JumpConnection] {
        let envOrder = Dictionary(uniqueKeysWithValues: model.catalog.environments.enumerated().map { ($1.id, $0) })
        let roles = ClientGrid.preferredRoles
        return connections.sorted { a, b in
            let ra = roles.firstIndex(of: a.resolvedRole) ?? 99, rb = roles.firstIndex(of: b.resolvedRole) ?? 99
            if ra != rb { return ra < rb }
            if a.resolvedRole != b.resolvedRole { return a.resolvedRole < b.resolvedRole }
            return (envOrder[model.environment(for: a)?.id ?? ""] ?? 99) < (envOrder[model.environment(for: b)?.id ?? ""] ?? 99)
        }
    }
}

struct ConnectionRow: View {
    let connection: JumpConnection
    let primary: String
    let secondary: String?
    let meta: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let selected = model.selection == connection.id && model.inspector != .none
        let env = model.environment(for: connection)
        HStack(spacing: 12) {
            Image(systemName: "star.fill")
                .foregroundStyle(selected ? .white : Color.favorite)
                .opacity(model.favorites.contains(connection.id) ? 1 : 0)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(primary).fontWeight(secondary == nil ? .medium : .semibold).lineLimit(1)
                if let secondary { Text(secondary).font(.mono(11.5)).foregroundStyle(selected ? .white.opacity(0.85) : Color.jInk2).lineLimit(1) }
            }
            .frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                EnvDot(env: env, size: 7)
                Text(env?.name ?? connection.environmentCode ?? "—").lineLimit(1)
            }
            .frame(width: 104, alignment: .leading)
            Text(secondary == nil ? connection.hostAlias : connection.userAtHost)
                .font(.mono(12))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(minWidth: 60, maxWidth: .infinity, alignment: .leading)
            Text(meta)
                .font(.system(size: 12))
                .foregroundStyle(selected ? .white.opacity(0.85) : Color.jInk2)
                .lineLimit(2)
                .frame(minWidth: 60, maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(selected ? .white : .primary)
        .padding(.horizontal, 10)
        .padding(.vertical, secondary == nil ? 7 : 8)
        .background(selected ? Color.jAcc : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.connect(connection) }
        .onTapGesture { model.select(connection) }
        .contextMenu { ConnectionMenu(connection: connection) }
    }
}
