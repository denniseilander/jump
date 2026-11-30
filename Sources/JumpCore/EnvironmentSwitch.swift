import Foundation

extension JumpConnection {
    public func switchingEnvironment(from old: String, to new: String, knownAliases: Set<String>) -> JumpConnection {
        guard !old.isEmpty, !new.isEmpty, old.lowercased() != new.lowercased() else { return self }
        var copy = self
        copy.hostAlias = Self.replacingToken(old, with: new, in: hostAlias)
        copy.hostname = Self.replacingToken(old, with: new, in: hostname)
        copy.user = user.map { Self.replacingToken(old, with: new, in: $0) }
        copy.description = description.map { Self.replacingToken(old, with: new, in: $0) }
        if let proxy = proxyJump {
            let swapped = Self.replacingToken(old, with: new, in: proxy)
            if knownAliases.contains(swapped) { copy.proxyJump = swapped }
        }
        return copy
    }

    static func replacingToken(_ token: String, with replacement: String, in text: String) -> String {
        let pattern = "(?<![A-Za-z0-9])" + NSRegularExpression.escapedPattern(for: token) + "(?![A-Za-z0-9])"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result) else { continue }
            let found = result[range]
            result.replaceSubrange(range, with: found == found.uppercased() && found != found.lowercased() ? replacement.uppercased() : replacement)
        }
        return result
    }
}
