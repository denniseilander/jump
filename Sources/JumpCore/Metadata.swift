import Foundation

public struct JumpMetadata: Hashable, Sendable {
    public struct Field: Hashable, Sendable {
        public var key: String
        public var value: String
    }

    public static let prefix = "# jump:"

    public private(set) var fields: [Field]

    public init(fields: [Field] = []) {
        self.fields = fields
    }

    public subscript(key: String) -> String? {
        get { fields.first { $0.key == key }?.value }
        set {
            if let newValue {
                if let index = fields.firstIndex(where: { $0.key == key }) {
                    fields[index].value = newValue
                } else {
                    fields.append(Field(key: key, value: newValue))
                }
            } else {
                fields.removeAll { $0.key == key }
            }
        }
    }

    public var keys: [String] { fields.map(\.key) }

    public static func isMetadataLine(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).hasPrefix(prefix)
    }

    public static func parse(_ line: String) throws -> JumpMetadata {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix(prefix) else { throw MetadataError.notMetadata }
        let scanner = Array(trimmed.dropFirst(prefix.count))
        var index = 0
        var fields: [Field] = []

        func skipSpaces() {
            while index < scanner.count, scanner[index].isWhitespace { index += 1 }
        }

        while true {
            skipSpaces()
            guard index < scanner.count else { break }
            var key = ""
            while index < scanner.count, scanner[index] != "=", !scanner[index].isWhitespace {
                key.append(scanner[index])
                index += 1
            }
            guard index < scanner.count, scanner[index] == "=" else {
                throw MetadataError.missingValue(key: key)
            }
            index += 1
            var value = ""
            if index < scanner.count, scanner[index] == "\"" {
                index += 1
                var closed = false
                while index < scanner.count {
                    let character = scanner[index]
                    if character == "\\", index + 1 < scanner.count {
                        value.append(scanner[index + 1])
                        index += 2
                        continue
                    }
                    if character == "\"" {
                        closed = true
                        index += 1
                        break
                    }
                    value.append(character)
                    index += 1
                }
                guard closed else { throw MetadataError.unterminatedQuote(key: key) }
                if index < scanner.count, !scanner[index].isWhitespace {
                    throw MetadataError.unexpectedCharacter(key: key)
                }
            } else {
                while index < scanner.count, !scanner[index].isWhitespace {
                    value.append(scanner[index])
                    index += 1
                }
            }
            guard !key.isEmpty else { throw MetadataError.emptyKey }
            fields.append(Field(key: key, value: value))
        }
        return JumpMetadata(fields: fields)
    }

    public func serialized() -> String {
        let body = fields.map { "\($0.key)=\(Self.quoteIfNeeded($0.value, key: $0.key))" }.joined(separator: " ")
        return body.isEmpty ? Self.prefix : "\(Self.prefix) \(body)"
    }

    static func quoteIfNeeded(_ value: String, key: String) -> String {
        let needsQuotes = value.isEmpty || key == "description"
            || value.contains { $0.isWhitespace || $0 == "\"" || $0 == "\\" || $0 == "=" }
        guard needsQuotes else { return value }
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}

public enum MetadataError: Error, Hashable, Sendable, CustomStringConvertible {
    case notMetadata
    case missingValue(key: String)
    case unterminatedQuote(key: String)
    case unexpectedCharacter(key: String)
    case emptyKey

    public var description: String {
        switch self {
        case .notMetadata: "not a # jump: line"
        case .missingValue(let key): "\(key) has no value"
        case .unterminatedQuote(let key): "\(key) has an unterminated quote"
        case .unexpectedCharacter(let key): "\(key) has text directly after its closing quote"
        case .emptyKey: "a value has no key"
        }
    }
}

public extension JumpMetadata {
    static func splitList(_ value: String?) -> [String] {
        (value ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
