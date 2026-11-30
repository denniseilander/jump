import JumpCore
import SwiftUI

struct SearchResultsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let outcome = model.search(model.query)
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("\(outcome.matches.count) match\(outcome.matches.count == 1 ? "" : "es") for “\(model.query)”").fontWeight(.semibold)
                    ForEach(outcome.tokenExplanations, id: \.self) { part in
                        HStack(spacing: 4) {
                            Text("\(part.token) \(part.isExact ? "=" : "≈") \(part.value)")
                            Text(part.field).foregroundStyle(Color.jInk2)
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.chip, in: RoundedRectangle(cornerRadius: 5))
                    }
                    Spacer()
                    Button("Clear") { model.query = "" }.buttonStyle(.jLink)
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 10)

                if !outcome.matches.isEmpty {
                    SectionLabel(text: "Matches").padding(.horizontal, 10).padding(.vertical, 6)
                    ForEach(outcome.matches) { result in
                        ConnectionRow(connection: result.connection, primary: model.title(result.connection), secondary: result.connection.hostAlias, meta: result.explanation)
                    }
                }
                if !outcome.closeMatches.isEmpty {
                    SectionLabel(text: "Close matches").padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 6)
                    ForEach(outcome.closeMatches) { result in
                        ConnectionRow(connection: result.connection, primary: model.title(result.connection), secondary: result.connection.hostAlias, meta: result.explanation)
                    }
                }
                if outcome.matches.isEmpty && outcome.closeMatches.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").font(.system(size: 26)).foregroundStyle(Color.jInk2)
                        Text("Nothing matches “\(model.query)”").font(.headline)
                        Text("Every word must match a short code, client, environment, role, tag or one of their aliases.")
                            .foregroundStyle(Color.jInk2).multilineTextAlignment(.center)
                        Button("New Connection…") { model.startNew() }
                    }
                    .frame(maxWidth: 440)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 40)
                }
            }
            .padding(12)
        }
    }
}

struct ConnectionListView: View {
    let title: String
    let connections: [JumpConnection]
    let emptyText: String
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(connections) { connection in
                    ConnectionRow(connection: connection, primary: model.title(connection), secondary: connection.hostAlias, meta: relative(model.lastUsed(connection)))
                }
                if connections.isEmpty {
                    ContentUnavailableView(title, systemImage: title == "Favourites" ? "star" : "clock", description: Text(emptyText))
                        .padding(.top, 60)
                }
            }
            .padding(12)
        }
    }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Kept for \(Settings.historyRetentionDays) days on this Mac. Used for Recent and “last used”.")
                        .foregroundStyle(Color.jInk2)
                    Spacer()
                    Button("Clear History…", role: .destructive) { confirmClear = true }.buttonStyle(.jDanger)
                        .disabled(model.history.isEmpty)
                }
                .font(.system(size: 12))
                ForEach(groups, id: \.label) { group in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.jInk2).padding(.horizontal, 8).padding(.bottom, 4)
                        ForEach(Array(group.items.enumerated()), id: \.offset) { _, entry in
                            row(entry)
                        }
                    }
                }
                if model.history.isEmpty {
                    ContentUnavailableView("No history yet", systemImage: "clock", description: Text("Every connection you open from Jump, Quick Jump or the CLI is listed here."))
                        .padding(.top, 40)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .confirmationDialog("Clear all connection history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { model.clearHistory() }
        } message: {
            Text("Recent and “last used” start over. jump.conf is not touched.")
        }
    }

    private var groups: [(label: String, items: [JumpHistoryEntry])] {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE d MMM"
        var out: [(String, [JumpHistoryEntry])] = []
        for entry in model.history {
            let label: String
            if calendar.isDateInToday(entry.connectedAt) { label = "Today" }
            else if calendar.isDateInYesterday(entry.connectedAt) { label = "Yesterday" }
            else { label = formatter.string(from: entry.connectedAt) }
            if out.last?.0 == label { out[out.count - 1].1.append(entry) } else { out.append((label, [entry])) }
        }
        return out
    }

    private func row(_ entry: JumpHistoryEntry) -> some View {
        let connection = model.connection(entry.connectionID) ?? model.connection(entry.hostAlias)
        let env = connection.flatMap(model.environment(for:))
        return HStack(spacing: 10) {
            Text(entry.connectedAt, format: .dateTime.hour().minute())
                .monospacedDigit()
                .foregroundStyle(Color.jInk2)
                .frame(width: 52, alignment: .leading)
            EnvDot(env: env, size: 7)
            if let connection {
                Text([model.title(connection).replacingOccurrences(of: " · ", with: " / "), env?.name].compactMap { $0 }.joined(separator: " / "))
                Text(connection.hostAlias).font(.mono(11.5)).foregroundStyle(Color.jInk2)
            } else {
                Text(entry.hostAlias).font(.mono(12))
                Text("no longer in jump.conf").foregroundStyle(Color.jInk2)
            }
            Text(entry.source.rawValue).font(.system(size: 11)).foregroundStyle(Color.jInk3)
            Spacer()
            if let connection { Button("Connect") { model.connect(connection) } }
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .contentShape(Rectangle())
        .onTapGesture { if let connection { model.select(connection) } }
    }
}

struct ClientsTableView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = ""
    @State private var kind: JumpClient.Kind?
    @AppStorage("clients.sort", store: Settings.defaults) private var sort = "recent"

    var body: some View {
        let rows = clients
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Color.jInk3)
                        TextField("Filter by name, code or alias", text: $filter).textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: 260, height: 28)
                    .background(Color.jField, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.jLine2))
                    JSegmented(options: [("All", JumpClient.Kind?.none), ("Clients", .some(.client)), ("Internal projects", .some(.project))], selection: $kind)
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        Text("Sort by").font(.system(size: 12)).foregroundStyle(Color.jInk2)
                        JPopupMenu(options: [("Recently used", "recent"), ("Name", "name"), ("Connections", "count")], selection: $sort)
                            .frame(width: 140)
                    }
                }
                VStack(spacing: 1) {
                    ClientColumnsRow(header: true, cells: [
                        AnyView(Text("")), AnyView(Text("Code")), AnyView(Text("Name")), AnyView(Text("Type")),
                        AnyView(Text("Connections")), AnyView(Text("Environments")), AnyView(Text("Last used")),
                    ])
                    ForEach(rows) { client in
                        Button { model.openClient(client.id) } label: {
                            ClientColumnsRow(header: false, cells: [
                                AnyView(Button { model.togglePin(client) } label: {
                                    Image(systemName: model.pinnedClients.contains(client.id) ? "star.fill" : "star")
                                        .font(.system(size: 13))
                                        .foregroundStyle(model.pinnedClients.contains(client.id) ? Color.favorite : Color.jInk3)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.jRow)
                                .help("Pin to sidebar")),
                                AnyView(ClientBadge(client: client)),
                                AnyView(Text(client.name).fontWeight(.medium).lineLimit(1)),
                                AnyView(Text(client.kind.rawValue).foregroundStyle(Color.jInk2).lineLimit(1)),
                                AnyView(Text("\(model.connections(of: client).count)").monospacedDigit()),
                                AnyView(ViewThatFits(in: .horizontal) {
                                    HStack(spacing: 8) {
                                        ForEach(envs(of: client)) { env in
                                            HStack(spacing: 4) { EnvDot(env: env, size: 7); Text(env.code) }.fixedSize()
                                        }
                                    }
                                    HStack(spacing: 4) {
                                        ForEach(envs(of: client)) { env in EnvDot(env: env, size: 7) }
                                    }
                                    .help(envs(of: client).map(\.code).joined(separator: " · "))
                                }
                                .font(.system(size: 12))),
                                AnyView(Text(relative(model.lastUsed(client))).font(.system(size: 12)).foregroundStyle(Color.jInk2)),
                            ])
                        }
                        .buttonStyle(.jRow)
                        .contextMenu {
                            Button("Open") { model.openClient(client.id) }
                            Button("Edit…") { model.editClient(client) }
                            Button(model.pinnedClients.contains(client.id) ? "Unpin" : "Pin to Sidebar") { model.togglePin(client) }
                        }
                    }
                }
                if rows.isEmpty {
                    Text(model.catalog.clients.isEmpty ? "No clients yet." : "No client or project matches “\(filter)”.")
                        .foregroundStyle(Color.jInk2)
                        .frame(maxWidth: .infinity)
                        .padding(30)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 28)
        }
    }

    private func envs(of client: JumpClient) -> [JumpEnvironment] {
        let list = model.connections(of: client)
        return model.catalog.environments.filter { env in list.contains { model.environment(for: $0)?.id == env.id } }
    }

    private var clients: [JumpClient] {
        let needle = filter.lowercased()
        let filtered = model.catalog.clients.filter { client in
            (kind == nil || client.kind == kind)
                && (needle.isEmpty || client.name.lowercased().contains(needle) || client.code.lowercased().contains(needle) || client.aliases.contains { $0.lowercased().contains(needle) })
        }
        switch sort {
        case "name": return filtered.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        case "count": return filtered.sorted { model.connections(of: $0).count > model.connections(of: $1).count }
        default:
            let pinned = model.pinnedClients
            return filtered.sorted { a, b in
                let pa = pinned.contains(a.id), pb = pinned.contains(b.id)
                if pa != pb { return pa }
                return (model.lastUsed(a) ?? .distantPast) > (model.lastUsed(b) ?? .distantPast)
            }
        }
    }
}


struct ClientColumnsRow: View {
    let header: Bool
    let cells: [AnyView]
    @State private var hovering = false

    private static let widths: [(fixed: CGFloat?, flex: CGFloat)] = [(24, 0), (48, 0), (nil, 1.6), (nil, 1), (90, 0), (nil, 1.4), (110, 0)]

    var body: some View {
        GeometryReader { geometry in
            let fixed = Self.widths.compactMap(\.fixed).reduce(0, +) + CGFloat(Self.widths.count - 1) * 10
            let flexTotal = Self.widths.map(\.flex).reduce(0, +)
            let unit = max(0, geometry.size.width - fixed) / flexTotal
            HStack(spacing: 10) {
                ForEach(cells.indices, id: \.self) { index in
                    cells[index].frame(width: Self.widths[index].fixed ?? Self.widths[index].flex * unit, alignment: .leading)
                }
            }
            .frame(maxHeight: .infinity)
        }
        .font(.system(size: header ? 11.5 : 13))
        .foregroundStyle(header ? Color.jInk2 : Color.jInk)
        .padding(.horizontal, 10)
        .frame(height: header ? 24 : 36)
        .background(hovering && !header ? Color.jHov : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
