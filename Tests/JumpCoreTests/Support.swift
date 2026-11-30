import Foundation
@testable import JumpCore

func fixture(_ name: String) -> String {
    let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)!
    return try! String(contentsOf: url, encoding: .utf8)
}

final class Sandbox {
    let home: URL
    let paths: JumpPaths

    init(conf: String? = "realistic.conf", catalog: Bool = true, sshConfig: String = "Include ~/.ssh/config.d/*.conf\n") {
        home = FileManager.default.temporaryDirectory.appending(path: "jump-tests-\(UUID().uuidString)")
        paths = JumpPaths(home: home)
        let fm = FileManager.default
        try! fm.createDirectory(at: paths.jumpConf.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! fm.createDirectory(at: paths.catalog.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! sshConfig.write(to: paths.sshConfig, atomically: true, encoding: .utf8)
        if let conf { try! fixture(conf).write(to: paths.jumpConf, atomically: true, encoding: .utf8) }
        if catalog { try! fixture("catalog.json").write(to: paths.catalog, atomically: true, encoding: .utf8) }
        let key = home.appending(path: ".ssh/id_ed25519")
        try! "private".write(to: key, atomically: true, encoding: .utf8)
    }

    func store() -> JumpStore {
        let store = JumpStore(paths: paths)
        try! store.load()
        return store
    }

    var confText: String { try! String(contentsOf: paths.jumpConf, encoding: .utf8) }

    deinit { try? FileManager.default.removeItem(at: home) }
}
