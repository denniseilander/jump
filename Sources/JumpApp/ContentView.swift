import JumpCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        GeometryReader { geometry in
            let floating = geometry.size.width < 1180
            HStack(spacing: 0) {
                SidebarView()
                    .frame(width: 240)
                    .background(Color.jSide)
                    .jHairline(.trailing)
                VStack(spacing: 0) {
                    ContentHeader(title: title, subtitle: subtitle)
                    Banners()
                    MainView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(minWidth: 0, maxWidth: .infinity)
                .background(Color.jBg)
                .clipped()
                if model.showInspector && !floating {
                    inspector
                }
            }
            .overlay(alignment: .topTrailing) {
                if model.showInspector && floating {
                    inspector
                        .padding(.top, 52)
                        .shadow(color: .black.opacity(0.14), radius: 20, x: -8)
                }
            }
        }
        .foregroundStyle(Color.jInk)
        .font(.system(size: 13))
        .buttonStyle(.jSecondary)
        .focusEffectDisabled()
        .ignoresSafeArea()
        .overlay(alignment: .bottom) { ToastView() }
        .sheet(item: $model.sheet) { sheet in
            SheetView(sheet: sheet)
        }
        .onChange(of: model.query) { _, value in
            if !value.isEmpty { model.quickAdd = nil }
        }
        .onOpenURL { model.handle($0) }
    }

    private var inspector: some View {
        InspectorView()
            .frame(width: 360)
            .frame(maxHeight: .infinity)
            .background(Color.jBg2)
            .jHairline(.leading)
    }

    private var title: String {
        if !model.query.isEmpty { return Settings.appName }
        switch model.route {
        case .welcome: return "Welcome"
        case .favorites: return "Favourites"
        case .recent: return "Recent"
        case .history: return "History"
        case .clients: return "Clients & Projects"
        case .environments: return "Environments"
        case .tags: return "Tags"
        case .identities: return "Identities"
        case .tunnels: return "Tunnels"
        case .importSSH: return "Import from SSH config"
        case .client(let id): return model.client(id)?.name ?? "Client"
        }
    }

    private var subtitle: String {
        if !model.query.isEmpty { return "" }
        switch model.route {
        case .favorites: return "\(model.favoriteConnections.count) connections"
        case .recent: return "Most recent first"
        case .history: return "Local only · never sent anywhere"
        case .clients: return "\(model.catalog.clients.count) total · pin the ones you use daily"
        case .environments: return "Shared by all clients · order sets matrix columns"
        case .tags: return "Names and aliases are matched by jump search"
        case .identities: return "Keys found in ~/.ssh · contents are never read"
        case .tunnels: return "Stored on this Mac only · bound to 127.0.0.1"
        case .importSSH: return "Nothing is written until you confirm"
        case .client(let id):
            guard let client = model.client(id) else { return "" }
            let n = model.connections(of: client).count
            return "\(client.kind.rawValue) · \(client.code) · \(n) connection\(n == 1 ? "" : "s")"
        case .welcome: return ""
        }
    }
}

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.query.trimmingCharacters(in: .whitespaces).isEmpty {
            SearchResultsView()
        } else {
            switch model.route {
            case .welcome: WelcomeView()
            case .client(let id): ClientView(clientID: id)
            case .favorites: ConnectionListView(title: "Favourites", connections: model.favoriteConnections, emptyText: "Star a connection to keep it here.")
            case .recent: ConnectionListView(title: "Recent", connections: model.recentConnections, emptyText: "Connections you open show up here.")
            case .history: HistoryView()
            case .clients: ClientsTableView()
            case .environments: EnvironmentsView()
            case .tags: TagsView()
            case .identities: IdentitiesView()
            case .tunnels: TunnelsView()
            case .importSSH: ImportView()
            }
        }
    }
}

struct ContentHeader: View {
    let title: String
    let subtitle: String
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(Color.jInk2).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                if model.query.isEmpty { actions }
                Button { model.launcherVisible = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11))
                        Text("Quick Jump")
                        Text(HotKey.current.display.replacingOccurrences(of: " ", with: "")).font(.system(size: 11)).foregroundStyle(Color.jInk3)
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Color.jInk2)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Color.jHov, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.jLine))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Quick Jump")
                Button { model.showInspector.toggle() } label: {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.jInk2)
                        .frame(width: 30, height: 26)
                        .background(model.showInspector ? Color.jSel : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Toggle inspector")
            }
            .fixedSize()
        }
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .frame(height: 52)
        .background(Color.jBg.gesture(WindowDragGesture()))
        .jHairline(.bottom)
    }

    @ViewBuilder
    private var actions: some View {
        @Bindable var model = model
        switch model.route {
        case .client:
            JSegmented(options: [("Grid", ClientLayout.grid), ("List", ClientLayout.list)], selection: $model.clientLayout)
            Button("+ Connection") { model.startNew(clientID: model.route.clientID) }.buttonStyle(.jPrimary)
        case .clients:
            Button("+ Client / Project") { model.newClient() }.buttonStyle(.jPrimary)
        case .environments:
            Button("+ Environment") { model.addEnvironment() }.buttonStyle(.jPrimary)
        case .tags:
            Button("+ Tag") { model.addTag() }.buttonStyle(.jPrimary)
        case .identities:
            Button("Rescan ~/.ssh") { model.rescanIdentities() }.buttonStyle(.jSecondary)
        default:
            EmptyView()
        }
    }
}

struct Banners: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            if model.externalChange {
                banner(
                    icon: "exclamationmark.triangle.fill",
                    text: "jump.conf changed outside Jump while you have unsaved changes.",
                    buttons: [("Review Changes", { model.sheet = .externalChanges }), ("Reload from Disk", { model.reloadFromDisk() })]
                )
            }
            if !model.configExists && model.route != .welcome {
                banner(
                    icon: "questionmark.folder.fill",
                    text: "\(model.store.paths.abbreviate(model.store.paths.jumpConf)) is missing. OpenSSH and the CLI see no Jump connections.",
                    buttons: [("Create Empty File", { model.createConfigFile() }), ("Import SSH Config", { model.go(.importSSH) })]
                )
            } else if !model.includeOK && model.configExists {
                banner(
                    icon: "link.badge.plus",
                    text: "Jump config is not included by OpenSSH — `ssh <alias>` won't find these hosts.",
                    buttons: [("Add Include", { model.addInclude() }), ("Show Instructions", { model.sheet = .rawConfig(highlight: "include") })]
                )
            }
        }
    }

    private func banner(icon: String, text: String, buttons: [(String, () -> Void)]) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Color.jWarnInk)
            Text(.init(text)).font(.system(size: 12.5)).foregroundStyle(Color.jWarnInk)
            Spacer()
            ForEach(buttons.indices, id: \.self) { index in
                Button(buttons[index].0, action: buttons[index].1).buttonStyle(index == 0 ? .jPrimary : .jSecondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color.jWarnBg)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.jWarnLine).frame(height: 1) }
    }
}

struct ToastView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let toast = model.toast {
            HStack(spacing: 8) {
                Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(toast.isError ? .red : .green)
                Text(toast.text).font(.system(size: 12.5))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .foregroundStyle(Color.jInk)
            .background(Color.jPop, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.jLine))
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .padding(.bottom, 22)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
        }
    }
}
