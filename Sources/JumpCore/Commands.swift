import Foundation

public struct CommandTemplate: Hashable, Sendable, Identifiable {
    public struct Field: Hashable, Sendable {
        public let name: String
        public let placeholder: String
    }

    public let name: String
    public let template: String
    public var id: String { name }

    public init(name: String, template: String) {
        self.name = name
        self.template = template
    }

    public static let builtIn: [CommandTemplate] = [
        .init(name: "Download file", template: "scp {alias}:{Remote file} {Save to=~/Downloads/}"),
        .init(name: "Download folder", template: "scp -r {alias}:{Remote folder} {Save to=~/Downloads/}"),
        .init(name: "Upload file", template: "scp {Local file} {alias}:{Remote folder=~/}"),
        .init(name: "Follow log", template: "ssh -t {alias} tail -f {Log file}"),
        .init(name: "Tunnel a port", template: "ssh -N -L {Local port=8080}:localhost:{Remote port=80} {alias}"),
        .init(name: "Run command", template: "ssh -t {alias} {Command}"),
    ]

    public static func custom(_ text: String) -> [CommandTemplate] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            let template = parts[1].trimmingCharacters(in: .whitespaces)
            return name.isEmpty || template.isEmpty ? nil : CommandTemplate(name: name, template: template)
        }
    }

    private static let placeholder = try! NSRegularExpression(pattern: #"\{([^}=]+)(?:=([^}]*))?\}"#)

    public var fields: [Field] {
        var seen = Set<String>()
        return Self.placeholder.matches(in: template, range: NSRange(template.startIndex..., in: template)).compactMap { match in
            let name = Range(match.range(at: 1), in: template).map { String(template[$0]) } ?? ""
            let fallback = Range(match.range(at: 2), in: template).map { String(template[$0]) } ?? ""
            guard name != "alias", seen.insert(name).inserted else { return nil }
            return Field(name: name, placeholder: fallback)
        }
    }

    public func render(alias: String, values: [String: String]) -> String {
        var result = template
        for match in Self.placeholder.matches(in: template, range: NSRange(template.startIndex..., in: template)).reversed() {
            guard let range = Range(match.range, in: result), let nameRange = Range(match.range(at: 1), in: template) else { continue }
            let name = String(template[nameRange])
            let fallback = Range(match.range(at: 2), in: template).map { String(template[$0]) } ?? ""
            let value = name == "alias" ? alias : (values[name].flatMap { $0.isEmpty ? nil : $0 } ?? fallback)
            result.replaceSubrange(range, with: value.isEmpty ? "{\(name)}" : Self.quote(value))
        }
        return result
    }

    public func isComplete(values: [String: String]) -> Bool {
        fields.allSatisfy { !(values[$0.name] ?? "").isEmpty || !$0.placeholder.isEmpty }
    }

    static func quote(_ value: String) -> String {
        if value.range(of: #"^[A-Za-z0-9_./:@%+=,-]+$"#, options: .regularExpression) != nil { return value }
        if value.hasPrefix("~/") { return "~/" + quote(String(value.dropFirst(2))) }
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
