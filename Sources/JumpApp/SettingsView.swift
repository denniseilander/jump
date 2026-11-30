import AppKit
import JumpCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage("settings.tab", store: Settings.defaults) private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            SSHSettings().tabItem { Label("SSH Config", systemImage: "doc.text") }.tag("ssh")
            CLISettings().tabItem { Label("CLI", systemImage: "terminal") }.tag("cli")
            CommandSettings().tabItem { Label("Commands", systemImage: "chevron.left.forwardslash.chevron.right") }.tag("commands")
            SearchSettings().tabItem { Label("Search", systemImage: "magnifyingglass") }.tag("search")
            HistorySettings().tabItem { Label("History", systemImage: "list.bullet") }.tag("history")
            BackupSettings().tabItem { Label("Backup", systemImage: "arrow.up.arrow.down") }.tag("backup")
        }
        .frame(width: 640, height: 440)
    }
}

struct CommandSettings: View {
    @AppStorage("commands.custom", store: Settings.defaults) private var custom = ""

    var body: some View {
        Form {
            Section("Your own commands") {
                TextEditor(text: $custom)
                    .font(.mono(12))
                    .frame(minHeight: 140)
                Text("One per line: `Name: command`. `{alias}` becomes the connection, `{Field}` asks for a value, `{Field=default}` fills one in. E.g. `DB dump: ssh {alias} mysqldump {Database} > {Save to=~/dump.sql}`")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Built in") {
                ForEach(CommandTemplate.builtIn) { template in
                    LabeledContent(template.name) { Text(template.template).font(.mono(11.5)).textSelection(.enabled) }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct GeneralSettings: View {
    @AppStorage("terminal.app", store: Settings.defaults) private var terminal = TerminalChoice.current.rawValue
    @AppStorage("terminal.sessions", store: Settings.defaults) private var sessions = "tab"
    @AppStorage("terminal.custom", store: Settings.defaults) private var custom = "open -a Terminal"
    @AppStorage("appearance", store: Settings.defaults) private var appearance = "system"
    @AppStorage("ssh.precheckSeconds", store: Settings.defaults) private var precheck = 3.0
    @AppStorage("appIcon", store: Settings.defaults) private var appIcon = AppIconChoice.blue.rawValue
    @AppStorage("menuBar.show", store: Settings.defaults) private var showMenuBar = true
    @State private var hotKey = HotKey.current
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Form {
            Picker("Open connections in", selection: $terminal) {
                ForEach(TerminalChoice.allCases) { choice in
                    Text(choice.name + (choice.isInstalled ? "" : " (not installed)")).tag(choice.rawValue)
                }
            }
            if terminal == TerminalChoice.iterm.rawValue || terminal == TerminalChoice.warp.rawValue {
                Picker("New sessions open as", selection: $sessions) {
                    Text("New tab").tag("tab")
                    Text("New window").tag("window")
                }
            }
            if terminal == TerminalChoice.custom.rawValue {
                TextField("Command", text: $custom, prompt: Text("wezterm start -- ssh {alias}"))
                Text("`{alias}` is replaced by the quoted Host alias. Runs through /bin/sh.").font(.caption).foregroundStyle(.secondary)
            }
            Picker(selection: $precheck) {
                Text("Off").tag(0.0)
                Text("2 seconds").tag(2.0)
                Text("3 seconds").tag(3.0)
                Text("5 seconds").tag(5.0)
            } label: {
                Text("Check the host is reachable first")
                Text("Shows “not reachable — VPN off?” instead of a silent wait")
            }
            LabeledContent("Quick Jump shortcut") {
                HStack {
                    Text(recording ? "Press keys…" : hotKey.display)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(recording ? Color.accentColor : Color.hairline))
                    Button(recording ? "Cancel" : "Record…") { recording ? stopRecording() : startRecording() }
                        .buttonStyle(.jLink)
                }
            }
            Text("Works from any app.").font(.caption).foregroundStyle(.secondary)
            Toggle(isOn: $showMenuBar) {
                Text("Show in menu bar")
                Text("Favourites, Quick Jump and your tunnels, also when the window is closed")
            }
            OpenAtLoginToggle()
            Picker("Appearance", selection: $appearance) {
                Text("Match System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .onChange(of: appearance) { _, value in applyAppearance(value) }
            LabeledContent("App icon") {
                HStack(spacing: 14) {
                    ForEach(AppIconChoice.allCases) { choice in
                        Button { appIcon = choice.rawValue } label: {
                            VStack(spacing: 4) {
                                Image(nsImage: choice.image ?? NSImage())
                                    .resizable()
                                    .frame(width: 52, height: 52)
                                    .padding(3)
                                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(appIcon == choice.rawValue ? Color.accentColor : .clear, lineWidth: 2.5))
                                Text(choice.title).font(.system(size: 11)).foregroundStyle(appIcon == choice.rawValue ? .primary : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .onChange(of: appIcon) { _, value in AppIconChoice(rawValue: value)?.apply() }
        }
        .formStyle(.grouped)
        .onAppear { applyAppearance(appearance) }
        .onDisappear(perform: stopRecording)
    }

    private func startRecording() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stopRecording(); return nil }
            if let key = HotKey(event: event) {
                hotKey = key
                key.save()
                HotKeyCenter.shared.register(key)
                stopRecording()
                return nil
            }
            return event
        }
    }

    private func stopRecording() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

enum AppIconChoice: String, CaseIterable, Identifiable {
    case blue, glass, flat

    var id: String { rawValue }

    var title: String {
        switch self {
        case .blue: "Blue"
        case .glass: "Glass"
        case .flat: "Flat"
        }
    }

    var image: NSImage? {
        let name = self == .blue ? "AppIcon" : "AppIcon-\(title)"
        return Bundle.main.url(forResource: name, withExtension: "png").flatMap(NSImage.init(contentsOf:))
    }

    static var current: AppIconChoice {
        AppIconChoice(rawValue: Settings.defaults.string(forKey: "appIcon") ?? "") ?? .blue
    }

    func apply() {
        NSApp.applicationIconImage = self == .blue ? nil : image
    }
}

func applyAppearance(_ value: String) {
    NSApp.appearance = value == "light" ? NSAppearance(named: .aqua) : value == "dark" ? NSAppearance(named: .darkAqua) : nil
}

struct SSHSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("ssh.defaultIdentity", store: Settings.defaults) private var defaultIdentity = "~/.ssh/id_ed25519"
    @AppStorage("ssh.writeShortCodes", store: Settings.defaults) private var writeShortCodes = true
    @AppStorage("ssh.watch", store: Settings.defaults) private var watch = true
    @AppStorage("jumpConfPath", store: Settings.defaults) private var confPath = ""

    var body: some View {
        let paths = model.store.paths
        Form {
            LabeledContent {
                if model.includeOK {
                    Label("Includes config.d/*.conf", systemImage: "checkmark").foregroundStyle(.green)
                } else {
                    Button("Add Include…") { model.addInclude() }
                }
            } label: {
                Text("SSH config")
                Text(paths.abbreviate(paths.sshConfig)).font(.mono(11))
            }
            LabeledContent {
                Button("Change…") { chooseFile() }
            } label: {
                Text("Jump-managed file")
                Text(paths.abbreviate(paths.jumpConf)).font(.mono(11))
            }
            Picker("Default identity", selection: $defaultIdentity) {
                ForEach(Array(Set(model.identities.map(\.path) + [defaultIdentity])).sorted(), id: \.self) { Text($0).tag($0) }
            }
            Toggle(isOn: $writeShortCodes) {
                Text("Write app= for short codes")
                Text("Keeps older CLI versions working")
            }
            .onChange(of: writeShortCodes) { _, _ in model.applyWriterSettings() }
            Toggle(isOn: $watch) {
                Text("Watch for external changes")
                Text("Never overwrite edits made outside Jump without asking")
            }
            HStack {
                Button("Show raw jump.conf…") { model.sheet = .rawConfig(highlight: nil) }
                Button("Import from SSH config…") { model.go(.importSSH) }
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFile() {
        let panel = NSSavePanel()
        panel.directoryURL = model.store.paths.jumpConf.deletingLastPathComponent()
        panel.nameFieldStringValue = model.store.paths.jumpConf.lastPathComponent
        panel.showsHiddenFiles = true
        panel.message = "Jump reads and writes this file. Restart Jump after changing it."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        confPath = model.store.paths.abbreviate(url)
        model.show("Restart Jump to use \(confPath)")
    }
}

struct CLISettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let cli = model.cli
        Form {
            Section {
                LabeledContent("Status") {
                    HStack(spacing: 6) {
                        Circle().fill(cli.state == .working ? Color.green : cli.state == .missing ? Color.red : Color.orange).frame(width: 7, height: 7)
                        Text(statusText(cli))
                    }
                }
                LabeledContent("Installed", value: cli.path ?? "—")
                LabeledContent("Version", value: cli.version.map { $0 == jumpVersion ? "\($0) · matches app" : "\($0) · app is \(jumpVersion)" } ?? (cli.state == .legacy ? "pre-1.0 (no version)" : "—"))
                LabeledContent("Data", value: "Reads the same \(model.store.paths.abbreviate(model.store.paths.jumpConf))")
            }
            Section {
                HStack {
                    Button("Check Again") { model.refreshCLI() }
                    Button(cli.state == .missing ? "Install…" : "Repair / Reinstall…") { install() }
                        .disabled(CLIStatus.bundledCLI == nil)
                }
                if cli.state == .legacy {
                    Text("\(cli.path ?? "jump") is an older jump binary. Reinstalling replaces it with a link to the CLI inside Jump SSH.app (asks for your password).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Commands · click to copy") {
                ForEach(["jump acme web prod", "jump list", "jump show acme-web-prod", "jump edit acme-web-prod", "jump add", "jump doctor"], id: \.self) { command in
                    Button { model.copy(command) } label: {
                        HStack { Text("$").foregroundStyle(.secondary); Text(command) }.font(.mono(12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshCLI() }
    }

    private func statusText(_ cli: CLIStatus) -> String {
        switch cli.state {
        case .working: "Working"
        case .differentVersion: "Different version"
        case .legacy: "Legacy CLI"
        case .missing: "Not installed"
        }
    }

    private func install() {
        do {
            try CLIStatus.install()
            model.refreshCLI()
            model.show("Installed jump at /usr/local/bin/jump")
        } catch {
            model.show(error.localizedDescription, error: true)
        }
    }
}

struct SearchSettings: View {
    @AppStorage("search.matchHosts", store: Settings.defaults) private var hosts = true
    @AppStorage("search.matchDescriptions", store: Settings.defaults) private var descriptions = true
    @AppStorage("search.showCloseMatches", store: Settings.defaults) private var close = true

    var body: some View {
        Form {
            Text("Search is deterministic: every term must match a short code, client, environment, role, tag, or one of their aliases. These options widen what counts as a match — the CLI uses the same settings.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Toggle("Match host names, IPs and users", isOn: $hosts)
            Toggle("Match descriptions", isOn: $descriptions)
            Toggle(isOn: $close) {
                Text("Show close matches")
                Text("Results missing one term are listed below exact matches")
            }
        }
        .formStyle(.grouped)
    }
}

struct HistorySettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("history.keep", store: Settings.defaults) private var keep = true
    @AppStorage("history.retentionDays", store: Settings.defaults) private var days = 90

    var body: some View {
        Form {
            Toggle(isOn: $keep) {
                Text("Keep connection history")
                Text("Only the Host alias, time and source (app, Quick Jump, CLI). Stored on this Mac.")
            }
            Picker("Keep for", selection: $days) {
                Text("30 days").tag(30)
                Text("90 days").tag(90)
                Text("1 year").tag(365)
            }
            .disabled(!keep)
            LabeledContent("Entries", value: "\(model.history.count) · max 250")
            Button("Clear History…", role: .destructive) { model.clearHistory() }
        }
        .formStyle(.grouped)
    }
}

struct BackupSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("backup.enabled", store: Settings.defaults) private var enabled = true
    @AppStorage("backup.keep", store: Settings.defaults) private var keep = 10
    @State private var restoreTarget: URL?

    var body: some View {
        let backups = model.store.backupFiles
        Form {
            Toggle(isOn: $enabled) {
                Text("Back up before every write")
                Text(model.store.paths.abbreviate(model.store.paths.backups)).font(.mono(11))
            }
            .onChange(of: enabled) { _, _ in model.applyWriterSettings() }
            Picker("Keep", selection: $keep) {
                Text("Last 5 backups").tag(5)
                Text("Last 10 backups").tag(10)
                Text("Last 50 backups").tag(50)
            }
            .onChange(of: keep) { _, _ in model.applyWriterSettings() }
            LabeledContent("Latest backup") {
                HStack {
                    Text(backups.first.flatMap { (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate }
                        .map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "None yet")
                        .foregroundStyle(.secondary)
                    Menu("Restore…") {
                        ForEach(backups.prefix(20), id: \.self) { url in
                            Button(url.lastPathComponent) { restoreTarget = url }
                        }
                    }
                    .fixedSize()
                    .disabled(backups.isEmpty)
                }
            }
            Section("Import & export") {
                HStack {
                    Button("Import from SSH config…") { model.go(.importSSH) }
                    Button("Export as ssh_config…") { export(model.store.document.serialized(), name: "jump.conf") }
                    Button("Export clients, envs & tags (JSON)…") {
                        if let data = try? model.catalog.encoded() { export(String(decoding: data, as: UTF8.self), name: "catalog.json") }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Restore \(restoreTarget?.lastPathComponent ?? "")?", isPresented: Binding(get: { restoreTarget != nil }, set: { if !$0 { restoreTarget = nil } })) {
            Button("Restore", role: .destructive) { if let restoreTarget { model.restore(restoreTarget) } }
        } message: {
            Text("The current jump.conf is backed up first, then replaced.")
        }
    }

    private func export(_ text: String, name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            model.show("Exported \(url.lastPathComponent)")
        } catch {
            model.show(error.localizedDescription, error: true)
        }
    }
}

struct OpenAtLoginToggle: View {
    @State private var status = SMAppService.mainApp.status
    @State private var error: String?

    var body: some View {
        Toggle(isOn: Binding(get: { status == .enabled || status == .requiresApproval }, set: set)) {
            Text("Open at login")
            if status == .requiresApproval {
                Text("Allow \(Settings.appName) under System Settings › General › Login Items")
            } else if let error {
                Text(error).foregroundStyle(Color.jErr)
            }
        }
        if status == .requiresApproval {
            Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }.buttonStyle(.jLink)
        }
    }

    private func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        status = SMAppService.mainApp.status
    }
}
