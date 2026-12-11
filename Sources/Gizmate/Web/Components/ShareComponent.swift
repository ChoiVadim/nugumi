import Foundation
import UniformTypeIdentifiers

/// `gizmate.share`: a file from this Mac as a link anyone can open. A file in
/// iCloud Drive is published by macOS itself; any other goes up to the
/// person's Google Drive through their Composio connection, straight from
/// disk, and is shared by link.
enum ShareComponent: WebGizmoComponent {
    static let namespace = "share"

    static let js = """
        share: {
          link: (path) => post('share.link', { path: String(path) }),
        },
    """

    static let docs = """
    // Sharing a file by link
    share.link(path): Promise<{url, via: 'icloud' | 'drive', id?}>   // a link anyone with it can open: a recording, a PDF, a folder's zip.
        // A file in iCloud Drive is published by macOS; another goes to the person's Google Drive (Composio, asked for once) and is
        // shared as "anyone with the link". It is their file there: say so in the tool. Not run in a preview
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        guard call.name == "link" else { throw call.unknown() }
        let url = WebGizmoBridge.url(call.string("path"), in: call.instance.gizmo)
        guard FileManager.default.fileExists(atPath: url.path) else { throw WebGizmo.Problem("share.link: there is no file \(url.path)") }
        guard call.acts("share \(url.lastPathComponent) by link") else { return ["url": "", "via": "drive"] }
        if FileManager.default.isUbiquitousItem(at: url) {
            var expiry: NSDate?
            let link = try FileManager.default.url(forPublishingUbiquitousItemAt: url, expiration: &expiry)
            return ["url": link.absoluteString, "via": "icloud"]
        }
        return try await drive(url, asker: call.instance.gizmo.name)
    }

    /// One raw Google Drive request through Composio's connection: its status, headers and body.
    private static func drive(_ method: String, _ endpoint: String, query: [String: String] = [:], body: [String: Any]? = nil,
                              asker: String) async throws -> (status: Int, headers: [String: Any], data: Any?) {
        var arguments: [String: Any] = ["toolkit_slug": "googledrive", "method": method, "endpoint": endpoint]
        if let body { arguments["body"] = body }
        if !query.isEmpty { arguments["parameters"] = query.map { ["name": $0.key, "value": $0.value, "type": "query"] } }
        let result = try await MCPComponent.callTool("composio", "COMPOSIO_PROXY_EXECUTE", arguments, asker: asker)
        let text = (result["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined() ?? ""
        guard let outer = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            throw WebGizmo.Problem("share.link: Google Drive did not answer")
        }
        guard outer["successful"] as? Bool == true, let data = outer["data"] as? [String: Any] else {
            let reason = outer["error"] as? String ?? text
            throw WebGizmo.Problem("share.link: \(reason.contains("connect") || reason.contains("No connected") ? "Google Drive is not connected in Composio: \(reason)" : reason)")
        }
        let status = (data["status"] as? NSNumber)?.intValue ?? 0
        guard (200..<300).contains(status) else {
            throw WebGizmo.Problem("share.link: Google Drive said \(status): \(String(describing: data["data"] ?? "").prefix(200))")
        }
        return (status, data["headers"] as? [String: Any] ?? [:], data["data"])
    }

    private static func drive(_ file: URL, asker: String) async throws -> [String: Any] {
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        // A resumable session: Drive names an upload address and the bytes go there from disk, any size.
        let session = try await drive("POST", "https://www.googleapis.com/upload/drive/v3/files", query: ["uploadType": "resumable", "fields": "id"],
                                      body: ["name": file.lastPathComponent, "mimeType": type], asker: asker)
        let location = session.headers.first { $0.key.lowercased() == "location" }?.value
        guard let address = ((location as? [String])?.first ?? location as? String).flatMap(URL.init(string:)) else {
            throw WebGizmo.Problem("share.link: Google Drive gave no upload address")
        }
        var request = URLRequest(url: address, timeoutInterval: 3600)
        request.httpMethod = "PUT"
        request.setValue(type, forHTTPHeaderField: "Content-Type")
        let (body, response) = try await URLSession.shared.upload(for: request, fromFile: file)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let id = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["id"] as? String else {
            throw WebGizmo.Problem("share.link: the upload failed: \(String(decoding: body, as: UTF8.self).prefix(200))")
        }
        _ = try await drive("POST", "https://www.googleapis.com/drive/v3/files/\(id)/permissions", body: ["role": "reader", "type": "anyone"], asker: asker)
        return ["url": "https://drive.google.com/file/d/\(id)/view", "via": "drive", "id": id]
    }
}
