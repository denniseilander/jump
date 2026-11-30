import Foundation
import JumpCore

struct Picker {
    let store: JumpStore
    var query: String
    var title = "jump"

    enum Key { case char(Character), backspace, up, down, enter, cancel, clear, other }

    func run() -> JumpConnection? {
        let fd = open("/dev/tty", O_RDWR)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var original = termios()
        tcgetattr(fd, &original)
        var raw = original
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG | IEXTEN)
        raw.c_iflag &= ~tcflag_t(IXON | ICRNL)
        withUnsafeMutableBytes(of: &raw.c_cc) { cc in
            cc[Int(VMIN)] = 1
            cc[Int(VTIME)] = 0
        }
        tcsetattr(fd, TCSAFLUSH, &raw)
        write(fd, "\u{1B}[?1049h\u{1B}[?25l")
        defer {
            write(fd, "\u{1B}[?25h\u{1B}[?1049l")
            tcsetattr(fd, TCSAFLUSH, &original)
        }

        var text = query
        var index = 0
        while true {
            let items = results(for: text)
            index = min(index, max(items.count - 1, 0))
            render(fd: fd, text: text, items: items, index: index)
            switch readKey(fd) {
            case .char(let c): text.append(c); index = 0
            case .backspace: if !text.isEmpty { text.removeLast() }; index = 0
            case .clear: text = ""; index = 0
            case .up: index = max(0, index - 1)
            case .down: index = min(max(items.count - 1, 0), index + 1)
            case .enter: if items.indices.contains(index) { return items[index].connection }
            case .cancel: return nil
            case .other: break
            }
        }
    }

    func results(for text: String) -> [JumpSearchResult] {
        if text.trimmingCharacters(in: .whitespaces).isEmpty {
            var seen = Set<String>()
            let recent = store.history.compactMap { entry -> JumpConnection? in
                guard seen.insert(entry.connectionID).inserted else { return nil }
                return store.connection(id: entry.connectionID)
            }
            let rest = store.connections.filter { !seen.contains($0.id) }
            return (recent + rest).map { JumpSearchResult(connection: $0) }
        }
        let outcome = store.searchEngine.search(text, in: store.connections, favorites: store.favorites, lastUsed: store.lastUsed)
        return outcome.matches + outcome.closeMatches
    }

    private func render(fd: Int32, text: String, items: [JumpSearchResult], index: Int) {
        var size = winsize()
        ioctl(fd, TIOCGWINSZ, &size)
        let rows = max(Int(size.ws_row), 8), cols = max(Int(size.ws_col), 40)
        let visible = rows - 4
        let start = max(0, min(index - visible / 2, items.count - visible))
        var out = "\u{1B}[H\u{1B}[2J"
        out += "\u{1B}[1m\(title) ›\u{1B}[0m \(text)\u{1B}[2m▏\u{1B}[0m\r\n"
        out += "\u{1B}[2m" + String(repeating: "─", count: min(cols, 100)) + "\u{1B}[0m\r\n"
        for (offset, item) in items.enumerated().dropFirst(start).prefix(visible) {
            let c = item.connection
            let client = store.catalog.client(for: c)
            let env = store.catalog.environment(code: c.environmentCode)
            let code = (client?.code ?? c.shortCode ?? "").padding(toLength: 6, withPad: " ", startingAt: 0)
            let head = "\(c.resolvedRole) · \(env?.name ?? c.environmentCode ?? "—")"
            let tail = item.isFull ? "\(c.hostAlias)  \(c.userAtHost)" : "\(c.hostAlias)  missing \(item.missing.joined(separator: ", "))"
            var line = " \(code) \(head)  \(client?.name ?? c.clientName ?? "")  "
            let room = max(0, cols - line.count - 2)
            line += String(tail.prefix(room))
            if store.favorites.contains(c.id) { line = "★" + line.dropFirst() }
            if offset == index {
                out += "\u{1B}[7m" + line.padding(toLength: min(cols, max(line.count, 1)), withPad: " ", startingAt: 0) + "\u{1B}[0m\r\n"
            } else if !item.isFull {
                out += "\u{1B}[2m\(line)\u{1B}[0m\r\n"
            } else {
                out += line + "\r\n"
            }
        }
        if items.isEmpty { out += "\u{1B}[2m  Nothing matches “\(text)”\u{1B}[0m\r\n" }
        out += "\u{1B}[\(rows);1H\u{1B}[2m↑↓ move  ↩ connect  ⌃U clear  esc quit  · \(items.count) result\(items.count == 1 ? "" : "s")\u{1B}[0m"
        write(fd, out)
    }

    private func readKey(_ fd: Int32) -> Key {
        var byte: UInt8 = 0
        guard read(fd, &byte, 1) == 1 else { return .cancel }
        switch byte {
        case 3, 4: return .cancel
        case 13, 10: return .enter
        case 127, 8: return .backspace
        case 21: return .clear
        case 14: return .down
        case 16: return .up
        case 27:
            guard readable(fd, milliseconds: 40) else { return .cancel }
            var seq = [UInt8](repeating: 0, count: 2)
            _ = read(fd, &seq, 1)
            if readable(fd, milliseconds: 40) { _ = read(fd, &seq[1], 1) }
            if seq[0] == 91 {
                if seq[1] == 65 { return .up }
                if seq[1] == 66 { return .down }
            }
            return .other
        default:
            var bytes = [byte]
            let extra = byte >= 0xF0 ? 3 : byte >= 0xE0 ? 2 : byte >= 0xC0 ? 1 : 0
            if extra > 0 {
                var more = [UInt8](repeating: 0, count: extra)
                _ = read(fd, &more, extra)
                bytes += more
            }
            guard let string = String(bytes: bytes, encoding: .utf8), let character = string.first, !character.isNewline,
                  byte >= 32 else { return .other }
            return .char(character)
        }
    }

    private func readable(_ fd: Int32, milliseconds: Int) -> Bool {
        var set = fd_set()
        withUnsafeMutableBytes(of: &set) { $0.initializeMemory(as: UInt8.self, repeating: 0) }
        let index = Int(fd) / 32
        withUnsafeMutableBytes(of: &set.fds_bits) { bits in
            bits.bindMemory(to: Int32.self)[index] |= Int32(1 << (Int(fd) % 32))
        }
        var timeout = timeval(tv_sec: 0, tv_usec: Int32(milliseconds * 1000))
        return select(fd + 1, &set, nil, nil, &timeout) > 0
    }

    private func write(_ fd: Int32, _ string: String) {
        _ = string.withCString { Darwin.write(fd, $0, strlen($0)) }
    }
}
