import AppKit
import JumpCore
import SwiftUI

struct ImportView: View {
    @Environment(AppModel.self) private var model
    @State private var step = Step.pick
    @State private var files: [URL] = []
    @State private var selected: Set<URL> = []
    @State private var scan: ImportScan?
    @State private var rows: [ImportCandidate] = []
    @State private var imported = 0

    enum Step { case pick, review, done }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch step {
                case .pick: pick
                case .review: review
                case .done: done
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            .padding(.bottom, 40)
            .frame(maxWidth: 1040, alignment: .leading)
        }
        .onAppear {
            files = ImportScanner.defaultFiles(paths: model.store.paths)
            selected = Set(files)
        }
    }

    private var pick: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Which files should Jump read?").font(.system(size: 15, weight: .semibold))
            VStack(spacing: 0) {
                ForEach(files, id: \.self) { file in
                    let preview = ImportScanner.scan(files: [file], store: model.store)
                    let isJump = file.standardizedFileURL == model.store.paths.jumpConf.standardizedFileURL
                    Toggle(isOn: Binding(get: { selected.contains(file) }, set: { if $0 { selected.insert(file) } else { selected.remove(file) } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(model.store.paths.abbreviate(file)).font(.mono(12.5))
                            Text(isJump
                                 ? "\(preview.candidates.count) entries · managed by Jump"
                                 : "\(preview.candidates.count) Host entries · not managed by Jump · stays untouched unless you enrich an entry")
                                .font(.system(size: 12)).foregroundStyle(Color.jInk2)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                }
                Button("Add another file…") { addFile() }
                    .buttonStyle(.jLink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.hairline))
            .frame(maxWidth: 640)
            Button("Scan files") { runScan() }
                .buttonStyle(.jPrimary)
                .disabled(selected.isEmpty)
        }
    }

    @ViewBuilder
    private var review: some View {
        if let scan {
            HStack(spacing: 8) {
                badge("\(scan.managed.count)", "already have Jump metadata", Color.chip)
                badge("\(rows.count)", "native entries without metadata", Color.jAcc.opacity(0.14))
                if !scan.duplicates.isEmpty { badge("\(scan.duplicates.count)", "possible duplicate\(scan.duplicates.count == 1 ? "" : "s")", Color.orange.opacity(0.16)) }
                if !scan.invalid.isEmpty { badge("\(scan.invalid.count)", "invalid entr\(scan.invalid.count == 1 ? "y" : "ies")", Color.jErr.opacity(0.12)) }
            }
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Add Jump metadata to native entries").fontWeight(.semibold)
                    Text("Jump moves each entry you include into \(model.store.paths.abbreviate(model.store.paths.jumpConf)) with a `# jump:` line above it. Host settings are kept exactly as they are; the original file is backed up first.")
                        .font(.system(size: 12)).foregroundStyle(Color.jInk2)
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                        GridRow {
                            Text("")
                            Text("Host entry")
                            Text("Client / project")
                            Text("Environment")
                            Text("Role")
                            Text("Tags")
                            Text("")
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.jInk2)
                        ForEach(rows.indices, id: \.self) { index in
                            importRow(index)
                        }
                    }
                    .padding(12)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.hairline))
                }
            }
            ForEach(scan.duplicates) { candidate in
                if case .duplicate(let twin) = candidate.kind {
                    notice(color: .orange, title: "Possible duplicate — skipped") {
                        Text("**\(candidate.alias)** points to the same host and user as **\(twin)** (\(candidate.connection.userAtHost)). Remove one of them by hand if it's a leftover.")
                    }
                }
            }
            ForEach(scan.invalid) { candidate in
                if case .invalid(let reason) = candidate.kind {
                    notice(color: .red, title: "Invalid entry — skipped") {
                        Text("**Host \(candidate.alias)** · \(model.store.paths.abbreviate(candidate.file)) line \(candidate.entry.line) — \(reason)")
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Back") { step = .pick }
                Spacer()
                let count = rows.filter { $0.include && !$0.clientName.isEmpty && !$0.environmentCode.isEmpty && !$0.role.isEmpty }.count
                Text("A backup of each file is written first.").font(.system(size: 12)).foregroundStyle(Color.jInk2)
                Button(count == 0 ? "Nothing to import" : "Import \(count) entr\(count == 1 ? "y" : "ies")") { runImport() }
                    .buttonStyle(.jPrimary)
                    .disabled(count == 0)
            }
            .padding(.top, 6)
        }
    }

    private func importRow(_ index: Int) -> some View {
        let row = rows[index]
        let ready = row.include && !row.clientName.isEmpty && !row.environmentCode.isEmpty && !row.role.isEmpty
        return GridRow {
            Toggle("", isOn: $rows[index].include).toggleStyle(.checkbox).labelsHidden()
            VStack(alignment: .leading, spacing: 2) {
                Text(row.alias).font(.mono(12))
                Text("\(row.connection.userAtHost) · \(row.hint)").font(.system(size: 11)).foregroundStyle(Color.jInk2).lineLimit(1)
            }
            .opacity(row.include ? 1 : 0.55)
            .frame(minWidth: 200, alignment: .leading)
            ComboField(placeholder: "Client…", text: $rows[index].clientName, options: model.catalog.clients.map(\.name))
                .frame(width: 170)
            Picker("", selection: $rows[index].environmentCode) {
                Text("—").tag("")
                ForEach(model.catalog.environments) { Text($0.name).tag($0.code) }
            }
            .labelsHidden()
            .frame(width: 120)
            TextField("Role…", text: $rows[index].role).jField().frame(width: 110)
            TextField("tags", text: $rows[index].tags).jField().frame(width: 120)
            Text(row.include ? (ready ? "Ready" : "Needs client, env and role") : "Left out")
                .font(.system(size: 12))
                .foregroundStyle(row.include ? (ready ? Color.jOk : Color.orange) : Color.jInk2)
        }
    }

    private var done: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundStyle(Color.jOk)
            Text("Imported \(imported) entr\(imported == 1 ? "y" : "ies")").font(.title3.bold())
            Text("Metadata was written and a backup kept. They're searchable in Jump and the CLI right away.")
                .foregroundStyle(Color.jInk2).multilineTextAlignment(.center)
            Button("Show connections") {
                if let first = model.sortedClients.first { model.openClient(first.id) }
            }
            .buttonStyle(.jPrimary)
        }
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    private func badge(_ count: String, _ text: String, _ color: Color) -> some View {
        (Text(count).bold() + Text(" " + text))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(color, in: RoundedRectangle(cornerRadius: 7))
    }

    private func notice<Content: View>(color: Color, title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).fontWeight(.semibold)
            content()
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(color.opacity(0.4)))
        }
    }

    private func addFile() {
        let panel = NSOpenPanel()
        panel.directoryURL = model.store.paths.home.appending(path: ".ssh")
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if !files.contains(url) { files.append(url) }
        selected.insert(url)
    }

    private func runScan() {
        let result = ImportScanner.scan(files: files.filter(selected.contains), store: model.store)
        scan = result
        rows = result.native
        step = .review
    }

    private func runImport() {
        do {
            imported = try model.store.importEntries(rows, clientCode: AppModel.suggestedCode(for:))
            model.reload()
            model.show("Imported \(imported) entries · metadata written")
            step = .done
        } catch StoreError.externallyModified {
            model.reload()
            model.show("jump.conf changed on disk — scan again", error: true)
            step = .pick
        } catch {
            model.show(error.localizedDescription, error: true)
        }
    }
}

struct ComboField: View {
    let placeholder: String
    @Binding var text: String
    let options: [String]

    var body: some View {
        HStack(spacing: 0) {
            TextField(placeholder, text: $text).jField()
            Menu {
                ForEach(options, id: \.self) { option in Button(option) { text = option } }
            } label: { EmptyView() }
                .menuStyle(.borderlessButton)
                .frame(width: 18)
        }
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Text("J")
                    .font(.system(size: 30, weight: .bold))
                    .frame(width: 64, height: 64)
                    .background(Color.primary, in: RoundedRectangle(cornerRadius: 15))
                    .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                VStack(alignment: .leading, spacing: 8) {
                    Text("Welcome to \(Settings.appName)").font(.system(size: 28, weight: .bold))
                    Text("Find, manage and open SSH connections. Jump keeps everything in plain OpenSSH config, so `ssh` keeps working without it — and `jump acme web prod` works in any terminal.")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.jInk2)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 12)], spacing: 12) {
                    card("Import SSH configuration", "Read ~/.ssh/config and config.d, keep Jump entries and enrich the rest.", "square.and.arrow.down") { model.go(.importSSH) }
                    card("Create first connection", "Start with a client, an environment and a role; Jump suggests the rest.", "plus.circle") {
                        if model.catalog.clients.isEmpty { model.newClient() } else { model.startNew() }
                    }
                    card("Install the CLI", model.cli.state == .missing ? "Add jump to /usr/local/bin so the terminal shares the same config." : "The jump CLI is installed at \(model.cli.path ?? "").", "terminal") {
                        Settings.defaults.set("cli", forKey: "settings.tab")
                        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                    }
                }
                if !model.includeOK {
                    HStack {
                        Text("Jump config is not included by OpenSSH.").fontWeight(.medium)
                        Spacer()
                        Button("Add Include") { model.addInclude() }
                        Button("Show Instructions") { model.sheet = .rawConfig(highlight: "include") }
                    }
                    .padding(12)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }
                Text("Jump writes to \(model.store.paths.abbreviate(model.store.paths.jumpConf)) and only touches ~/.ssh/config when you ask it to add the Include line.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.jInk2)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 64)
            .frame(maxWidth: 780)
            .frame(maxWidth: .infinity)
        }
    }

    private func card(_ title: String, _ text: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(Color.jAcc)
                Text(title).fontWeight(.semibold)
                Text(text).font(.system(size: 12)).foregroundStyle(Color.jInk2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.hairline))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
