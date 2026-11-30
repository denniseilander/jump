import AppKit
import JumpCore
import SwiftUI

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LauncherController {
    private let panel: LauncherPanel
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        panel = LauncherPanel(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 460),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered,
            defer: true
        )
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: LauncherView().environment(model))
        host.sizingOptions = []
        panel.contentView = host
        observe()
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.launcherVisible = false }
        }
    }

    private func observe() {
        withObservationTracking {
            _ = model.launcherVisible
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.model.launcherVisible ? self.show() : self.hide()
                self.observe()
            }
        }
    }

    private func show() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.maxY - frame.height * 0.22 - panel.frame.height))
        }
        NotificationCenter.default.post(name: .launcherWillShow, object: nil)
        panel.makeKeyAndOrderFront(nil)
    }

    private func hide() {
        panel.orderOut(nil)
    }
}

extension Notification.Name {
    static let launcherWillShow = Notification.Name("JumpLauncherWillShow")
}

struct LauncherView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused: Bool

    var body: some View {
        let outcome = model.search(query)
        let items = query.isEmpty ? model.recentConnections.prefix(8).map { JumpSearchResult(connection: $0) } : outcome.matches + outcome.closeMatches
        let closeStart = query.isEmpty ? Int.max : outcome.matches.count
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 28, height: 28)
                    TextField("Jump to… acme web prod", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 20))
                        .focused($focused)
                        .onSubmit { activate(items) }
                    Text(query.isEmpty ? "Recent" : "\(outcome.matches.count) match\(outcome.matches.count == 1 ? "" : "es")" + (outcome.closeMatches.isEmpty ? "" : " · \(outcome.closeMatches.count) close"))
                        .font(.system(size: 11.5)).foregroundStyle(Color.jInk2)
                }
                if !outcome.tokenExplanations.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(outcome.tokenExplanations, id: \.self) { part in
                            Text("\(part.token) \(part.isExact ? "=" : "≈") \(part.value)")
                                .font(.system(size: 11.5))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Color.chip, in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                            if offset == closeStart {
                                Text("Close matches").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.jInk2).padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
                            }
                            row(item, selected: offset == index, close: offset >= closeStart)
                                .id(offset)
                                .onTapGesture { index = offset; activate(items) }
                        }
                        if items.isEmpty {
                            Text(query.isEmpty ? "Type a client code, role or environment." : "Nothing matches “\(query)”.")
                                .foregroundStyle(Color.jInk2)
                                .frame(maxWidth: .infinity)
                                .padding(30)
                        }
                    }
                    .padding(6)
                }
                .onChange(of: index) { _, value in proxy.scrollTo(value) }
            }
            .frame(maxHeight: .infinity)
            Divider()
            HStack(spacing: 14) {
                hint("↑↓", "Move")
                hint("↩", TerminalChoice.current == .custom ? "Connect" : "Connect in \(TerminalChoice.current.name)")
                hint("⌘C", "Copy command")
                hint("⇧⌘C", "user@host")
                hint("⌘E", "Edit")
                Spacer()
                hint("⌘↩", "Show in Jump")
            }
            .font(.system(size: 11))
            .foregroundStyle(Color.jInk2)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
        }
        .frame(width: 660, height: 460)
        .foregroundStyle(Color.jInk)
        .font(.system(size: 13))
        .background(Color.jPop, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.jLine2))
        .onChange(of: query) { _, _ in index = 0 }
        .onReceive(NotificationCenter.default.publisher(for: .launcherWillShow)) { _ in
            query = ""
            index = 0
            focused = true
        }
        .onAppear { focused = true }
        .onKeyPress(.upArrow) { index = max(0, index - 1); return .handled }
        .onKeyPress(.downArrow) { index = min(max(items.count - 1, 0), index + 1); return .handled }
        .onKeyPress(.escape) { model.launcherVisible = false; return .handled }
        .onKeyPress(phases: .down) { press in
            guard press.modifiers.contains(.command), items.indices.contains(index) else { return .ignored }
            let connection = items[index].connection
            switch press.key {
            case "c":
                model.copy(press.modifiers.contains(.shift) ? connection.userAtHost : connection.sshCommand)
                model.launcherVisible = false
                return .handled
            case "e":
                model.reveal(connection)
                model.startEdit(connection)
                return .handled
            case .return:
                model.reveal(connection)
                return .handled
            default:
                return .ignored
            }
        }
    }

    private func activate(_ items: [JumpSearchResult]) {
        guard items.indices.contains(index) else { return }
        model.connect(items[index].connection, source: .launcher)
    }

    private func hint(_ key: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Text(key).fontWeight(.semibold)
            Text(text)
        }
    }

    private func row(_ result: JumpSearchResult, selected: Bool, close: Bool) -> some View {
        let connection = result.connection
        let client = model.client(for: connection)
        let env = model.environment(for: connection)
        return HStack(spacing: 12) {
            ClientBadge(client: client, code: connection.shortCode)
            RoundedRectangle(cornerRadius: 2).fill(Color.environment(env)).frame(width: 3, height: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("\(connection.resolvedRole) · \(env?.name ?? connection.environmentCode ?? "")").fontWeight(.semibold)
                    Text(client?.name ?? connection.clientName ?? "").foregroundStyle(selected ? .white.opacity(0.85) : Color.jInk2)
                    if model.favorites.contains(connection.id) { Image(systemName: "star.fill").foregroundStyle(Color.favorite).font(.system(size: 10)) }
                }
                Text("\(connection.hostAlias)  ·  \(connection.userAtHost)").font(.mono(11.5)).foregroundStyle(selected ? .white.opacity(0.85) : Color.jInk2)
            }
            Spacer()
            if close {
                Text("missing \(result.missing.joined(separator: ", "))").font(.system(size: 11)).foregroundStyle(selected ? .white.opacity(0.85) : Color.jInk2)
            } else if selected {
                Image(systemName: "return")
            }
        }
        .foregroundStyle(selected ? .white : .primary)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(selected ? Color.jAcc : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}
