import JumpCore
import SwiftUI

struct ConnectionEditor: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let state = model.editor {
            let check = model.validation(for: state)
            let preview = model.previewLines(for: state)
            let diff = DiffLine.lines(old: preview.old, new: preview.new)
            let changes = diff.filter { $0.sign == "+" }.count
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(state.isNew ? "New connection" : "Editing").fontWeight(.semibold)
                        Text(state.isNew ? "Appends to jump.conf" : "\(changes) change\(changes == 1 ? "" : "s")").font(.system(size: 11)).foregroundStyle(Color.jInk2)
                    }
                    Spacer()
                    Button("Cancel") { model.cancelEditor() }.keyboardShortcut(.cancelAction)
                    Button(state.isNew ? "Create ⌘S" : "Save ⌘S") { model.saveEditor() }
                        .buttonStyle(.jPrimary)
                        .disabled(!check.isValid || (!state.isNew && changes == 0 && state.favorite == model.favorites.contains(state.draft.id)))
                        .keyboardShortcut("s")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .overlay(alignment: .bottom) { Divider() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        whatIsIt(state, check)
                        howToReach(state, check, preview.new)
                        howToFind(state)
                        advanced(state)
                        PreviewBox(diff: diff, file: model.store.paths.abbreviate(model.store.paths.jumpConf), line: preview.line, isNew: state.isNew)
                        if !state.isNew {
                            Button("Delete Connection…", role: .destructive) {
                                if let c = state.originalAlias.flatMap(model.connection) { model.sheet = .deleteConnection(c.id) }
                            }
                            .buttonStyle(.jDanger)
                        }
                    }
                    .padding(16)
                }
            }
        }
    }

    private func bind<T>(_ key: WritableKeyPath<EditorState, T>) -> Binding<T> {
        Binding(
            get: { (model.editor ?? .placeholder)[keyPath: key] },
            set: { value in model.updateEditor { $0[keyPath: key] = value } }
        )
    }

    private func text(_ key: WritableKeyPath<EditorState, String?>) -> Binding<String> {
        Binding(
            get: { model.editor?[keyPath: key] ?? "" },
            set: { value in model.updateEditor { $0[keyPath: key] = value.isEmpty ? nil : value } }
        )
    }

    @ViewBuilder
    private func whatIsIt(_ state: EditorState, _ check: DraftValidation) -> some View {
        FormSection(title: "What is it") {
            FormRow("Client", error: check.errors["client"]) {
                JPopupMenu(options: [("Choose…", String?.none)] + model.catalog.clients.sorted { $0.name < $1.name }.map { ("\($0.name) · \($0.code)", Optional($0.id)) }, selection: bind(\.clientID))
                Button { model.newClient(assignToEditor: true) } label: { Image(systemName: "plus") }
                    .help("New client or project")
            }
            FormRow("Environment") {
                JSegmented(options: model.catalog.environments.map { ($0.code, Optional($0.id)) }, selection: bind(\.envID))
                Spacer(minLength: 0)
            }
            FormRow("Role", error: check.errors["role"]) {
                TextField("Gateway, Database…", text: text(\.draft.role)).jField()
            }
            let roles = suggestedRoles
            if !roles.isEmpty {
                FormRow("") {
                    FlowLayout(spacing: 8) {
                        ForEach(roles, id: \.self) { role in
                            Button(role) { model.updateEditor { $0.draft.role = role } }
                                .buttonStyle(.plain)
                                .font(.system(size: 11.5, weight: state.draft.role == role ? .semibold : .regular))
                                .foregroundStyle(state.draft.role == role ? Color.jAcc : Color.jInk2)
                        }
                    }
                }
            }
        }
    }

    private var suggestedRoles: [String] {
        let existing = Set(model.connections.map(\.resolvedRole))
        return Array((ClientGrid.preferredRoles.filter { existing.contains($0) || ["Gateway", "Web", "Database", "Worker", "Bastion", "Hub", "API"].contains($0) }).prefix(9))
    }

    @ViewBuilder
    private func howToReach(_ state: EditorState, _ check: DraftValidation, _ entry: [String]) -> some View {
        FormSection(title: "How to reach it") {
            FormRow("Host alias", error: check.errors["alias"]) {
                TextField("acme-web-prod", text: Binding(
                    get: { model.editor?.draft.hostAlias ?? "" },
                    set: { value in model.updateEditor { $0.draft.hostAlias = value; $0.aliasTouched = true } }
                ))
                .jField(mono: true)
            }
            if let free = check.freeAlias {
                FormRow("") { Button("Use \(free)") { model.updateEditor { $0.draft.hostAlias = free; $0.aliasTouched = true } }.buttonStyle(.jLink) }
            }
            if !state.isNew, let original = state.originalAlias, original != state.draft.hostAlias {
                let refs = model.connections.filter { $0.proxyJump == original }.count
                if refs > 0 {
                    FormRow("") {
                        Toggle("Update ProxyJump in \(refs) connection\(refs == 1 ? "" : "s")", isOn: bind(\.updateReferences)).font(.system(size: 12))
                    }
                }
            }
            FormRow("HostName", error: check.errors["host"]) {
                TextField("10.0.0.20 or host.example.com", text: Binding(
                    get: { model.editor?.draft.hostname ?? "" },
                    set: { value in model.updateEditor { $0.draft.hostname = value.trimmingCharacters(in: .whitespaces) } }
                ))
                .jField(mono: true)
            }
            if let fix = check.hostSuggestion {
                FormRow("") { Button("Use \(fix)") { model.updateEditor { $0.draft.hostname = fix } }.buttonStyle(.jLink) }
            }
            FormRow("User · Port", error: check.errors["user"] ?? check.errors["port"]) {
                TextField("deploy", text: text(\.draft.user)).jField()
                TextField("22", text: Binding(
                    get: { model.editor?.draft.port.map(String.init) ?? "" },
                    set: { value in model.updateEditor { $0.draft.port = Int(value.filter(\.isNumber)) } }
                ))
                .jField()
                .frame(width: 58)
            }
            FormRow("Identity", warning: check.warnings["identity"]) {
                JPopupMenu(options: [("SSH default", "")] + identityOptions(current: state.draft.identityFile).map { ($0 + ($0 == Settings.defaultIdentity ? " · default" : ""), $0) }, selection: text(\.draft.identityFile))
            }
            FormRow("ProxyJump", error: check.errors["proxy"]) {
                JPopupMenu(options: [("None", "")] + proxyOptions(state).map { ($0, $0) }, selection: text(\.draft.proxyJump))
            }
            connectionTest(entry, check)
        }
    }

    @ViewBuilder
    private func connectionTest(_ entry: [String], _ check: DraftValidation) -> some View {
        let test = model.editorTest.flatMap { $0.entry == entry ? $0 : nil }
        FormRow("") {
            Button("Test connection") { model.testEditor() }
                .disabled(!check.isValid || (test != nil && test?.result == nil))
            if test != nil && test?.result == nil { ProgressView().controlSize(.small) }
            if !check.isValid {
                Text("Fix the fields above first").font(.system(size: 11.5)).foregroundStyle(Color.jInk2)
            }
        }
        if let result = test?.result {
            FormRow("") {
                VStack(alignment: .leading, spacing: 2) {
                    Label(result.message, systemImage: result.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(result.ok ? Color.green : Color.jErr)
                        .textSelection(.enabled)
                    if let hint = result.hint { Text(hint).foregroundStyle(Color.jInk2) }
                }
                .font(.system(size: 11.5))
            }
        }
    }

    private func identityOptions(current: String?) -> [String] {
        var options = model.identities.map(\.path)
        if let current, !current.isEmpty, !options.contains(current) { options.insert(current, at: 0) }
        return options
    }

    private func proxyOptions(_ state: EditorState) -> [String] {
        let client = model.client(state.clientID)
        let sameClient = client.map { model.connections(of: $0) } ?? []
        let others = model.connections.filter { c in !sameClient.contains { $0.id == c.id } }
        var options = (sameClient + others).map(\.hostAlias).filter { $0 != state.draft.hostAlias && $0 != state.originalAlias }
        if let current = state.draft.proxyJump, !current.isEmpty, !options.contains(current) { options.insert(current, at: 0) }
        return options
    }

    @ViewBuilder
    private func howToFind(_ state: EditorState) -> some View {
        FormSection(title: "How to find it") {
            FormRow("Tags") {
                VStack(alignment: .leading, spacing: 6) {
                    if !state.displayTags.isEmpty {
                        FlowLayout(spacing: 4) {
                            ForEach(state.displayTags, id: \.self) { tag in
                                HStack(spacing: 3) {
                                    Text(tag)
                                    Button { model.updateEditor { $0.displayTags.removeAll { $0 == tag } } } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(Color.jInk2)
                                }
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Color.chip, in: RoundedRectangle(cornerRadius: 5))
                            }
                        }
                    }
                    TextField("Add tag…", text: bind(\.tagInput))
                        .jField()
                        .onSubmit { model.addTagToEditor(state.tagInput) }
                    let matches = tagMatches(state)
                    if !matches.isEmpty {
                        FlowLayout(spacing: 6) {
                            ForEach(matches, id: \.self) { name in
                                Button(name) { model.addTagToEditor(name) }.buttonStyle(.jLink).font(.system(size: 11.5))
                            }
                        }
                    }
                }
            }
            FormRow("Description") {
                TextField("", text: Binding(
                    get: { model.editor?.draft.description ?? "" },
                    set: { value in model.updateEditor { $0.draft.description = value.isEmpty ? nil : value; $0.descriptionTouched = true } }
                ))
                .jField()
            }
            FormRow("CLI") {
                Text(model.cliCommand(for: model.finalized(state))).font(.mono(12))
            }
            FormRow("") {
                Toggle("Favourite", isOn: bind(\.favorite)).font(.system(size: 12))
            }
        }
    }

    private func tagMatches(_ state: EditorState) -> [String] {
        let needle = state.tagInput.lowercased()
        guard !needle.isEmpty else { return [] }
        return model.catalog.tags.filter { tag in
            !state.displayTags.contains(tag.name) && (tag.name.hasPrefix(needle) || tag.aliases.contains { $0.hasPrefix(needle) })
        }.map(\.name).prefix(6).map { $0 }
    }

    @ViewBuilder
    private func advanced(_ state: EditorState) -> some View {
        DisclosureGroup(isExpanded: bind(\.showAdvanced)) {
            VStack(alignment: .leading, spacing: 8) {
                AdvancedOptionsEditor()
            }
            .padding(.top, 8)
        } label: {
            HStack {
                Text("Advanced SSH options").fontWeight(.medium)
                Spacer()
                Text(state.draft.additionalOptions.isEmpty ? "None" : Array(Set(state.draft.additionalOptions.map(\.key))).sorted().joined(separator: ", "))
                    .font(.system(size: 11.5)).foregroundStyle(Color.jInk2).lineLimit(2)
            }
        }
    }
}

struct AdvancedOptionsEditor: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let options = model.editor?.draft.additionalOptions ?? []
        FormRow("ForwardAgent") {
            Toggle("", isOn: Binding(
                get: { value("ForwardAgent", in: options) == "yes" },
                set: { set("ForwardAgent", $0 ? "yes" : nil) }
            )).labelsHidden().toggleStyle(.switch).controlSize(.small)
            Spacer()
        }
        FormRow("KeepAlive") {
            TextField("seconds", text: Binding(
                get: { value("ServerAliveInterval", in: options) ?? "" },
                set: { set("ServerAliveInterval", $0.filter(\.isNumber).isEmpty ? nil : $0.filter(\.isNumber)) }
            )).jField().frame(width: 80)
            Text("ServerAliveInterval").font(.system(size: 11)).foregroundStyle(Color.jInk2)
            Spacer()
        }
        FormRow("Host key") {
            JPopupMenu(options: [("SSH default", ""), ("accept-new", "accept-new"), ("yes", "yes"), ("no", "no")], selection: Binding(
                get: { value("StrictHostKeyChecking", in: options) ?? "" },
                set: { set("StrictHostKeyChecking", $0.isEmpty ? nil : $0) }
            ))
        }
        FormRow("Other") {
            TextEditor(text: Binding(
                get: {
                    options.filter { !["forwardagent", "serveraliveinterval", "stricthostkeychecking"].contains($0.key.lowercased()) }
                        .map { "\($0.key) \($0.value)" }.joined(separator: "\n")
                },
                set: { text in
                    model.updateEditor { state in
                        let fixed = state.draft.additionalOptions.filter { ["forwardagent", "serveraliveinterval", "stricthostkeychecking"].contains($0.key.lowercased()) }
                        let parsed = text.split(separator: "\n").compactMap { SSHOption.parse(String($0)) }
                        state.draft.additionalOptions = fixed + parsed
                    }
                }
            ))
            .font(.mono(11.5))
            .frame(minHeight: 60)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.hairline))
        }
        Text("One option per line, e.g. `LocalForward 8080 localhost:80`. Options Jump doesn't know are kept exactly as written.")
            .font(.system(size: 11)).foregroundStyle(Color.jInk2)
    }

    private func value(_ key: String, in options: [SSHOption]) -> String? {
        options.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
    }

    private func set(_ key: String, _ value: String?) {
        model.updateEditor { state in
            if let index = state.draft.additionalOptions.firstIndex(where: { $0.key.caseInsensitiveCompare(key) == .orderedSame }) {
                if let value { state.draft.additionalOptions[index].value = value } else { state.draft.additionalOptions.remove(at: index) }
            } else if let value {
                state.draft.additionalOptions.append(SSHOption(key: key, value: value))
            }
        }
    }
}

struct FormSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: title)
            content
        }
    }
}

struct FormRow<Content: View>: View {
    let label: String
    var error: String?
    var warning: String?
    @ViewBuilder var content: Content

    init(_ label: String, error: String? = nil, warning: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.error = error
        self.warning = warning
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(label).foregroundStyle(Color.jInk2).frame(width: 96, alignment: .trailing)
                HStack(spacing: 6) { content }
            }
            if let message = error ?? warning {
                Text(message)
                    .font(.system(size: 11.5))
                    .foregroundStyle(error != nil ? Color.jErr : Color.orange)
                    .padding(.leading, 106)
            }
        }
    }
}

struct DiffLine: Hashable {
    let sign: Character
    let text: String

    static func lines(old: [String], new: [String]) -> [DiffLine] {
        guard !old.isEmpty else { return new.map { DiffLine(sign: "+", text: $0) } }
        let diff = new.difference(from: old)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in diff {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var out: [DiffLine] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count, removed.contains(i) { out.append(DiffLine(sign: "-", text: old[i])); i += 1; continue }
            if j < new.count, inserted.contains(j) { out.append(DiffLine(sign: "+", text: new[j])); j += 1; continue }
            if j < new.count { out.append(DiffLine(sign: " ", text: new[j])) }
            i += 1
            j += 1
        }
        return out
    }
}

struct PreviewBox: View {
    let diff: [DiffLine]
    let file: String
    let line: Int
    let isNew: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(isNew ? "Appends to \(file)" : "Changes to \(file) · line \(line)")
                .font(.system(size: 12))
                .foregroundStyle(Color.jInk2)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            Divider()
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(diff.enumerated()), id: \.offset) { _, line in
                    ConfigLineView(sign: line.sign, text: line.text)
                }
            }
            .padding(.vertical, 8)
            .textSelection(.enabled)
            if !isNew && !diff.contains(where: { $0.sign != " " }) {
                Text("No changes yet.").font(.system(size: 11.5)).foregroundStyle(Color.jInk2).padding(.horizontal, 10).padding(.bottom, 8)
            }
        }
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.hairline))
    }
}

struct ConfigLineView: View {
    let sign: Character
    let text: String
    var highlighted = false

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let tint: Color? = sign == "-" ? .red : sign == "+" ? .green : nil
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(sign == " " ? " " : String(sign)).foregroundStyle(tint ?? Color.jInk2).frame(width: 8)
            if trimmed.hasPrefix("#") || trimmed.isEmpty {
                Text(text).foregroundStyle(tint ?? Color.jInk2)
            } else {
                let indent = String(text.prefix { $0 == " " || $0 == "\t" })
                let key = trimmed.split(separator: " ", maxSplits: 1).first.map(String.init) ?? trimmed
                let rest = trimmed.dropFirst(key.count)
                (Text(indent + key).foregroundColor(tint ?? .accentColor) + Text(String(rest)).foregroundColor(tint ?? .primary))
            }
            Spacer(minLength: 0)
        }
        .font(.mono(11.5))
        .padding(.horizontal, 10)
        .padding(.vertical, 0.5)
        .background(sign == "-" ? Color.removedBackground : sign == "+" ? Color.addedBackground : (highlighted ? Color.jAcc.opacity(0.1) : Color.clear))
    }
}
