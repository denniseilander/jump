import AppKit
import JumpCore
import SwiftUI

enum ClientIcons {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func normalizedPNG(_ data: Data, size: CGFloat = 256) -> Data? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        if hasTransparency(image) {
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: size, height: size).fill()
        }
        let scale = max(size / image.size.width, size / image.size.height)
        let drawn = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(x: (size - drawn.width) / 2, y: (size - drawn.height) / 2, width: drawn.width, height: drawn.height))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    static func hasTransparency(_ image: NSImage) -> Bool {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        switch cg.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let rep = NSBitmapImageRep(cgImage: cg)
        let w = rep.pixelsWide, h = rep.pixelsHigh
        for (x, y) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1), (w / 2, 0), (0, h / 2)] {
            if (rep.colorAt(x: x, y: y)?.alphaComponent ?? 1) < 0.5 { return true }
        }
        return false
    }

    static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Jump/\(jumpVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let hint = url.host?.contains("bitbucket.org") == true || status == 401 || status == 403 || status == 404
                ? " — this image needs a login. Open it in your browser, save it and drop it here."
                : ""
            throw Failure(message: "HTTP \(status) for \(url.host ?? url.absoluteString)\(hint)")
        }
        guard let png = normalizedPNG(data) else { throw Failure(message: "\(url.lastPathComponent) is not an image") }
        return png
    }

    static func websiteIcon(domain: String) async throws -> Data {
        let clean = domain.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
            .split(separator: "/").first.map(String.init) ?? domain
        guard let base = URL(string: "https://\(clean)/") else { throw Failure(message: "Not a domain: \(domain)") }
        var candidates: [URL] = []
        if let (html, _) = try? await URLSession.shared.data(for: URLRequest(url: base, timeoutInterval: 10)),
           let text = String(data: html, encoding: .utf8) ?? String(data: html, encoding: .isoLatin1) {
            candidates = iconLinks(in: text, base: base)
        }
        candidates += ["apple-touch-icon.png", "favicon.ico"].compactMap { URL(string: $0, relativeTo: base)?.absoluteURL }
        for candidate in candidates {
            if let data = try? await fetch(candidate) { return data }
        }
        throw Failure(message: "No icon found on \(clean)")
    }

    static func iconLinks(in html: String, base: URL) -> [URL] {
        guard let regex = try? NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        var found: [(URL, Int)] = []
        for match in regex.matches(in: html, range: range) {
            guard let r = Range(match.range, in: html) else { continue }
            let tag = String(html[r])
            let rel = attribute("rel", in: tag)?.lowercased() ?? ""
            guard rel.contains("icon"), let href = attribute("href", in: tag), let url = URL(string: href, relativeTo: base)?.absoluteURL else { continue }
            let size = attribute("sizes", in: tag).flatMap { Int($0.split(separator: "x").first ?? "") } ?? (rel.contains("apple") ? 180 : 32)
            if url.pathExtension.lowercased() == "svg" { continue }
            found.append((url, size + (rel.contains("apple") ? 1 : 0)))
        }
        return found.sorted { $0.1 > $1.1 }.map(\.0)
    }

    static func attribute(_ name: String, in tag: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: "\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']", options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
              let r = Range(match.range(at: 1), in: tag) else { return nil }
        return String(tag[r])
    }

    static func suggestedDomain(for connections: [JumpConnection]) -> String? {
        let domains = connections.compactMap { c -> String? in
            let labels = c.hostname.split(separator: ".")
            guard labels.count >= 2, !c.hostname.allSatisfy({ $0.isNumber || $0 == "." }) else { return nil }
            return labels.suffix(2).joined(separator: ".")
        }
        return Dictionary(grouping: domains, by: { $0 }).max { $0.value.count < $1.value.count }?.key
    }
}

final class IconCache {
    static let shared = IconCache()
    private let cache = NSCache<NSString, NSImage>()

    func image(for client: JumpClient, paths: JumpPaths, version: Int) -> NSImage? {
        guard let url = paths.iconURL(client.icon) else { return nil }
        let key = "\(url.path(percentEncoded: false))#\(version)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

struct ClientBadge: View {
    let client: JumpClient?
    var code: String?
    var selected = false
    var large = false
    @Environment(AppModel.self) private var model

    var body: some View {
        if let client, let image = model.icon(for: client) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: large ? 44 : 22, height: large ? 44 : 22)
                .clipShape(RoundedRectangle(cornerRadius: large ? 10 : 5))
                .overlay(RoundedRectangle(cornerRadius: large ? 10 : 5).strokeBorder(selected ? Color.jAcc : Color.jLine, lineWidth: selected ? 1.5 : 1))
                .frame(minWidth: large ? 44 : 30)
        } else {
            CodeBadge(code: client?.code ?? code ?? "?", selected: selected, large: large)
        }
    }
}
