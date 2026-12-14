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
          start: () => post('telegram.start'),
          send: (request) => post('telegram.send', { request }),
          on: (fn) => sub('telegram', fn),
        },
    """

    static let docs = """
    // Telegram: the person's own account through TDLib (Telegram's client library), one session shared by every gizmo
    telegram.start(): Promise<authorizationState>   // once per load; Gizmate's own Telegram app is built in. Resolves with TDLib's
        // authorizationState. Sign-in: WaitPhoneNumber → requestQrCodeAuthentication {other_user_ids: []} gives
        // WaitOtherDeviceConfirmation {link}, a QR code (image.qr) to scan in Telegram › Settings › Devices; or
        // setAuthenticationPhoneNumber {phone_number} → WaitCode → checkAuthenticationCode {code}. Either may end at
        // WaitPassword → checkAuthenticationPassword {password}, then Ready. From a QR code back to the phone number:
        // send({'@type': 'close'}), and a fresh session waits at WaitPhoneNumber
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
            // Off the main thread: under `swift run` this reads the Keychain, and each new build's signature
            // makes macOS ask the person first. Read on the main thread, all of Gizmate stood still until they answered.
            guard let app = await Task.detached(operation: { TDClient.builtInApp }).value else {
                throw WebGizmo.Problem("telegram.start: this build has no Telegram app (gizmate-telegram-app in the Keychain at build time)")
            }
            TDClient.shared.start(apiId: app.id, apiHash: app.hash)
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

    /// Gizmate's own app at my.telegram.org, "id:hash": put in Info.plist by build-app-bundle.sh, or read
    /// from the Keychain item it comes from under `swift run`. Every person signs in through this one app.
    static let builtInApp: (id: Int, hash: String)? = {
        var value = Bundle.main.infoDictionary?["GizmateTelegramApp"] as? String
        // A `swift run` build reads it from the Keychain once and keeps it in a file (TelegramKeychain).
        let kept = GizmatePaths.root.appending(path: "telegram-app")
        if value == nil, TelegramKeychain.inFile, let data = try? Data(contentsOf: kept) { value = String(decoding: data, as: UTF8.self) }
        if value == nil {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "gizmate-telegram-app",
                                        kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var out: CFTypeRef?
            if SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data {
                value = String(decoding: data, as: UTF8.self)
                if TelegramKeychain.inFile { TelegramKeychain.keep(data, at: kept) }
            }
        }
        guard let parts = value?.split(separator: ":"), parts.count == 2, let id = Int(parts[0]), parts[1].count == 32 else { return nil }
        return (id, String(parts[1]))
    }()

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

/// The key of Telegram's database, one per data folder, in the login Keychain. A `swift run` build keeps
/// it in a file instead, beside the folder, read from the Keychain once: every build is signed anew, the
/// Keychain knows it as a new app, and asked for the login password on every launch (2026-12-14). In a
/// development build a copy of the data folder therefore opens; the app the person installs keeps the Keychain.
enum TelegramKeychain {
    /// Not an app bundle: a `swift run` build.
    static var inFile: Bool { Bundle.main.bundleURL.pathExtension != "app" }
    static var file: URL { GizmatePaths.root.appending(path: "telegram-key") }

    static func keep(_ data: Data, at url: URL) {
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.gizmate.app.telegram",
         kSecAttrAccount as String: GizmatePaths.root.path]
    }

    static func read() -> Data? {
        if inFile, let key = try? Data(contentsOf: file), key.count == 32 { return key }
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let key = SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
        if inFile, let key { keep(key, at: file) }
        return key
    }

    static func create() throws -> Data {
        var key = Data(count: 32)
        guard key.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == errSecSuccess else {
            throw WebGizmo.Problem("telegram: no random bytes for the database key")
        }
        if inFile { keep(key, at: file); return key }
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = key
        add[kSecAttrLabel as String] = "Gizmate Telegram database"
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw WebGizmo.Problem("telegram: the Keychain would not keep the database key (\(status))") }
        return key
    }
}
