import JumpCore
import SwiftUI

struct SheetView: View {
    let sheet: Sheet
    @Environment(AppModel.self) private var model

    var body: some View {
        switch sheet {
        case .clientEditor(let draft): ClientEditorSheet(draft: draft)
        case .deleteConnection(let id): DeleteConnectionSheet(id: id)
        case .deleteClient(let id): DeleteClientSheet(id: id)
        case .removeEnvironment(let id): RemoveEnvironmentSheet(id: id)
        case .removeTag(let id): RemoveTagSheet(id: id)
        case .externalChanges: ExternalChangesSheet()
        case .rawConfig(let highlight): RawConfigSheet(highlight: highlight)
        case .connectError(let id): ConnectErrorSheet(id: id)
        case .unreachable(let id, let detail): UnreachableSheet(id: id, detail: detail)
        case .command(let id, let template): CommandSheet(id: id, template: template)
        }
    }
}

struct SheetFrame<Content: View, Buttons: View>: View {
    let title: String
    var subtitle: String?
    var width: CGFloat = 460
    @ViewBuilder var content: Content
    @ViewBuilder var buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15, weight: .semibold))
                if let subtitle { Text(subtitle).foregroundStyle(Color.jInk2) }
            }
            content
            HStack {
                Spacer()
                buttons
            }
        }
        .padding(20)
        .frame(width: width)
        .buttonStyle(.jSecondary)
        .background(Color.jBg)
    }
}

struct ClientEditorSheet: View {
    @State var draft: ClientDraft
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let check = model.clientValidation(draft)
        let existing = draft.id.flatMap(model.client)
        let affected = existing.map { model.connections(of: $0).count } ?? 0
        let renaming = existing.map { $0.name != draft.name.trimmingCharacters(in: .whitespaces) || $0.code != draft.code } ?? false
        SheetFrame(title: draft.isNew ? "New client or project" : "Edit \(existing?.name ?? "")") {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("Type").foregroundStyle(Color.jInk2).gridColumnAlignment(.trailing)
                    Picker("", selection: $draft.kind) {
                        ForEach(JumpClient.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    Text("Name").foregroundStyle(Color.jInk2)
                    TextField("Acme Rental", text: Binding(get: { draft.name }, set: { value in
                        draft.name = value
                        if !draft.codeTouched { draft.code = AppModel.suggestedCode(for: value) }
                    }))
                    .jField()
                }
                if let error = check.errors["name"] { errorRow(error) }
                GridRow {
                    Text("Short code").foregroundStyle(Color.jInk2)
                    TextField("AR", text: Binding(get: { draft.code }, set: { draft.code = $0; draft.codeTouched = true }))
                        .jField(mono: true)
                        .frame(width: 120)
                }
                if let error = check.errors["code"] { errorRow(error) }
                else if let warning = check.warning { GridRow { Text(""); Text(warning).font(.system(size: 11.5)).foregroundStyle(Color.orange) } }
                else { GridRow { Text(""); Text("What you type first: `jump \(draft.code.isEmpty ? "AR" : draft.code) web prod`").font(.system(size: 11.5)).foregroundStyle(Color.jInk2) } }
                GridRow {
                    Text("Aliases").foregroundStyle(Color.jInk2)
                    TextField("acme, rental", text: $draft.aliases).jField()
                }
                GridRow {
                    Text("Description").foregroundStyle(Color.jInk2)
                    TextField("", text: $draft.description).jField()
                }
                GridRow(alignment: .top) {
                    Text("Icon").foregroundStyle(Color.jInk2).padding(.top, 4)
                    ClientIconPicker(draft: $draft)
                }
                if let original = draft.originalCode, original != draft.code, !draft.code.isEmpty {
                    GridRow {
                        Text("")
                        Toggle("Keep “\(original)” as an alias so old commands still work", isOn: $draft.keepOldCodeAsAlias).font(.system(size: 12))
                    }
                }
            }
            if renaming && affected > 0 {
                Text("This will update \(affected) Jump connection entr\(affected == 1 ? "y" : "ies"). Host aliases are not renamed.")
                    .font(.system(size: 12))
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }
        } buttons: {
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(draft.isNew ? "Create" : "Save") { model.saveClient(draft) }
                .keyboardShortcut(.defaultAction)
                .disabled(!check.errors.isEmpty)
        }
    }

    private func errorRow(_ text: String) -> some View {
        GridRow { Text(""); Text(text).font(.system(size: 11.5)).foregroundStyle(Color.jErr) }
    }
}

struct DeleteConnectionSheet: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let connection = model.connection(id) {
            let referencing = model.connections.filter { $0.proxyJump == connection.hostAlias }
            SheetFrame(title: "Delete \(connection.hostAlias)?", subtitle: model.title(connection)) {
                Text("The Host block and its `# jump:` line are removed from jump.conf. A backup is kept.")
                if !referencing.isEmpty {
                    Text("\(referencing.count) connection\(referencing.count == 1 ? " uses" : "s use") it as ProxyJump: \(referencing.map(\.hostAlias).joined(separator: ", ")). Their ProxyJump line is removed too.")
                        .foregroundStyle(Color.orange)
                }
            } buttons: {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Delete", role: .destructive) { model.deleteConnection(id) }.buttonStyle(.jDanger).keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct DeleteClientSheet: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var action = "move"
    @State private var target = ""

    var body: some View {
        if let client = model.client(id) {
            let owned = model.connections(of: client)
            SheetFrame(title: "Delete \(client.name)?") {
                if owned.isEmpty {
                    Text("It has no connections. Only the catalog entry is removed.")
                } else {
                    Picker("", selection: $action) {
                        Text("Move its \(owned.count) connection\(owned.count == 1 ? "" : "s") to another client").tag("move")
                        Text("Delete its \(owned.count) connection\(owned.count == 1 ? "" : "s") from jump.conf").tag("delete")
                    }
                    .pickerStyle(.radioGroup)
                    .labelsHidden()
                    if action == "move" {
                        Picker("Move to", selection: $target) {
                            Text("Choose…").tag("")
                            ForEach(model.catalog.clients.filter { $0.id != id }) { Text($0.name).tag($0.id) }
                        }
                    }
                }
            } buttons: {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Delete Client", role: .destructive) {
                    model.deleteClient(id, moveTo: owned.isEmpty || action == "delete" ? nil : target)
                }.buttonStyle(.jDanger)
                .disabled(!owned.isEmpty && action == "move" && target.isEmpty)
            }
        }
    }
}

struct RemoveEnvironmentSheet: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var target = ""

    var body: some View {
        if let env = model.environment(id) {
            let users = model.catalog.connections(of: env, in: model.connections)
            SheetFrame(title: "Remove \(env.name)?") {
                if users.isEmpty {
                    Text("No connections use it.")
                } else {
                    Text("\(users.count) connection\(users.count == 1 ? " uses" : "s use") env=\(env.code).")
                    Picker("Move them to", selection: $target) {
                        Text("Leave env=\(env.code) as is").tag("")
                        ForEach(model.catalog.environments.filter { $0.id != id }) { Text($0.name).tag($0.id) }
                    }
                    if target.isEmpty { Text("They'll show up as an unregistered environment in jump doctor.").font(.system(size: 12)).foregroundStyle(Color.jInk2) }
                }
            } buttons: {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Remove", role: .destructive) { model.removeEnvironment(id, moveTo: target.isEmpty ? nil : target) }.buttonStyle(.jDanger)
            }
        }
    }
}

struct RemoveTagSheet: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let tag = model.tag(id) {
            let users = model.catalog.connections(of: tag, in: model.connections).count
            SheetFrame(title: "Remove tag \(tag.name)?") {
                Text(users == 0 ? "No connection uses it." : "It is removed from the tags= of \(users) connection\(users == 1 ? "" : "s").")
            } buttons: {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Remove", role: .destructive) { model.removeTag(id) }.buttonStyle(.jDanger)
            }
        }
    }
}

struct ExternalChangesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let loaded = model.store.document.serialized().components(separatedBy: "\n")
        let disk = ((try? String(contentsOf: model.store.paths.jumpConf, encoding: .utf8)) ?? "").components(separatedBy: "\n")
        let diff = DiffLine.lines(old: loaded, new: disk)
        let changed = diff.filter { $0.sign != " " }
        SheetFrame(title: "Config changed outside Jump", subtitle: "Someone edited \(model.store.paths.abbreviate(model.store.paths.jumpConf)) while you had unsaved changes.", width: 640) {
            Text("Changes on disk since Jump loaded the file:").font(.system(size: 12)).foregroundStyle(Color.jInk2)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(context(diff).enumerated()), id: \.offset) { _, line in
                        ConfigLineView(sign: line.sign, text: line.text)
                    }
                    if changed.isEmpty { Text("The file was touched but its content is the same.").padding(10) }
                }
                .padding(.vertical, 6)
            }
            .frame(height: 260)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.hairline))
            if let state = model.editor {
                let preview = model.previewLines(for: state)
                Text("Your unsaved change to \(state.draft.hostAlias.isEmpty ? "a new connection" : state.draft.hostAlias) is applied on top of the version on disk — nothing on disk is overwritten.")
                    .font(.system(size: 12))
                PreviewBox(diff: DiffLine.lines(old: preview.old, new: preview.new), file: "jump.conf", line: preview.line, isNew: state.isNew)
            }
        } buttons: {
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Reload from Disk") { model.reloadFromDisk() }
            if model.editor != nil {
                Button("Keep My Changes") { model.keepMyChanges() }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func context(_ diff: [DiffLine]) -> [DiffLine] {
        let keep = Set(diff.indices.filter { diff[$0].sign != " " }.flatMap { ($0 - 2)...($0 + 2) })
        return diff.indices.filter(keep.contains).map { diff[$0] }
    }
}

struct RawConfigSheet: View {
    let highlight: String?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let paths = model.store.paths
        SheetFrame(title: highlight == "include" ? "Let OpenSSH read jump.conf" : paths.abbreviate(paths.jumpConf), width: 720) {
            if highlight == "include" {
                Text("OpenSSH only reads files it is told about. Add this line at the top of \(paths.abbreviate(paths.sshConfig)) — before any `Host` block:")
                TerminalBlock(lines: [SSHInclude.includeLine])
                Text("Jump never changes ~/.ssh/config on its own. “Add Include” writes exactly this line and keeps a backup at ~/.ssh/config.jump-backup.")
                    .font(.system(size: 12)).foregroundStyle(Color.jInk2)
            } else {
                let lines = model.store.document.serialized().components(separatedBy: "\n")
                let range = highlightRange(lines)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                                HStack(spacing: 0) {
                                    Text("\(index + 1)").font(.mono(11)).foregroundStyle(Color.jInk3).frame(width: 34, alignment: .trailing)
                                    ConfigLineView(sign: " ", text: line, highlighted: range.contains(index))
                                }
                                .id(index)
                            }
                        }
                        .textSelection(.enabled)
                        .padding(.vertical, 6)
                    }
                    .onAppear { if let first = range.first { proxy.scrollTo(max(0, first - 3), anchor: .top) } }
                }
                .frame(height: 440)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.hairline))
            }
        } buttons: {
            if highlight != "include" {
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([paths.jumpConf]) }
                Button("Open in Editor") { NSWorkspace.shared.open(paths.jumpConf) }
            } else if !model.includeOK {
                Button("Add Include") { model.addInclude(); dismiss() }
            }
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }

    private func highlightRange(_ lines: [String]) -> Range<Int> {
        guard let highlight, highlight != "include", let entry = model.store.document.entry(alias: highlight) else { return 0..<0 }
        let start = entry.line - 1 - (entry.hasMetadataLine ? 1 : 0)
        return max(0, start)..<min(lines.count, start + entry.renderedLines().count)
    }
}

struct UnreachableSheet: View {
    let id: String
    let detail: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let connection = model.connection(id) {
            SheetFrame(title: "\(connection.hostAlias) is not reachable", subtitle: model.title(connection)) {
                Text(detail).font(.mono(12)).foregroundStyle(Color.jErr)
                Text("Jump tried a quick connection first and got no answer. That usually means the VPN is off or a firewall is in the way. ssh itself would wait up to its ConnectTimeout before giving up.")
                    .fixedSize(horizontal: false, vertical: true)
            } buttons: {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Try Again") { model.connect(connection) }
                Button("Connect Anyway") { model.connect(connection, force: true) }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

struct CommandSheet: View {
    let id: String
    let template: CommandTemplate
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var values: [String: String]?

    var body: some View {
        if let connection = model.connection(id) {
            let current = values ?? model.commandValues(connection)
            let command = template.render(alias: connection.hostAlias, values: current)
            let complete = template.isComplete(values: current)
            SheetFrame(title: template.name, subtitle: model.title(connection), width: 520) {
                ForEach(template.fields, id: \.name) { field in
                    FormRow(field.name) {
                        TextField(field.placeholder, text: Binding(
                            get: { current[field.name] ?? "" },
                            set: { values = current.merging([field.name: $0]) { $1 } }
                        ))
                        .jField(mono: true)
                    }
                }
                TerminalBlock(lines: [command])
            } buttons: {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Copy") { model.runCommand(command, for: connection, values: current, inTerminal: false) }
                    .disabled(!complete)
                Button(TerminalChoice.current == .custom ? "Run" : "Run in \(TerminalChoice.current.name)") {
                    model.runCommand(command, for: connection, values: current, inTerminal: true)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!complete)
            }
        }
    }
}

struct ConnectErrorSheet: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if let connection = model.connection(id) {
            SheetFrame(title: "\(connection.identityFile ?? "The identity file") doesn't exist", subtitle: model.title(connection)) {
                Text("ssh \(connection.hostAlias) will fall back to your default keys or a password prompt, and may fail. Fix the IdentityFile or connect anyway.")
            } buttons: {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Edit Connection…") { dismiss(); model.startEdit(connection) }
                Button("Connect Anyway") { model.connect(connection, force: true) }.keyboardShortcut(.defaultAction)
            }
        }
    }
}


struct ClientIconPicker: View {
    @Binding var draft: ClientDraft
    @Environment(AppModel.self) private var model
    @State private var source = ""
    @State private var busy = false
    @State private var message: String?
    @State private var targeted = false

    var body: some View {
        let existing = draft.id.flatMap(model.client)
        let suggested = existing.flatMap { ClientIcons.suggestedDomain(for: model.connections(of: $0)) }
        HStack(alignment: .top, spacing: 12) {
            preview(existing)
                .onDrop(of: [.fileURL, .image], isTargeted: $targeted) { providers in
                    load(providers)
                    return true
                }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Button("Choose…") { choose() }
                    Button("Paste") { paste() }
                    if hasIcon(existing) {
                        Button("Remove") {
                            draft.iconData = nil
                            draft.iconRemoved = true
                            message = nil
                        }
                        .buttonStyle(.jDanger)
                    }
                }
                HStack(spacing: 6) {
                    TextField(suggested.map { "\($0) or an image URL" } ?? "Website or image URL", text: $source)
                        .jField()
                        .onSubmit { fetch(fallback: suggested) }
                    Button(busy ? "…" : "Fetch") { fetch(fallback: suggested) }
                        .disabled(busy || (source.isEmpty && suggested == nil))
                }
                Text(message ?? "Drop an image, paste one, or fetch a site's icon. Stored in ~/.config/jump/icons.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(message == nil ? Color.jInk3 : Color.jErr)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func hasIcon(_ existing: JumpClient?) -> Bool {
        draft.iconData != nil || (!draft.iconRemoved && existing?.icon != nil)
    }

    @ViewBuilder
    private func preview(_ existing: JumpClient?) -> some View {
        Group {
            if let data = draft.iconData, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10))
            } else if !draft.iconRemoved, let existing, model.icon(for: existing) != nil {
                ClientBadge(client: existing, large: true)
            } else {
                CodeBadge(code: draft.code.isEmpty ? "?" : draft.code, large: true)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(targeted ? Color.jAcc : .clear, lineWidth: 2).padding(-3))
    }

    private func accept(_ data: Data?) {
        guard let data, let png = ClientIcons.normalizedPNG(data) else {
            message = "That isn't an image Jump can read."
            return
        }
        draft.iconData = png
        draft.iconRemoved = false
        message = nil
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        accept(try? Data(contentsOf: url))
    }

    private func paste() {
        let board = NSPasteboard.general
        if let url = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first {
            return accept(try? Data(contentsOf: url))
        }
        if let image = NSImage(pasteboard: board) { return accept(image.tiffRepresentation) }
        if let text = board.string(forType: .string), !text.isEmpty {
            source = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return fetch(fallback: nil)
        }
        message = "The clipboard has no image."
    }

    private func load(_ providers: [NSItemProvider]) {
        guard let provider = providers.first else { return }
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                let data = url.flatMap { try? Data(contentsOf: $0) }
                DispatchQueue.main.async { accept(data) }
            }
        } else {
            provider.loadDataRepresentation(forTypeIdentifier: "public.image") { data, _ in
                DispatchQueue.main.async { accept(data) }
            }
        }
    }

    private func fetch(fallback: String?) {
        let input = source.trimmingCharacters(in: .whitespaces).isEmpty ? (fallback ?? "") : source.trimmingCharacters(in: .whitespaces)
        guard !input.isEmpty else { return }
        busy = true
        message = nil
        Task {
            do {
                let data: Data
                if let url = URL(string: input), url.scheme?.hasPrefix("http") == true, !url.path.isEmpty, url.path != "/" {
                    data = try await ClientIcons.fetch(url)
                } else {
                    data = try await ClientIcons.websiteIcon(domain: URL(string: input)?.host ?? input)
                }
                draft.iconData = data
                draft.iconRemoved = false
            } catch {
                message = error.localizedDescription
            }
            busy = false
        }
    }
}
