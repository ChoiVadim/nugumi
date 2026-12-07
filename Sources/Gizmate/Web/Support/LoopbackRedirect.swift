import Foundation
import Network

/// The redirect half of an OAuth sign-in for a desktop app: a one-time address on
/// 127.0.0.1 the service sends the browser back to, holding `?code=`. Google, GitHub,
/// Microsoft and Spotify all take a loopback redirect_uri on any port for desktop apps.
enum LoopbackRedirect {
    /// Listens on a free loopback port, hands `open` that address (`http://127.0.0.1:<port>/`),
    /// and returns the first request's whole URL, browsers' favicon requests aside.
    static func catchOne(timeout: TimeInterval = 300, open: @escaping @Sendable (String) async throws -> Void) async throws -> (url: String, redirect: String) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let queue = DispatchQueue(label: "gizmate.loopback-redirect")
        let once = Once()
        defer { listener.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            let finish: @Sendable (Result<(url: String, redirect: String), Error>) -> Void = { result in
                if once.claim() { continuation.resume(with: result) }
            }
            let redirect = { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)/" }
            listener.newConnectionHandler = { connection in
                connection.start(queue: queue)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                    // "GET /?code=…&state=… HTTP/1.1"
                    let line = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: "\r\n").first ?? ""
                    let parts = line.split(separator: " ")
                    let path = parts.count > 1 ? String(parts[1]) : "/"
                    let page = path.hasPrefix("/favicon") ? "" : "<!doctype html><meta charset=utf-8><title>Signed in</title><body style=\"font: 15px -apple-system; padding: 40px\">Signed in. You can close this tab.</body>"
                    let reply = "HTTP/1.1 \(page.isEmpty ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
                    connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
                    if !page.isEmpty { finish(.success((url: redirect().dropLast() + path, redirect: redirect()))) }
                }
            }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    queue.asyncAfter(deadline: .now() + timeout) {
                        finish(.failure(WebGizmo.Problem("sign-in: nobody came back within \(Int(timeout / 60)) minutes")))
                    }
                    Task { do { try await open(redirect()) } catch { finish(.failure(error)) } }
                case .failed(let error):
                    finish(.failure(error))
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool { lock.withLock { defer { done = true }; return !done } }
    }
}
