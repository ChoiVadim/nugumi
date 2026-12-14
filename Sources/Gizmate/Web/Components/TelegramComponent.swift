import Foundation
import TDLibFramework

/// `gizmate.telegram`: the person's own Telegram account through TDLib,
/// Telegram's official client library, linked in. One session for the whole
/// app, kept in Application Support; a gizmo sends any TDLib request as JSON
/// (core.telegram.org/tdlib/docs/td__api_8h.html) and hears its updates.
enum TelegramComponent: WebGizmoComponent {
    static let namespace = "telegram"

    static let js = """
        telegram: {
          start: (app = {}) => post('telegram.start', app),
          send: (request) => post('telegram.send', { request }),
          on: (fn) => sub('telegram', fn),
        },
    """

    static let docs = """
    // Telegram: the person's own account through TDLib (Telegram's client library), one session shared by every gizmo
    telegram.start({apiId, apiHash}): Promise<authorizationState>   // once per load, with the person's app from my.telegram.org/apps
        // (keep both in secrets). Resolves with TDLib's authorizationState: WaitPhoneNumber → setAuthenticationPhoneNumber
        // {phone_number}, WaitCode → checkAuthenticationCode {code}, WaitPassword → checkAuthenticationPassword {password}, Ready
    telegram.send({'@type': 'getMe', ...}): Promise<object>   // any TDLib request, fields as in td_api.tl (snake_case); a TDLib
        // error rejects. int64 values come as strings. Saved Messages is the private chat with getMe().id. Files: downloadFile
        // {file_id, priority: 1, synchronous: true} gives file.local.path; send one with inputFileLocal {path}. In a preview only
        // get*, search* and load* run
    telegram.on((update) => void)                 // TDLib's updates: {'@type': 'updateAuthorizationState' | 'updateNewMessage' |
        // 'updateFile' | 'updateSavedMessagesTopic' ...}
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "start":
            let hash = call.string("apiHash")
            guard let id = call.number("apiId"), id > 0, !hash.isEmpty else {
                throw WebGizmo.Problem("telegram.start: {apiId, apiHash} from my.telegram.org/apps")
            }
            call.instance.secrets.insert(hash)
            TDClient.shared.start(apiId: Int(id), apiHash: hash)
            return try await TDClient.shared.send(["@type": "getAuthorizationState"])
        case "send":
            guard let request = call.args["request"] as? [String: Any], let type = request["@type"] as? String else {
                throw WebGizmo.Problem("telegram.send: a TDLib request, {'@type': 'getMe'}")
            }
            for key in ["phone_number", "code", "password"] { if let s = request[key] as? String, !s.isEmpty { call.instance.secrets.insert(s) } }
            let reads = ["get", "search", "load"].contains { type.hasPrefix($0) }
            guard reads || call.acts("telegram \(type)") else { return NSNull() }
            return try await TDClient.shared.send(request)
        default:
            throw call.unknown()
        }
    }
}

/// One TDLib client, its receive loop on a thread of its own, and the requests
/// waiting for their answers by `@extra`.
final class TDClient: @unchecked Sendable {
    static let shared = TDClient()
    private let lock = NSLock()
    private var client: Int32 = 0
    private var app: (id: Int, hash: String)?
    private var waiting: [String: CheckedContinuation<[String: Any], Error>] = [:]

    func start(apiId: Int, apiHash: String) {
        lock.withLock {
            app = (apiId, apiHash)
            guard client == 0 else { return }
            _ = td_execute(#"{"@type":"setLogVerbosityLevel","new_verbosity_level":1}"#)
            client = td_create_client_id()
            Thread.detachNewThread { [self] in receive() }
        }
    }

    func send(_ request: [String: Any]) async throws -> [String: Any] {
        guard let client = lock.withLock({ self.client == 0 ? nil : self.client }) else {
            throw WebGizmo.Problem("telegram: telegram.start first")
        }
        let extra = UUID().uuidString
        var request = request
        request["@extra"] = extra
        let json = String(decoding: try JSONSerialization.data(withJSONObject: request), as: UTF8.self)
        return try await withCheckedThrowingContinuation { done in
            lock.withLock { waiting[extra] = done }
            td_send(client, json)
        }
    }

    private func receive() {
        while true {
            guard let raw = td_receive(30),
                  var object = try? JSONSerialization.jsonObject(with: Data(String(cString: raw).utf8)) as? [String: Any] else { continue }
            object["@client_id"] = nil
            if let extra = object.removeValue(forKey: "@extra") as? String,
               let done = lock.withLock({ waiting.removeValue(forKey: extra) }) {
                if object["@type"] as? String == "error" {
                    done.resume(throwing: WebGizmo.Problem("telegram: \(object["message"] as? String ?? "TDLib refused it")"))
                } else {
                    done.resume(returning: object)
                }
                continue
            }
            if object["@type"] as? String == "updateAuthorizationState",
               let state = (object["authorization_state"] as? [String: Any])?["@type"] as? String {
                if state == "authorizationStateWaitTdlibParameters" { configure() }
                // Logged out: TDLib closes the client; a fresh one waits for the next sign-in.
                if state == "authorizationStateClosed" {
                    lock.withLock { client = td_create_client_id(); td_send(client, #"{"@type":"getAuthorizationState"}"#) }
                }
            }
            let update = object
            Task { @MainActor in WebGizmos.shared.broadcast("telegram", update) }
        }
    }

    private func configure() {
        guard let app = lock.withLock({ self.app }) else { return }
        let dir = GizmatePaths.root.appending(path: "telegram", directoryHint: .isDirectory)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        Task {
            do {
                // The database is encrypted with a key kept in the login Keychain, so a copy of the folder opens
                // nothing. No key yet means a folder from before it (or none): it starts over, and the person
                // signs in once more; Telegram keeps everything else on its side.
                var key = TelegramKeychain.read()
                if key == nil {
                    try? FileManager.default.removeItem(at: dir)
                    key = try TelegramKeychain.create()
                }
                let parameters: [String: Any] = [
                    "@type": "setTdlibParameters", "use_test_dc": false,
                    "database_directory": dir.appending(path: "db").path, "files_directory": dir.appending(path: "files").path,
                    "database_encryption_key": key!.base64EncodedString(), "use_file_database": true, "use_chat_info_database": true,
                    "use_message_database": true, "use_secret_chats": false, "api_id": app.id, "api_hash": app.hash,
                    "system_language_code": Locale.current.language.languageCode?.identifier ?? "en",
                    "device_model": "Mac", "system_version": ProcessInfo.processInfo.operatingSystemVersionString,
                    "application_version": "Gizmate \(version)",
                ]
                do {
                    _ = try await send(parameters)
                } catch where error.localizedDescription.localizedCaseInsensitiveContains("encryption key") {
                    // The Keychain's key does not open this folder: start over with it.
                    try? FileManager.default.removeItem(at: dir)
                    _ = try await send(parameters)
                }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { WebGizmos.shared.broadcast("telegram", ["@type": "error", "message": message]) }
            }
        }
    }
}

/// The key of Telegram's database, one per data folder, in the login Keychain.
enum TelegramKeychain {
    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.gizmate.app.telegram",
         kSecAttrAccount as String: GizmatePaths.root.path]
    }

    static func read() -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func create() throws -> Data {
        var key = Data(count: 32)
        guard key.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == errSecSuccess else {
            throw WebGizmo.Problem("telegram: no random bytes for the database key")
        }
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = key
        add[kSecAttrLabel as String] = "Gizmate Telegram database"
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw WebGizmo.Problem("telegram: the Keychain would not keep the database key (\(status))") }
        return key
    }
}
