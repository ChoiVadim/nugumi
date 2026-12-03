import Foundation

/// `gizmate.secrets`: tokens and passwords a gizmo keeps for another service.
/// They live with Gizmate's own provider keys, outside ~/Gizmos, so the agent
/// reading the folder never sees them, and the log names them only by size.
enum SecretsComponent: WebGizmoComponent {
    static let namespace = "secrets"

    static let js = """
        secrets: {
          get: (name) => post('secrets.get', { name: String(name) }),
          set: (name, value) => post('secrets.set', { name: String(name), value: value == null ? null : String(value) }),
          list: () => post('secrets.list'),
        },
    """

    static let docs = """
    // Secrets: an API key, a token, a password for another service. Kept outside ~/Gizmos, this gizmo's own,
    // and never written to log.txt (any text holding one is logged as [secret]). Never put one in localStorage or a file
    secrets.get(name): Promise<string | null>
    secrets.set(name, value): Promise<true>       // value null removes it; take it from an <input type="password">
    secrets.list(): Promise<string[]>             // the names this gizmo has
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        let id = call.instance.gizmo.id
        var all = read(id)
        switch call.name {
        case "get":
            let value = all[call.string("name")]
            if let value { call.instance.secrets.insert(value) }
            return value ?? NSNull()
        case "set":
            let value = call.args["value"] as? String
            if let value { call.instance.secrets.insert(value) }
            guard call.acts("keep the secret \(call.string("name"))") else { return true }
            all[call.string("name")] = value
            try write(id, all)
            return true
        case "list":
            return all.keys.sorted()
        default:
            throw call.unknown()
        }
    }

    private static func file(_ id: String) -> URL {
        KeychainStore.storageDirectory.appending(path: "gizmo-secrets/\(id).json")
    }

    private static func read(_ id: String) -> [String: String] {
        guard let data = try? Data(contentsOf: file(id)) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    private static func write(_ id: String, _ values: [String: String]) throws {
        let url = file(id), manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(values).write(to: url, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
