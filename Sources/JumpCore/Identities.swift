import CryptoKit
import Foundation

public struct JumpIdentity: Identifiable, Hashable, Sendable {
    public let path: String
    public let exists: Bool
    public let permissions: String?
    public let publicKeyPath: String?
    public let type: String
    public let fingerprint: String?
    public let usedBy: [JumpConnection]

    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var permissionsTooOpen: Bool {
        guard let permissions, let value = Int(permissions, radix: 8) else { return false }
        return value & 0o077 != 0
    }
}

public enum IdentityScanner {
    public static func scan(connections: [JumpConnection], paths: JumpPaths, extra: [String] = []) -> [JumpIdentity] {
        var byPath: [String: [JumpConnection]] = [:]
        for connection in connections {
            guard let identity = connection.identityFile else { continue }
            byPath[identity, default: []].append(connection)
        }
        for path in extra where byPath[path] == nil { byPath[path] = [] }
        return byPath.map { path, users in inspect(path: path, usedBy: users, paths: paths) }
            .sorted { $0.usedBy.count != $1.usedBy.count ? $0.usedBy.count > $1.usedBy.count : $0.path < $1.path }
    }

    public static func keysOnDisk(paths: JumpPaths) -> [String] {
        let dir = paths.home.appending(path: ".ssh")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path(percentEncoded: false))) ?? []
        return names.filter { names.contains($0 + ".pub") }.map { "~/.ssh/\($0)" }.sorted()
    }

    static func inspect(path: String, usedBy: [JumpConnection], paths: JumpPaths) -> JumpIdentity {
        let url = paths.expand(path)
        let fm = FileManager.default
        let filePath = url.path(percentEncoded: false)
        let exists = fm.fileExists(atPath: filePath)
        let permissions = (try? fm.attributesOfItem(atPath: filePath))?[.posixPermissions] as? Int
        let pub = filePath + ".pub"
        let hasPub = fm.fileExists(atPath: pub)
        var type = "Unknown"
        var fingerprint: String?
        if hasPub, let line = try? String(contentsOfFile: pub, encoding: .utf8) {
            let parts = line.split(separator: " ")
            if parts.count >= 2 {
                type = keyType(String(parts[0]))
                fingerprint = Self.fingerprint(base64: String(parts[1]))
                if type == "RSA", let bits = rsaBits(base64: String(parts[1])) { type = "RSA \(bits)" }
            }
        }
        return JumpIdentity(
            path: path,
            exists: exists,
            permissions: permissions.map { String($0, radix: 8) },
            publicKeyPath: hasPub ? path + ".pub" : nil,
            type: type,
            fingerprint: fingerprint,
            usedBy: usedBy
        )
    }

    static func keyType(_ prefix: String) -> String {
        switch prefix {
        case "ssh-ed25519": "ED25519"
        case "ssh-rsa": "RSA"
        case let value where value.hasPrefix("ecdsa-"): "ECDSA"
        case let value where value.hasPrefix("sk-"): "Security key"
        default: prefix
        }
    }

    static func fingerprint(base64: String) -> String? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        let digest = sha256(data)
        return "SHA256:" + digest.base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    static func rsaBits(base64: String) -> Int? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        var fields: [Data] = []
        var offset = 0
        let bytes = [UInt8](data)
        while offset + 4 <= bytes.count, fields.count < 3 {
            let length = Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16 | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            offset += 4
            guard offset + length <= bytes.count else { return nil }
            fields.append(Data(bytes[offset..<(offset + length)]))
            offset += length
        }
        guard fields.count == 3 else { return nil }
        let modulus = [UInt8](fields[2]).drop { $0 == 0 }
        guard let first = modulus.first else { return nil }
        return (modulus.count - 1) * 8 + (8 - first.leadingZeroBitCount)
    }
}


func sha256(_ data: Data) -> Data {
    Data(SHA256.hash(data: data))
}
