import Foundation

public struct SSHOption: Hashable, Sendable, Codable {
    public var key: String
    public var value: String

    public init(key: String, value: String) {
        self.key = key
        self.value = value
    }

    public static func parse(_ line: String) -> SSHOption? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
        guard let separator = trimmed.firstIndex(where: { $0.isWhitespace || $0 == "=" }) else {
            return SSHOption(key: trimmed, value: "")
        }
        let key = String(trimmed[..<separator])
        var rest = trimmed[separator...].drop { $0.isWhitespace }
        if rest.first == "=" { rest = rest.dropFirst().drop { $0.isWhitespace } }
        return SSHOption(key: key, value: String(rest).trimmingCharacters(in: .whitespaces))
    }
}

public struct SSHConfigLine: Hashable, Sendable {
    public var raw: String?
    public var option: SSHOption?

    public init(raw: String) {
        self.raw = raw
        self.option = SSHOption.parse(raw)
    }

    init(option: SSHOption) {
        self.raw = nil
        self.option = option
    }
}

public struct HostEntry: Hashable, Sendable {
    public var metadata: JumpMetadata?
    public var metadataError: MetadataError?
    var metadataRaw: String?
    public private(set) var patterns: [String]
    var hostRaw: String?
    public var body: [SSHConfigLine]
    public internal(set) var line: Int

    public init(patterns: [String], metadata: JumpMetadata? = nil, options: [SSHOption] = []) {
        self.patterns = patterns
        self.metadata = metadata
        self.body = options.map(SSHConfigLine.init(option:))
        self.line = 0
    }

    public var alias: String { patterns.first ?? "" }
    public var isPattern: Bool { patterns.count != 1 || alias.contains { "*?!".contains($0) } }
    public var isManaged: Bool { metadata != nil || metadataError != nil }
    public var hasMetadataLine: Bool { metadata != nil || metadataRaw != nil }

    public var options: [SSHOption] { body.compactMap(\.option) }

    public func value(_ key: String) -> String? {
        options.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
    }

    public mutating func setAlias(_ alias: String) {
        guard alias != self.alias else { return }
        patterns = [alias]
        hostRaw = nil
    }

    public mutating func setMetadata(_ metadata: JumpMetadata?) {
        guard metadata != self.metadata || metadataError != nil else { return }
        self.metadata = metadata
        metadataError = nil
        metadataRaw = nil
    }

    public mutating func set(_ key: String, _ value: String?) {
        let matches = body.indices.filter { body[$0].option?.key.caseInsensitiveCompare(key) == .orderedSame }
        guard let value, !value.isEmpty else {
            for index in matches.reversed() { body.remove(at: index) }
            return
        }
        if let first = matches.first {
            if body[first].option?.value != value {
                let existingKey = body[first].option?.key ?? key
                body[first] = SSHConfigLine(option: SSHOption(key: existingKey, value: value))
            }
            for index in matches.dropFirst().reversed() { body.remove(at: index) }
        } else {
            let insertAt = (body.lastIndex { $0.option != nil }).map { $0 + 1 } ?? body.count
            body.insert(SSHConfigLine(option: SSHOption(key: key, value: value)), at: insertAt)
        }
    }

    var indent: String {
        for line in body {
            if let raw = line.raw, line.option != nil {
                return String(raw.prefix { $0 == " " || $0 == "\t" })
            }
        }
        return "  "
    }

    public func renderedLines() -> [String] {
        var out: [String] = []
        if let metadataRaw {
            out.append(metadataRaw)
        } else if let metadata {
            out.append(metadata.serialized())
        }
        out.append(hostRaw ?? "Host \(patterns.joined(separator: " "))")
        let indent = indent
        for line in body {
            if let raw = line.raw {
                out.append(raw)
            } else if let option = line.option {
                out.append("\(indent)\(option.key) \(option.value)")
            }
        }
        return out
    }
}

public enum SSHConfigNode: Hashable, Sendable {
    case line(String)
    case entry(HostEntry)
}

public struct SSHConfigDocument: Hashable, Sendable {
    public var nodes: [SSHConfigNode]
    public var endsWithNewline: Bool

    public init(nodes: [SSHConfigNode] = [], endsWithNewline: Bool = true) {
        self.nodes = nodes
        self.endsWithNewline = endsWithNewline
    }

    public init(parsing text: String) {
        var lines = text.components(separatedBy: "\n")
        endsWithNewline = text.isEmpty || text.hasSuffix("\n")
        if endsWithNewline, lines.last == "" { lines.removeLast() }
        nodes = Self.parse(lines)
        renumber()
    }

    public var entries: [HostEntry] {
        nodes.compactMap { if case .entry(let entry) = $0 { entry } else { nil } }
    }

    public func serialized() -> String {
        var out: [String] = []
        for node in nodes {
            switch node {
            case .line(let raw): out.append(raw)
            case .entry(let entry): out.append(contentsOf: entry.renderedLines())
            }
        }
        let joined = out.joined(separator: "\n")
        return endsWithNewline && !joined.isEmpty ? joined + "\n" : joined
    }

    public func entryIndex(alias: String) -> Int? {
        nodes.firstIndex { if case .entry(let entry) = $0 { entry.alias == alias && !entry.isPattern } else { false } }
    }

    public func entry(alias: String) -> HostEntry? {
        entryIndex(alias: alias).flatMap { if case .entry(let entry) = nodes[$0] { entry } else { nil } }
    }

    public mutating func update(alias: String, _ transform: (inout HostEntry) -> Void) -> Bool {
        guard let index = entryIndex(alias: alias), case .entry(var entry) = nodes[index] else { return false }
        transform(&entry)
        nodes[index] = .entry(entry)
        renumber()
        return true
    }

    public mutating func updateAll(_ transform: (inout HostEntry) -> Void) {
        for index in nodes.indices {
            guard case .entry(var entry) = nodes[index] else { continue }
            let before = entry
            transform(&entry)
            if entry != before { nodes[index] = .entry(entry) }
        }
        renumber()
    }

    public mutating func append(_ entry: HostEntry) {
        if let last = nodes.last, !Self.isBlank(last) { nodes.append(.line("")) }
        nodes.append(.entry(entry))
        renumber()
    }

    public mutating func remove(alias: String) -> Bool {
        guard let index = entryIndex(alias: alias) else { return false }
        nodes.remove(at: index)
        if index < nodes.count, Self.isBlank(nodes[index]), index == 0 || Self.isBlank(nodes[index - 1]) {
            nodes.remove(at: index)
        } else if index > 0, index == nodes.count, Self.isBlank(nodes[index - 1]) {
            nodes.remove(at: index - 1)
        }
        renumber()
        return true
    }

    static func isBlank(_ node: SSHConfigNode) -> Bool {
        if case .line(let raw) = node { raw.trimmingCharacters(in: .whitespaces).isEmpty } else { false }
    }

    mutating func renumber() {
        var lineNumber = 1
        for index in nodes.indices {
            switch nodes[index] {
            case .line:
                lineNumber += 1
            case .entry(var entry):
                let hasMeta = entry.metadataRaw != nil || entry.metadata != nil
                entry.line = lineNumber + (hasMeta ? 1 : 0)
                lineNumber += entry.renderedLines().count
                nodes[index] = .entry(entry)
            }
        }
    }

    static func isBlockStart(_ line: String) -> Bool {
        guard let option = SSHOption.parse(line) else { return false }
        let key = option.key.lowercased()
        return key == "host" || key == "match"
    }

    static func parse(_ lines: [String]) -> [SSHConfigNode] {
        var nodes: [SSHConfigNode] = []
        var index = 0
        while index < lines.count {
            let raw = lines[index]
            var metadataRaw: String?
            var hostLineIndex = index
            if JumpMetadata.isMetadataLine(raw), index + 1 < lines.count,
               let next = SSHOption.parse(lines[index + 1]), next.key.lowercased() == "host" {
                metadataRaw = raw
                hostLineIndex = index + 1
            }
            guard let option = SSHOption.parse(lines[hostLineIndex]), option.key.lowercased() == "host" else {
                nodes.append(.line(raw))
                index += 1
                continue
            }
            var bodyEnd = hostLineIndex + 1
            while bodyEnd < lines.count, !isBlockStart(lines[bodyEnd]) {
                if JumpMetadata.isMetadataLine(lines[bodyEnd]), bodyEnd + 1 < lines.count,
                   let next = SSHOption.parse(lines[bodyEnd + 1]), next.key.lowercased() == "host" { break }
                bodyEnd += 1
            }
            var trailingStart = bodyEnd
            while trailingStart > hostLineIndex + 1, SSHOption.parse(lines[trailingStart - 1]) == nil {
                trailingStart -= 1
            }
            var entry = HostEntry(patterns: option.value.split(whereSeparator: \.isWhitespace).map(String.init))
            entry.hostRaw = lines[hostLineIndex]
            entry.body = lines[(hostLineIndex + 1)..<trailingStart].map(SSHConfigLine.init(raw:))
            if let metadataRaw {
                entry.metadataRaw = metadataRaw
                do {
                    entry.metadata = try JumpMetadata.parse(metadataRaw)
                } catch let error as MetadataError {
                    entry.metadataError = error
                } catch {}
            }
            nodes.append(.entry(entry))
            for trailing in lines[trailingStart..<bodyEnd] { nodes.append(.line(trailing)) }
            index = bodyEnd
        }
        return nodes
    }
}
