import AppKit
import Carbon.HIToolbox
import JumpCore

final class FileWatcher {
    private var sources: [DispatchSourceFileSystemObject] = []
    private let url: URL
    private let onChange: () -> Void

    init(url: URL, onChange: @escaping () -> Void) {
        self.url = url
        self.onChange = onChange
        arm()
    }

    private func arm() {
        sources.forEach { $0.cancel() }
        sources = []
        for (path, mask) in [(url.deletingLastPathComponent().path(percentEncoded: false), DispatchSource.FileSystemEvent.write),
                             (url.path(percentEncoded: false), [.write, .delete, .rename, .extend] as DispatchSource.FileSystemEvent)] {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: mask, queue: .main)
            source.setEventHandler { [weak self] in
                guard let self else { return }
                if source.data.contains(.delete) || source.data.contains(.rename) || path != self.url.path(percentEncoded: false) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.arm() }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.onChange() }
            }
            source.setCancelHandler { close(fd) }
            source.resume()
            sources.append(source)
        }
    }

    deinit { sources.forEach { $0.cancel() } }
}

protocol TerminalAdapter {
    func openSSH(hostAlias: String) async throws
    func runShell(_ command: String) async throws
}

struct TerminalError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
}

func appleScriptString(_ value: String) -> String {
    value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
}

func run(_ executable: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(filePath: executable)
    process.arguments = arguments
    let pipe = Pipe()
    process.standardError = pipe
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        let message = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        throw TerminalError(message: message.isEmpty ? "\(executable) exited with \(process.terminationStatus)" : message.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

struct AppleScriptTerminal: TerminalAdapter {
    var runsInShell = true
    let script: (String) -> String

    func openSSH(hostAlias: String) async throws {
        try run("/usr/bin/osascript", ["-e", script((["ssh"] + Settings.sshArguments(hostAlias: hostAlias).map(shellQuote)).joined(separator: " "))])
    }

    func runShell(_ command: String) async throws {
        let line = runsInShell ? command : interactiveShell(command).map(shellQuote).joined(separator: " ")
        try run("/usr/bin/osascript", ["-e", script(line)])
    }
}

func interactiveShell(_ command: String) -> [String] {
    let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
    return [shell, "-lc", "\(command); exec \(shellQuote(shell)) -l"]
}

struct WarpTerminal: TerminalAdapter {
    let newWindow: Bool

    func openSSH(hostAlias: String) async throws {
        try await runShell((["ssh"] + Settings.sshArguments(hostAlias: hostAlias).map(shellQuote)).joined(separator: " "), title: hostAlias)
    }

    func runShell(_ command: String) async throws {
        try await runShell(command, title: "command")
    }

    func runShell(_ command: String, title: String) async throws {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".warp/tab_configs")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "jump"
        func toml(_ value: String) -> String {
            "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let config = """
        name = \(toml("Jump · " + title))

        [[panes]]
        id = "main"
        type = "terminal"
        commands = [\(toml(command))]

        """
        try config.write(to: dir.appending(path: "\(name).toml"), atomically: true, encoding: .utf8)
        guard let url = URL(string: "warp://tab_config/\(name)\(newWindow ? "?new_window=true" : "")") else { return }
        let opened = await MainActor.run { NSWorkspace.shared.open(url) }
        if !opened { throw TerminalError(message: "Warp did not accept \(url.absoluteString)") }
    }
}

struct OpenArgsTerminal: TerminalAdapter {
    let bundleID: String
    let arguments: ([String]) -> [String]

    func openSSH(hostAlias: String) async throws {
        try open(["ssh"] + Settings.sshArguments(hostAlias: hostAlias))
    }

    func runShell(_ command: String) async throws {
        try open(interactiveShell(command))
    }

    private func open(_ argv: [String]) throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            throw TerminalError(message: "\(bundleID) is not installed")
        }
        try run("/usr/bin/open", ["-na", app.path(percentEncoded: false), "--args"] + arguments(argv))
    }
}

struct CustomTerminal: TerminalAdapter {
    let template: String

    func openSSH(hostAlias: String) async throws {
        let command = template.replacingOccurrences(of: "{alias}", with: shellQuote(hostAlias))
        try run("/bin/sh", ["-c", command])
    }

    func runShell(_ command: String) async throws {
        throw TerminalError(message: "A custom terminal command can only open ssh. Copy the command instead.")
    }
}

enum TerminalChoice: String, CaseIterable, Identifiable {
    case warp = "Warp"
    case terminal = "Terminal"
    case iterm = "iTerm2"
    case ghostty = "Ghostty"
    case wezterm = "WezTerm"
    case custom = "Custom command"

    var id: String { rawValue }
    var name: String { rawValue }

    var bundleID: String? {
        switch self {
        case .warp: "dev.warp.Warp-Stable"
        case .terminal: "com.apple.Terminal"
        case .iterm: "com.googlecode.iterm2"
        case .ghostty: "com.mitchellh.ghostty"
        case .wezterm: "com.github.wez.wezterm"
        case .custom: nil
        }
    }

    var isInstalled: Bool {
        guard let bundleID else { return true }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    static var current: TerminalChoice {
        if let raw = Settings.defaults.string(forKey: "terminal.app"), let choice = TerminalChoice(rawValue: raw) { return choice }
        return TerminalChoice.warp.isInstalled ? .warp : .terminal
    }

    var adapter: TerminalAdapter {
        let newWindow = Settings.defaults.string(forKey: "terminal.sessions") == "window"
        switch self {
        case .warp:
            return WarpTerminal(newWindow: newWindow)
        case .terminal:
            return AppleScriptTerminal { command in
                "tell application \"Terminal\"\nactivate\ndo script \"\(appleScriptString(command))\"\nend tell"
            }
        case .iterm:
            return AppleScriptTerminal(runsInShell: false) { command in
                let escaped = appleScriptString(command)
                return """
                tell application "iTerm2"
                activate
                if (count of windows) = 0 or \(newWindow) then
                create window with default profile command "\(escaped)"
                else
                tell current window to create tab with default profile command "\(escaped)"
                end if
                end tell
                """
            }
        case .ghostty:
            return OpenArgsTerminal(bundleID: bundleID!) { ["-e"] + $0 }
        case .wezterm:
            return OpenArgsTerminal(bundleID: bundleID!) { ["start", "--"] + $0 }
        case .custom:
            return CustomTerminal(template: Settings.defaults.string(forKey: "terminal.custom") ?? "open -a Terminal")
        }
    }
}

struct CLIStatus: Equatable {
    enum State: Equatable { case working, differentVersion, legacy, missing }

    let state: State
    let path: String?
    let version: String?
    let readsSameConfig: Bool

    static let candidates = ["/usr/local/bin/jump", "/opt/homebrew/bin/jump", NSHomeDirectory() + "/.local/bin/jump", NSHomeDirectory() + "/bin/jump"]

    static func detect() -> CLIStatus {
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return CLIStatus(state: .missing, path: nil, version: nil, readsSameConfig: false)
        }
        let output = capture(path, ["--version"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let output, output.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil else {
            return CLIStatus(state: .legacy, path: path, version: nil, readsSameConfig: true)
        }
        return CLIStatus(state: output == jumpVersion ? .working : .differentVersion, path: path, version: output, readsSameConfig: true)
    }

    static func capture(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = Pipe()
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let deadline = Date().addingTimeInterval(2)
        while process.isRunning, Date() < deadline { usleep(20_000) }
        if process.isRunning { process.terminate(); return nil }
        return String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)
    }

    static var bundledCLI: URL? {
        let inBundle = Bundle.main.bundleURL.appending(path: "Contents/Resources/jump")
        if FileManager.default.isExecutableFile(atPath: inBundle.path(percentEncoded: false)) { return inBundle }
        let sibling = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "jump")
        return sibling.flatMap { FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false)) ? $0 : nil }
    }

    static func install(to path: String = "/usr/local/bin/jump") throws {
        guard let source = bundledCLI else { throw TerminalError(message: "This build of Jump SSH.app does not contain the jump CLI") }
        let script = "do shell script \"mkdir -p /usr/local/bin && ln -sf \(shellQuote(source.path(percentEncoded: false))) \(shellQuote(path))\" with administrator privileges"
        try run("/usr/bin/osascript", ["-e", script])
    }
}

struct HotKey: Equatable, Codable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let `default` = HotKey(keyCode: UInt32(kVK_Space), modifiers: Settings.isDevBuild ? UInt32(optionKey | controlKey) : UInt32(optionKey))

    static var current: HotKey {
        guard let data = Settings.defaults.data(forKey: "launcher.hotkey"), let key = try? JSONDecoder().decode(HotKey.self, from: data) else { return .default }
        return key
    }

    func save() {
        Settings.defaults.set(try? JSONEncoder().encode(self), forKey: "launcher.hotkey")
    }

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        guard carbon != 0 && carbon != UInt32(shiftKey) else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: carbon)
    }

    var display: String {
        var out = ""
        if modifiers & UInt32(controlKey) != 0 { out += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { out += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { out += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { out += "⌘" }
        return out + " " + Self.keyName(keyCode)
    }

    static func keyName(_ code: UInt32) -> String {
        switch Int(code) {
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Tab: return "Tab"
        case kVK_Escape: return "Esc"
        default:
            guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
                  let layoutData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "#\(code)" }
            let data = Unmanaged<CFData>.fromOpaque(layoutData).takeUnretainedValue() as Data
            var deadKeys: UInt32 = 0
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            let status = data.withUnsafeBytes { raw -> OSStatus in
                UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                               UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &chars)
            }
            return status == noErr ? String(utf16CodeUnits: chars, count: length).uppercased() : "#\(code)"
        }
    }
}

final class HotKeyCenter {
    static let shared = HotKeyCenter()
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var action: (() -> Void)?

    func register(_ key: HotKey) {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKeyCenter.shared.action?() }
                return noErr
            }, 1, &spec, nil, &handler)
        }
        let id = EventHotKeyID(signature: OSType(0x4A554D50), id: 1)
        RegisterEventHotKey(key.keyCode, key.modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }
}
