import AppKit
import JumpCore
import Observation
import SwiftUI

enum Route: Hashable {
    case welcome, favorites, recent, history, clients, environments, tags, identities, tunnels, importSSH
    case client(String)
}

enum InspectorContent: Hashable {
    case none, editor
    case connection(String), client(String), environment(String), tag(String), identity(String)
}

struct Toast: Equatable, Identifiable {
    let id = UUID()
    let text: String
    var isError = false
}

struct EditorState: Equatable {
    var draft: JumpConnection
    var originalAlias: String?
    var clientID: String?
    var envID: String?
    var displayTags: [String]
    var aliasTouched: Bool
    var descriptionTouched: Bool
    var updateReferences = true
    var favorite = false
    var showAdvanced = false
    var tagInput = ""

    var isNew: Bool { originalAlias == nil }

    static let placeholder = EditorState(
        draft: JumpConnection(hostAlias: "", hostname: ""), originalAlias: nil, clientID: nil, envID: nil,
        displayTags: [], aliasTouched: false, descriptionTouched: false
    )
}

struct ClientDraft: Equatable, Identifiable {
    var id: String?
    var name = ""
    var code = ""
    var codeTouched = false
    var kind = JumpClient.Kind.client
    var aliases = ""
    var description = ""
    var originalCode: String?
    var keepOldCodeAsAlias = true
    var assignToEditor = false
    var iconData: Data?
    var iconRemoved = false

    var isNew: Bool { id == nil }
    var sheetID: String { id ?? "new" }
}

enum Sheet: Identifiable {
    case clientEditor(ClientDraft)
    case deleteConnection(String)
    case deleteClient(String)
    case removeEnvironment(String)
    case removeTag(String)
    case externalChanges
    case rawConfig(highlight: String?)
    case connectError(String)
    case unreachable(String, String)
    case command(String, CommandTemplate)

    var id: String {
        switch self {
        case .clientEditor(let draft): "client-\(draft.sheetID)"
        case .deleteConnection(let id): "delete-\(id)"
        case .deleteClient(let id): "delete-client-\(id)"
        case .removeEnvironment(let id): "remove-env-\(id)"
        case .removeTag(let id): "remove-tag-\(id)"
        case .externalChanges: "external"
        case .rawConfig: "raw"
        case .connectError(let id): "connect-\(id)"
        case .unreachable(let id, _): "unreachable-\(id)"
        case .command(let id, let template): "command-\(id)-\(template.name)"
        }
    }
}

enum ClientLayout: String { case grid, list }

@Observable
@MainActor
final class AppModel {
    let store: JumpStore
    let tunnels: TunnelManager
    private(set) var connections: [JumpConnection] = []
    private(set) var catalog = Catalog()
    private(set) var history: [JumpHistoryEntry] = []
    private(set) var favorites: Set<String> = []
    private(set) var pinnedClients: [String] = []
    private(set) var identities: [JumpIdentity] = []
    private(set) var configExists = true
    private(set) var includeOK = true
    private(set) var cli = CLIStatus.detect()

    var route: Route = .favorites {
        didSet { Settings.defaults.set(route.storageKey, forKey: "ui.route") }
    }
    var query = ""
    var selection: String? {
        didSet { Settings.defaults.set(selection, forKey: "ui.selection") }
    }
    var inspector: InspectorContent = .none
    var showInspector = true
    var editor: EditorState?
    var editorTest: (entry: [String], result: SSHTestResult?)?
    var sheet: Sheet?
    var toast: Toast?
    var externalChange = false
    var launcherVisible = false
    var clientLayout: ClientLayout {
        didSet { Settings.defaults.set(clientLayout.rawValue, forKey: "ui.clientLayout") }
    }
    var showAllEnvironments = false
    var quickAdd: QuickAddState?
    private(set) var iconVersion = 0

    private var watcher: FileWatcher?
    private var toastTask: Task<Void, Never>?

    init(store: JumpStore = JumpStore()) {
        self.store = store
        tunnels = TunnelManager(store: store)
        clientLayout = ClientLayout(rawValue: Settings.defaults.string(forKey: "ui.clientLayout") ?? "") ?? .grid
        applyWriterSettings()
        reload()
        if connections.isEmpty && !configExists {
            route = .welcome
        } else if let saved = Route(storageKey: Settings.defaults.string(forKey: "ui.route") ?? ""), saved != .welcome, saved.clientID.map({ client($0) != nil }) ?? true {
            let savedSelection = Settings.defaults.string(forKey: "ui.selection")
            go(saved)
            if let savedSelection, let connection = connection(savedSelection) { select(connection) }
        } else if let first = pinnedClients.first ?? sortedClients.first?.id {
            openClient(first)
        }
        tunnels.alias = { [weak self] id in self?.connection(id)?.hostAlias }
        startWatching()
    }

    func applyWriterSettings() {
        let d = Settings.defaults
        store.writeShortCodes = d.object(forKey: "ssh.writeShortCodes") == nil || d.bool(forKey: "ssh.writeShortCodes")
        store.backupsEnabled = d.object(forKey: "backup.enabled") == nil || d.bool(forKey: "backup.enabled")
        let keep = d.integer(forKey: "backup.keep")
        store.backupLimit = keep > 0 ? keep : 10
    }

    func reload() {
        do {
            try store.load()
        } catch {
            show("Could not read jump.conf: \(error.localizedDescription)", error: true)
        }
        sync()
    }

    private func sync() {
        connections = store.connections
        catalog = store.catalog
        history = store.history
        favorites = store.favorites
        pinnedClients = store.local.pinnedClients
        tunnels.refresh()
        configExists = store.revision.exists
        includeOK = SSHInclude.isIncluded(paths: store.paths)
        identities = IdentityScanner.scan(connections: connections, paths: store.paths, extra: IdentityScanner.keysOnDisk(paths: store.paths))
        if let selection, connection(selection) == nil { self.selection = nil }
    }


    func connection(_ id: String) -> JumpConnection? {
        connections.first { $0.id == id } ?? connections.first { $0.hostAlias == id }
    }

    func client(_ id: String?) -> JumpClient? { catalog.clients.first { $0.id == id } }
    func client(for connection: JumpConnection) -> JumpClient? { catalog.client(for: connection) }
    func environment(for connection: JumpConnection) -> JumpEnvironment? { catalog.environment(code: connection.environmentCode) }
    func environment(_ id: String?) -> JumpEnvironment? { catalog.environments.first { $0.id == id } }
    func tag(_ id: String?) -> JumpTag? { catalog.tags.first { $0.id == id } }
    func identity(_ path: String?) -> JumpIdentity? { identities.first { $0.path == path } }
    func connections(of client: JumpClient) -> [JumpConnection] { catalog.connections(of: client, in: connections) }

    var lastUsed: [String: Date] { store.lastUsed }

    func lastUsed(_ connection: JumpConnection) -> Date? { lastUsed[connection.id] }

    func lastUsed(_ client: JumpClient) -> Date? {
        connections(of: client).compactMap { lastUsed[$0.id] }.max()
    }

    func historyCount(_ connection: JumpConnection) -> Int {
        store.connectCount(connection.id)
    }

    var sortedClients: [JumpClient] {
        catalog.clients.sorted { (lastUsed($0) ?? .distantPast) > (lastUsed($1) ?? .distantPast) }
    }

    var recentClients: [JumpClient] {
        Array(sortedClients.filter { !pinnedClients.contains($0.id) && lastUsed($0) != nil }.prefix(3))
    }

    var favoriteConnections: [JumpConnection] { connections.filter { favorites.contains($0.id) } }

    var recentConnections: [JumpConnection] {
        var seen = Set<String>()
        return history.compactMap { entry in
            guard seen.insert(entry.connectionID).inserted else { return nil }
            return connection(entry.connectionID)
        }
    }

    var missingIdentityCount: Int { identities.filter { !$0.exists && !$0.usedBy.isEmpty }.count }

    func title(_ connection: JumpConnection) -> String {
        [client(for: connection)?.name ?? connection.clientName, connection.resolvedRole].compactMap { $0 }.joined(separator: " · ")
    }

    func cliCommand(for connection: JumpConnection) -> String {
        let code = client(for: connection)?.code ?? connection.shortCode
        let env = environment(for: connection)?.code ?? connection.environmentCode
        return ["jump", code, slug(connection.resolvedRole), env].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    func resolvesUniquely(_ connection: JumpConnection) -> Bool {
        let query = String(cliCommand(for: connection).dropFirst(5))
        if case .unique(let found) = store.resolve(query) { return found.id == connection.id }
        return false
    }

    func search(_ text: String) -> SearchOutcome {
        store.searchEngine.search(text, in: connections, favorites: favorites, lastUsed: lastUsed)
    }


    func go(_ route: Route) {
        self.route = route
        query = ""
        quickAdd = nil
        if editor != nil { editor = nil }
        switch route {
        case .environments: inspector = catalog.environments.first.map { .environment($0.id) } ?? .none
        case .tags: inspector = catalog.tags.first.map { .tag($0.id) } ?? .none
        case .identities: inspector = identities.first.map { .identity($0.path) } ?? .none
        case .importSSH, .welcome: inspector = .none
        case .client(let id): inspector = .client(id); selection = nil
        default: inspector = selection.map { .connection($0) } ?? .none
        }
    }

    func openClient(_ id: String) {
        go(.client(id))
    }

    func select(_ connection: JumpConnection) {
        selection = connection.id
        inspector = .connection(connection.id)
        editor = nil
        quickAdd = nil
        showInspector = true
    }

    func reveal(_ connection: JumpConnection) {
        launcherVisible = false
        if let client = client(for: connection) {
            route = .client(client.id)
        }
        query = ""
        select(connection)
        NSApp.activate()
    }


    func show(_ text: String, error: Bool = false) {
        toast = Toast(text: text, isError: error)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.8))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func copy(_ text: String, label: String? = nil) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        show("Copied \(label ?? text)")
    }

    func connect(_ connection: JumpConnection, source: ConnectionSource = .app, force: Bool = false) {
        if !force, let path = connection.identityFile, let identity = identity(path), !identity.exists {
            launcherVisible = false
            sheet = .connectError(connection.id)
            NSApp.activate()
            return
        }
        let terminal = TerminalChoice.current
        let seconds = force ? 0 : Reachability.precheckSeconds
        launcherVisible = false
        sheet = nil
        if seconds > 0 { show("Checking \(connection.hostAlias)…") }
        Task {
            if seconds > 0 {
                let known = connections
                let result = await Task.detached { Reachability.check(connection, timeout: seconds, known: known) }.value
                if let error = result.error {
                    toast = nil
                    sheet = .unreachable(connection.id, "\(result.route) — \(error)")
                    NSApp.activate()
                    return
                }
            }
            do {
                try await terminal.adapter.openSSH(hostAlias: connection.hostAlias)
                store.recordConnect(connection, source: source)
                history = store.history
                show("Opening ssh \(connection.hostAlias) in \(terminal.name)…")
            } catch {
                show("Could not open \(terminal.name): \(error.localizedDescription)", error: true)
            }
        }
    }

    var commandTemplates: [CommandTemplate] {
        CommandTemplate.builtIn + CommandTemplate.custom(Settings.defaults.string(forKey: "commands.custom") ?? "")
    }

    func commandValues(_ connection: JumpConnection) -> [String: String] {
        (Settings.defaults.dictionary(forKey: "commands.values") as? [String: [String: String]])?[connection.id] ?? [:]
    }

    func runCommand(_ command: String, for connection: JumpConnection, values: [String: String], inTerminal: Bool) {
        var all = Settings.defaults.dictionary(forKey: "commands.values") as? [String: [String: String]] ?? [:]
        all[connection.id, default: [:]].merge(values.filter { !$0.value.isEmpty }) { $1 }
        Settings.defaults.set(all, forKey: "commands.values")
        sheet = nil
        guard inTerminal else { return copy(command) }
        let terminal = TerminalChoice.current
        Task {
            do {
                try await terminal.adapter.runShell(command)
                show("Running in \(terminal.name)…")
            } catch {
                copy(command, label: "the command")
                show("\(error.localizedDescription) Copied it instead.", error: true)
            }
        }
    }

    func toggleFavorite(_ connection: JumpConnection) {
        store.setFavorite(connection.id, !favorites.contains(connection.id))
        favorites = store.favorites
    }

    func togglePin(_ client: JumpClient) {
        store.setPinned(client.id, !pinnedClients.contains(client.id))
        pinnedClients = store.local.pinnedClients
    }

    func clearHistory() {
        store.clearHistory()
        history = []
        show("History cleared")
    }

    private func perform(_ success: String?, _ action: () throws -> Void) -> Bool {
        do {
            try action()
            sync()
            if let success { show(success) }
            return true
        } catch StoreError.externallyModified {
            externalChange = true
            sheet = .externalChanges
            return false
        } catch {
            show(error.localizedDescription, error: true)
            return false
        }
    }


    func blankDraft(clientID: String?, envID: String? = nil, role: String = "") -> EditorState {
        let client = client(clientID) ?? client(route.clientID) ?? sortedClients.first
        let siblings = client.map(connections(of:)) ?? []
        let user = Dictionary(grouping: siblings.compactMap(\.user), by: { $0 }).max { $0.value.count < $1.value.count }?.key
        let env = environment(envID) ?? catalog.environment(code: "acc") ?? catalog.environments.first
        var state = EditorState(
            draft: JumpConnection(hostAlias: "", hostname: "", user: user, port: 22, identityFile: Settings.defaultIdentity, role: role),
            originalAlias: nil, clientID: client?.id, envID: env?.id, displayTags: [], aliasTouched: false, descriptionTouched: false
        )
        derive(&state)
        return state
    }

    func startNew(clientID: String? = nil, envID: String? = nil, role: String = "") {
        editor = blankDraft(clientID: clientID, envID: envID, role: role)
        inspector = .editor
        quickAdd = nil
        showInspector = true
    }

    func startEdit(_ connection: JumpConnection) {
        editor = EditorState(
            draft: connection, originalAlias: connection.hostAlias, clientID: client(for: connection)?.id,
            envID: environment(for: connection)?.id, displayTags: connection.displayTags,
            aliasTouched: true, descriptionTouched: true, favorite: favorites.contains(connection.id)
        )
        if connection.role == nil { editor?.draft.role = connection.resolvedRole }
        selection = connection.id
        inspector = .editor
        showInspector = true
        launcherVisible = false
    }

    func duplicate(_ connection: JumpConnection) {
        var copy = connection
        copy.id = ""
        copy.hostAlias = connection.hostAlias + "-copy"
        copy.id = copy.hostAlias
        copy.role = connection.resolvedRole
        editor = EditorState(
            draft: copy, originalAlias: nil, clientID: client(for: connection)?.id, envID: environment(for: connection)?.id,
            displayTags: connection.displayTags, aliasTouched: true, descriptionTouched: true
        )
        inspector = .editor
        showInspector = true
    }

    func derive(_ state: inout EditorState) {
        let client = client(state.clientID)
        let env = environment(state.envID)
        let role = state.draft.role ?? ""
        if !state.aliasTouched {
            state.draft.hostAlias = [client?.code, role, env?.code].compactMap { $0 }.map(slug).filter { !$0.isEmpty }.joined(separator: "-")
        }
        if !state.descriptionTouched {
            state.draft.description = role.isEmpty ? nil : "\(role) connection for \(client?.name ?? "") [\(env?.code ?? "")]"
        }
    }

    func updateEditor(_ change: (inout EditorState) -> Void) {
        guard var state = editor else { return }
        let oldEnv = environment(state.envID)?.code
        change(&state)
        if state.isNew, let oldEnv, let newEnv = environment(state.envID)?.code, oldEnv != newEnv {
            let aliases = Set(connections.map(\.hostAlias))
            state.draft = state.draft.switchingEnvironment(from: oldEnv, to: newEnv, knownAliases: aliases)
            if state.draft.hostAlias.hasSuffix("-copy") {
                let original = String(state.draft.hostAlias.dropLast(5))
                if !aliases.contains(original) { state.draft.hostAlias = original }
            }
        }
        derive(&state)
        editor = state
    }

    func finalized(_ state: EditorState) -> JumpConnection {
        var connection = state.draft
        if state.isNew { connection.id = connection.hostAlias }
        let client = client(state.clientID)
        let env = environment(state.envID)
        connection.shortCode = client?.code ?? connection.shortCode
        connection.clientName = client?.name ?? connection.clientName
        connection.environmentCode = env?.code ?? connection.environmentCode
        let code = connection.shortCode.map { [$0] } ?? []
        let envCode = connection.environmentCode.map { [$0] } ?? []
        var seen = Set<String>()
        connection.tags = (code + state.displayTags + envCode).filter { seen.insert($0.lowercased()).inserted }
        if let original = state.originalAlias.flatMap({ alias in connections.first { $0.hostAlias == alias } }) {
            if original.role == nil, connection.role == original.resolvedRole { connection.role = nil }
            if Set(original.tags.map { $0.lowercased() }) == Set(connection.tags.map { $0.lowercased() }) { connection.tags = original.tags }
        }
        if connection.proxyJump?.isEmpty == true { connection.proxyJump = nil }
        if connection.identityFile?.isEmpty == true { connection.identityFile = nil }
        if connection.user?.isEmpty == true { connection.user = nil }
        return connection
    }

    func validation(for state: EditorState) -> DraftValidation {
        var connection = finalized(state)
        connection.role = state.draft.role
        return DraftValidation(connection: connection, clientChosen: state.clientID != nil, originalAlias: state.originalAlias, existing: connections, paths: store.paths)
    }

    func previewLines(for state: EditorState) -> (old: [String], new: [String], line: Int) {
        let connection = finalized(state)
        if let original = state.originalAlias, var entry = store.document.entry(alias: original) {
            let old = entry.renderedLines()
            connection.apply(to: &entry, assignID: false, writeShortCode: store.writeShortCodes)
            return (old, entry.renderedLines(), entry.line)
        }
        let entry = connection.makeEntry(assignID: false, writeShortCode: store.writeShortCodes)
        let total = store.document.serialized().split(separator: "\n", omittingEmptySubsequences: false).count
        return ([], entry.renderedLines(), total + 1)
    }

    func saveEditor() {
        guard let state = editor else { return }
        let check = validation(for: state)
        guard check.isValid else {
            show("Fix the highlighted fields first", error: true)
            return
        }
        let connection = finalized(state)
        let ok = perform(state.isNew ? "Created \(connection.hostAlias) · appended to jump.conf" : "Saved · jump.conf updated, backup kept") {
            try store.save(connection, replacing: state.originalAlias, updateProxyReferences: state.updateReferences)
        }
        guard ok, let saved = connections.first(where: { $0.hostAlias == connection.hostAlias }) else { return }
        if state.favorite != favorites.contains(saved.id) { toggleFavorite(saved) }
        editor = nil
        if state.isNew, let client = client(for: saved) { route = .client(client.id) }
        select(saved)
    }

    func testEditor() {
        guard let state = editor else { return }
        let alias = finalized(state).hostAlias
        let entry = previewLines(for: state).new
        let paths = store.paths
        editorTest = (entry, nil)
        Task {
            let result = await Task.detached { Reachability.sshTest(entry: entry, alias: alias, paths: paths) }.value
            if editorTest?.entry == entry { editorTest = (entry, result) }
        }
    }

    func cancelEditor() {
        let wasEditing = editor?.originalAlias
        editor = nil
        if let wasEditing, let connection = connection(wasEditing) {
            inspector = .connection(connection.id)
        } else if let id = route.clientID {
            inspector = .client(id)
        } else {
            inspector = selection.map { .connection($0) } ?? .none
        }
    }

    func addTagToEditor(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !clean.isEmpty else { return }
        let resolved = catalog.tag(named: clean)?.name ?? clean
        updateEditor { state in
            if !state.displayTags.contains(resolved) { state.displayTags.append(resolved) }
            state.tagInput = ""
        }
    }

    func deleteConnection(_ id: String) {
        guard let connection = connection(id) else { return }
        if perform("Deleted \(connection.hostAlias) · backup kept", { try store.delete(alias: connection.hostAlias) }) {
            sheet = nil
            selection = nil
            editor = nil
            inspector = route.clientID.map { .client($0) } ?? .none
        }
    }


    func openQuickAdd(role: String, envID: String) {
        guard let clientID = route.clientID, let client = client(clientID) else { return }
        let siblings = connections(of: client)
        let env = environment(envID)
        let sameRole = siblings.first { $0.resolvedRole == role }
        let user = sameRole?.user ?? Dictionary(grouping: siblings.compactMap(\.user), by: { $0 }).max { $0.value.count < $1.value.count }?.key ?? ""
        let gateway = siblings.first { c in
            environment(for: c)?.id == envID && ["Gateway", "Bastion", "Hub"].contains(c.resolvedRole) && c.resolvedRole != role
        }
        quickAdd = QuickAddState(
            clientID: clientID, envID: envID, role: role,
            alias: [client.code, role, env?.code ?? ""].map(slug).filter { !$0.isEmpty }.joined(separator: "-"),
            host: "", user: user, proxy: gateway?.hostAlias, tags: sameRole?.displayTags ?? [], identity: sameRole?.identityFile ?? Settings.defaultIdentity
        )
        selection = nil
        inspector = .client(clientID)
    }

    func quickDraft(_ quick: QuickAddState) -> EditorState {
        var state = blankDraft(clientID: quick.clientID, envID: quick.envID, role: quick.role)
        state.draft.hostAlias = quick.alias
        state.aliasTouched = true
        state.draft.hostname = quick.host
        state.draft.user = quick.user
        state.draft.proxyJump = quick.proxy
        state.draft.identityFile = quick.identity
        state.displayTags = quick.tags
        derive(&state)
        return state
    }

    func quickCreate() {
        guard let quick = quickAdd else { return }
        editor = quickDraft(quick)
        let check = validation(for: editor!)
        guard check.isValid else {
            editor = nil
            show("Check the highlighted fields", error: true)
            return
        }
        saveEditor()
        quickAdd = nil
    }

    func quickMoreOptions() {
        guard let quick = quickAdd else { return }
        editor = quickDraft(quick)
        quickAdd = nil
        inspector = .editor
        showInspector = true
    }


    private func updateCatalog(_ success: String?, rewrite: ((JumpConnection) -> Bool, (inout JumpConnection) -> Void)? = nil, _ change: (inout Catalog) -> Void) -> Bool {
        var next = catalog
        change(&next)
        return perform(success) {
            if let rewrite, connections.contains(where: rewrite.0) {
                try store.rewriteConnections(where: rewrite.0, rewrite.1)
            }
            try store.saveCatalog(next)
        }
    }

    func clientValidation(_ draft: ClientDraft) -> (errors: [String: String], warning: String?) {
        var errors: [String: String] = [:]
        var warning: String?
        let name = draft.name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty {
            errors["name"] = "Required"
        } else if catalog.clients.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame && $0.id != draft.id }) {
            errors["name"] = "A client or project with this name exists"
        }
        if draft.code.isEmpty {
            errors["code"] = "Required"
        } else if draft.code.contains(where: \.isWhitespace) {
            errors["code"] = "No spaces — this is typed in the terminal"
        } else if let other = catalog.clients.first(where: { $0.code.caseInsensitiveCompare(draft.code) == .orderedSame && $0.id != draft.id }) {
            errors["code"] = "Already used by \(other.name)"
        } else if let env = catalog.environment(code: draft.code) {
            warning = "“\(draft.code)” is also the \(env.name) environment code — CLI searches will be ambiguous"
        } else if catalog.tag(named: draft.code) != nil {
            warning = "“\(draft.code)” is also a tag — CLI searches may be ambiguous"
        }
        return (errors, warning)
    }

    static func suggestedCode(for name: String) -> String {
        let words = name.split(whereSeparator: \.isWhitespace)
        if words.count > 1 { return words.map { String($0.prefix(1)) }.joined().uppercased() }
        return String(words.first?.prefix(3) ?? "").lowercased()
    }

    func newClient(assignToEditor: Bool = false) {
        sheet = .clientEditor(ClientDraft(assignToEditor: assignToEditor))
    }

    func editClient(_ client: JumpClient) {
        sheet = .clientEditor(ClientDraft(
            id: client.id, name: client.name, code: client.code, codeTouched: true, kind: client.kind,
            aliases: client.aliases.joined(separator: ", "), description: client.description ?? "", originalCode: client.code
        ))
    }

    func icon(for client: JumpClient) -> NSImage? {
        IconCache.shared.image(for: client, paths: store.paths, version: iconVersion)
    }

    private func storeIcon(_ draft: ClientDraft, id: String, current: String?) -> String?? {
        do {
            if let data = draft.iconData {
                let icon = try store.saveIcon(data, clientID: id)
                iconVersion += 1
                return .some(icon)
            }
            if draft.iconRemoved {
                store.removeIcon(current)
                iconVersion += 1
                return .some(nil)
            }
            return .some(current)
        } catch {
            show("Could not save the icon: \(error.localizedDescription)", error: true)
            return nil
        }
    }

    func saveClient(_ draft: ClientDraft) {
        guard clientValidation(draft).errors.isEmpty else { return }
        let name = draft.name.trimmingCharacters(in: .whitespaces)
        var aliases = JumpMetadata.splitList(draft.aliases)
        if let id = draft.id, let existing = client(id) {
            if draft.keepOldCodeAsAlias, let old = draft.originalCode, old != draft.code, !aliases.contains(old) { aliases.append(old) }
            guard let icon = storeIcon(draft, id: id, current: existing.icon) else { return }
            let updated = JumpClient(id: id, name: name, code: draft.code, aliases: aliases, description: draft.description.isEmpty ? nil : draft.description, kind: draft.kind, icon: icon)
            let needsRewrite = existing.name != name || existing.code != draft.code
            let ok = updateCatalog(
                needsRewrite ? "Saved · \(connections(of: existing).count) entries rewritten" : "Saved",
                rewrite: needsRewrite ? ({ existing.matches(connection: $0) }, { c in
                    c.clientName = name
                    c.shortCode = draft.code
                    c.tags = c.tags.map { $0.caseInsensitiveCompare(existing.code) == .orderedSame ? draft.code : $0 }
                }) : nil
            ) { catalog in
                if let index = catalog.clients.firstIndex(where: { $0.id == id }) { catalog.clients[index] = updated }
            }
            if ok { sheet = nil }
        } else {
            var id = slug(name)
            if id.isEmpty || catalog.clients.contains(where: { $0.id == id }) { id += "-\(Int(Date().timeIntervalSince1970))" }
            guard let icon = storeIcon(draft, id: id, current: nil) else { return }
            let client = JumpClient(id: id, name: name, code: draft.code, aliases: aliases, description: draft.description.isEmpty ? nil : draft.description, kind: draft.kind, icon: icon)
            guard updateCatalog("Created \(name)", { $0.clients.append(client) }) else { return }
            sheet = nil
            if draft.assignToEditor {
                updateEditor { $0.clientID = id }
            } else {
                openClient(id)
            }
        }
    }

    func deleteClient(_ id: String, moveTo target: String?) {
        guard let client = client(id) else { return }
        let owned = connections(of: client)
        let ok = perform("Removed \(client.name)") {
            if let target, let destination = self.client(target) {
                try store.rewriteConnections(where: { client.matches(connection: $0) }) { c in
                    c.clientName = destination.name
                    c.shortCode = destination.code
                    c.tags = c.tags.map { $0.caseInsensitiveCompare(client.code) == .orderedSame ? destination.code : $0 }
                }
            } else if !owned.isEmpty {
                try store.mutate { doc in
                    for connection in owned { _ = doc.remove(alias: connection.hostAlias) }
                }
            }
            var next = catalog
            next.clients.removeAll { $0.id == id }
            try store.saveCatalog(next)
        }
        guard ok else { return }
        store.removeIcon(client.icon)
        store.setPinned(id, false)
        pinnedClients = store.local.pinnedClients
        sheet = nil
        if let next = sortedClients.first { openClient(next.id) } else { go(.welcome) }
    }

    func saveEnvironment(_ id: String, _ updated: JumpEnvironment) {
        guard let existing = environment(id) else { return }
        let codeChanged = existing.code != updated.code
        _ = updateCatalog(
            codeChanged ? "Saved · env= rewritten in \(catalog.connections(of: existing, in: connections).count) entries" : "Saved",
            rewrite: codeChanged ? ({ self.catalog.environment(code: $0.environmentCode)?.id == id }, { c in
                c.environmentCode = updated.code
                c.tags = c.tags.map { $0.caseInsensitiveCompare(existing.code) == .orderedSame ? updated.code : $0 }
            }) : nil
        ) { catalog in
            if let index = catalog.environments.firstIndex(where: { $0.id == id }) { catalog.environments[index] = updated }
        }
    }

    func moveEnvironment(_ id: String, by offset: Int) {
        _ = updateCatalog(nil) { catalog in
            guard let index = catalog.environments.firstIndex(where: { $0.id == id }) else { return }
            let target = index + offset
            guard catalog.environments.indices.contains(target) else { return }
            catalog.environments.swapAt(index, target)
        }
    }

    func addEnvironment() {
        var code = "staging"
        var n = 2
        while catalog.environment(code: code) != nil { code = "env\(n)"; n += 1 }
        let used = Set(catalog.environments.map(\.hue))
        let hue = JumpEnvironment.palette.first { !used.contains($0) } ?? 145
        let env = JumpEnvironment(id: code, name: code == "staging" ? "Staging" : code, code: code, aliases: code == "staging" ? ["stage"] : [], hue: hue)
        var added = env
        if updateCatalog("Added \(env.name)", { added = $0.appendEnvironment(env) }) { inspector = .environment(added.id) }
    }

    func removeEnvironment(_ id: String, moveTo target: String?) {
        guard let existing = environment(id) else { return }
        let destination = environment(target)
        let ok = updateCatalog(
            "Removed \(existing.name)",
            rewrite: destination.map { dest in ({ self.catalog.environment(code: $0.environmentCode)?.id == id }, { c in
                c.environmentCode = dest.code
                c.tags = c.tags.map { $0.caseInsensitiveCompare(existing.code) == .orderedSame ? dest.code : $0 }
            }) }
        ) { $0.environments.removeAll { $0.id == id } }
        if ok {
            sheet = nil
            inspector = catalog.environments.first.map { .environment($0.id) } ?? .none
        }
    }

    func saveTag(_ id: String, _ updated: JumpTag) {
        guard let existing = tag(id) else { return }
        var updated = updated
        let renamed = existing.name != updated.name
        if renamed, !updated.aliases.contains(existing.name) { updated.aliases.append(existing.name) }
        _ = updateCatalog(
            renamed ? "Renamed \(existing.name) → \(updated.name) · old name kept as alias" : "Saved",
            rewrite: renamed ? ({ $0.tags.contains(existing.name) }, { c in
                c.tags = c.tags.map { $0 == existing.name ? updated.name : $0 }
            }) : nil
        ) { catalog in
            if let index = catalog.tags.firstIndex(where: { $0.id == id }) { catalog.tags[index] = updated }
        }
    }

    func mergeTag(_ source: String, into target: String) {
        guard let from = tag(source), let into = tag(target), from.id != into.id else { return }
        let ok = updateCatalog(
            "Merged \(from.name) into \(into.name) · kept as alias",
            rewrite: ({ $0.tags.contains(from.name) }, { c in
                var seen = Set<String>()
                c.tags = c.tags.map { $0 == from.name ? into.name : $0 }.filter { seen.insert($0).inserted }
            })
        ) { catalog in
            catalog.tags.removeAll { $0.id == from.id }
            if let index = catalog.tags.firstIndex(where: { $0.id == into.id }) {
                let extra = [from.name] + from.aliases
                catalog.tags[index].aliases += extra.filter { !catalog.tags[index].aliases.contains($0) }
            }
        }
        if ok { inspector = .tag(into.id); sheet = nil }
    }

    func addTag() {
        var name = "new-tag"
        var n = 2
        while catalog.tag(named: name) != nil { name = "new-tag-\(n)"; n += 1 }
        if updateCatalog("Added tag \(name)", { $0.tags.append(JumpTag(name: name)) }) { inspector = .tag(name) }
    }

    func removeTag(_ id: String) {
        guard let existing = tag(id) else { return }
        let ok = updateCatalog(
            "Removed tag \(existing.name)",
            rewrite: ({ $0.tags.contains(existing.name) }, { c in c.tags.removeAll { $0 == existing.name } })
        ) { $0.tags.removeAll { $0.id == id } }
        if ok {
            sheet = nil
            inspector = catalog.tags.first.map { .tag($0.id) } ?? .none
        }
    }

    func tagSuggestions() -> [(typo: JumpTag, target: JumpTag)] {
        let counts = Dictionary(uniqueKeysWithValues: catalog.tags.map { ($0.id, catalog.connections(of: $0, in: connections).count) })
        var out: [(JumpTag, JumpTag)] = []
        let dismissed = Set(Settings.defaults.stringArray(forKey: "tags.keptBoth") ?? [])
        for a in catalog.tags {
            for b in catalog.tags where a.id != b.id && a.name.count >= 4 && levenshtein(a.name, b.name) <= 2 && (counts[a.id] ?? 0) < (counts[b.id] ?? 0) {
                if !dismissed.contains("\(a.id)|\(b.id)") { out.append((a, b)) }
            }
        }
        return out
    }

    func keepBoth(_ a: JumpTag, _ b: JumpTag) {
        var list = Settings.defaults.stringArray(forKey: "tags.keptBoth") ?? []
        list.append("\(a.id)|\(b.id)")
        Settings.defaults.set(list, forKey: "tags.keptBoth")
        show("Kept both tags")
        catalog = store.catalog
    }


    func startWatching() {
        watcher = FileWatcher(url: store.paths.jumpConf) { [weak self] in
            Task { @MainActor in self?.fileChanged() }
        }
    }

    func fileChanged() {
        guard Settings.defaults.object(forKey: "ssh.watch") == nil || Settings.defaults.bool(forKey: "ssh.watch") else { return }
        let disk = store.diskRevision()
        guard disk != store.revision else { return }
        if editor != nil {
            externalChange = true
            return
        }
        let before = Dictionary(uniqueKeysWithValues: connections.map { ($0.hostAlias, $0) })
        reload()
        let after = Dictionary(uniqueKeysWithValues: connections.map { ($0.hostAlias, $0) })
        let added = after.keys.filter { before[$0] == nil }.count
        let removed = before.keys.filter { after[$0] == nil }.count
        let changed = after.filter { key, value in before[key].map { $0 != value } ?? false }.count
        let parts = [changed > 0 ? "\(changed) changed" : nil, added > 0 ? "\(added) added" : nil, removed > 0 ? "\(removed) removed" : nil].compactMap { $0 }
        show("Reloaded jump.conf" + (parts.isEmpty ? "" : " · " + parts.joined(separator: ", ")))
    }

    func reloadFromDisk() {
        editor = nil
        externalChange = false
        sheet = nil
        reload()
        inspector = selection.map { .connection($0) } ?? route.clientID.map { .client($0) } ?? .none
        show("Reloaded jump.conf from disk")
    }

    func keepMyChanges() {
        guard let state = editor else { return }
        do {
            try store.loadConfig()
        } catch {
            show(error.localizedDescription, error: true)
            return
        }
        sync()
        externalChange = false
        sheet = nil
        if let original = state.originalAlias, store.document.entry(alias: original) == nil {
            editor?.originalAlias = nil
            show("The entry was removed on disk — saving will add it again", error: true)
            return
        }
        saveEditor()
    }

    func createConfigFile() {
        _ = perform("Created \(store.paths.abbreviate(store.paths.jumpConf))") {
            try store.mutate { $0 = SSHConfigDocument(parsing: "# Managed by Jump. Hand edits are detected and kept.\n") }
        }
    }

    func addInclude() {
        do {
            try SSHInclude.addInclude(paths: store.paths)
            includeOK = SSHInclude.isIncluded(paths: store.paths)
            show("Added Include to ~/.ssh/config · backup at ~/.ssh/config.jump-backup")
        } catch {
            show(error.localizedDescription, error: true)
        }
    }

    func rescanIdentities() {
        identities = IdentityScanner.scan(connections: connections, paths: store.paths, extra: IdentityScanner.keysOnDisk(paths: store.paths))
        show("Rescanned ~/.ssh · \(identities.count) keys")
    }

    func refreshCLI() {
        cli = CLIStatus.detect()
    }

    func handle(_ url: URL) {
        guard url.scheme == Settings.urlScheme else { return }
        let parts = url.path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        launcherVisible = false
        NSApp.activate()
        switch parts.first {
        case "connection":
            guard let key = parts.dropFirst().first, let connection = connection(key) else {
                show("No connection named \(parts.dropFirst().first ?? "")", error: true)
                return
            }
            reveal(connection)
            switch item("action") {
            case "edit": startEdit(connection)
            case "connect": connect(connection)
            default: break
            }
        case "client":
            if let id = parts.dropFirst().first, let client = client(id) ?? catalog.clients.first(where: { $0.code.lowercased() == id.lowercased() }) {
                openClient(client.id)
            }
        case "search":
            query = item("q") ?? ""
        case "new":
            let client = item("client").flatMap { code in catalog.clients.first { $0.id == code || $0.code.lowercased() == code.lowercased() } }
            startNew(clientID: client?.id, envID: item("env").flatMap { catalog.environment(code: $0)?.id }, role: item("role") ?? "")
        default:
            break
        }
    }

    func restore(_ backup: URL) {
        _ = perform("Restored \(backup.lastPathComponent)") { try store.restore(backup: backup) }
    }
}

struct QuickAddState: Equatable {
    var clientID: String
    var envID: String
    var role: String
    var alias: String
    var host: String
    var user: String
    var proxy: String?
    var tags: [String]
    var identity: String?
}

extension Route {
    var storageKey: String {
        switch self {
        case .client(let id): "client:\(id)"
        case .welcome: "welcome"
        case .favorites: "favorites"
        case .recent: "recent"
        case .history: "history"
        case .clients: "clients"
        case .environments: "environments"
        case .tags: "tags"
        case .identities: "identities"
        case .tunnels: "tunnels"
        case .importSSH: "import"
        }
    }

    init?(storageKey: String) {
        if storageKey.hasPrefix("client:") {
            self = .client(String(storageKey.dropFirst(7)))
            return
        }
        let all: [Route] = [.welcome, .favorites, .recent, .history, .clients, .environments, .tags, .identities, .tunnels, .importSSH]
        guard let match = all.first(where: { $0.storageKey == storageKey }) else { return nil }
        self = match
    }

    var clientID: String? {
        if case .client(let id) = self { return id }
        return nil
    }
}

func levenshtein(_ a: String, _ b: String) -> Int {
    let a = Array(a), b = Array(b)
    var row = Array(0...b.count)
    for i in 1...max(a.count, 1) where !a.isEmpty {
        var previous = row[0]
        row[0] = i
        for j in 1...max(b.count, 1) where !b.isEmpty {
            let current = row[j]
            row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
            previous = current
        }
    }
    return a.isEmpty ? b.count : row[b.count]
}
