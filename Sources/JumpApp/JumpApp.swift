import AppKit
import JumpCore
import SwiftUI

@main
struct JumpApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel
    @AppStorage("menuBar.show", store: Settings.defaults) private var showMenuBar = true

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        Window(Settings.appName, id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1400, height: 880)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Connection") { model.startNew() }.keyboardShortcut("n")
                Button("New Client or Project…") { model.newClient() }.keyboardShortcut("n", modifiers: [.command, .shift])
                Button("Edit Client…") { if let client = model.client(model.route.clientID) { model.editClient(client) } }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(model.route.clientID == nil)
            }
            CommandMenu("Connection") {
                Button("Quick Jump") { model.launcherVisible.toggle() }.keyboardShortcut("k")
                Divider()
                Button("Connect") { if let c = model.selection.flatMap(model.connection) { model.connect(c) } }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(model.selection == nil)
                Button("Edit") { if let c = model.selection.flatMap(model.connection) { model.startEdit(c) } }
                    .keyboardShortcut("e")
                    .disabled(model.selection == nil)
                Button("Duplicate") { if let c = model.selection.flatMap(model.connection) { model.duplicate(c) } }
                    .keyboardShortcut("d")
                    .disabled(model.selection == nil)
                Button("Copy SSH Command") { if let c = model.selection.flatMap(model.connection) { model.copy(c.sshCommand) } }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(model.selection == nil)
                Button("Toggle Favourite") { if let c = model.selection.flatMap(model.connection) { model.toggleFavorite(c) } }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(model.selection == nil)
                Divider()
                Button("Save") { model.saveEditor() }.keyboardShortcut("s").disabled(model.editor == nil)
                Button("Reload jump.conf") { model.reloadFromDisk() }.keyboardShortcut("r")
                Button("Show Raw jump.conf") { model.sheet = .rawConfig(highlight: nil) }
            }
        }

        Settings {
            SettingsView()
                .environment(model)
        }

        MenuBarExtra(isInserted: Binding(get: { showMenuBar }, set: { _ in })) {
            MenuBarContent()
                .environment(model)
        } label: {
            MenuBarLabel(active: model.tunnels.active.count)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var model: AppModel?
    private var launcher: LauncherController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        AppIconChoice.current.apply()
        applyAppearance(Settings.defaults.string(forKey: "appearance") ?? "system")
        DispatchQueue.main.async { Self.styleMainWindow() }
        guard let model = Self.model else { return }
        let launcher = LauncherController(model: model)
        self.launcher = launcher
        HotKeyCenter.shared.action = { [weak model] in
            Task { @MainActor in model?.launcherVisible.toggle() }
        }
        HotKeyCenter.shared.register(.current)
        NSApp.activate()
    }

    static func styleMainWindow() {
        for window in NSApp.windows where window.identifier?.rawValue.hasPrefix("main") == true {
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let tunnels = Self.model?.tunnels, !tunnels.active.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        let count = tunnels.active.count
        alert.messageText = count == 1 ? "Stop 1 tunnel and quit?" : "Stop \(count) tunnels and quit?"
        alert.informativeText = tunnels.active.map(\.title).joined(separator: ", ")
        alert.addButton(withTitle: "Stop and Quit")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        tunnels.stopAll()
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        Self.model?.tunnels.stopAll()
    }
}
