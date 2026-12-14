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
          link: (path, options = {}) => post('share.link', { path: String(path), ...options }),
        },
    """

    static let docs = """
    // Sharing a file by link
    share.link(path, {anyone?: true, name?, folder?}?): Promise<{url, via: 'icloud' | 'drive', id?, name}>   // a file or a folder (sent as
        // a .zip) as a link: a recording, a PDF, a project. A file in iCloud Drive is published by macOS; another goes to the person's
        // Google Drive (Composio, asked for once), straight from disk. anyone: false only uploads it, a link for them alone;
        // otherwise it is shared as "anyone with the link". folder: a Drive folder id it goes into (always Drive then, not
        // iCloud), else My Drive. It is their file there: say so in the tool. Not run in a preview
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        guard call.name == "link" else { throw call.unknown() }
        var url = WebGizmoBridge.url(call.string("path"), in: call.instance.gizmo)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) else { throw WebGizmo.Problem("share.link: there is no file \(url.path)") }
        let anyone = call.bool("anyone") != false
        guard call.acts("\(anyone ? "share" : "upload") \(url.lastPathComponent)") else { return ["url": "", "via": "drive", "name": url.lastPathComponent] }
        let folder = (call.args["folder"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        if anyone, folder == nil, !isFolder.boolValue, FileManager.default.isUbiquitousItem(at: url) {
            var expiry: NSDate?
            let link = try FileManager.default.url(forPublishingUbiquitousItemAt: url, expiration: &expiry)
            return ["url": link.absoluteString, "via": "icloud", "name": url.lastPathComponent]
        }
        // A folder goes as one .zip, the way Finder's Compress makes it.
        var zipped: URL?
        if isFolder.boolValue {
            let zip = FileManager.default.temporaryDirectory.appending(path: "gizmate-share-\(UUID().uuidString)").appending(path: url.lastPathComponent + ".zip")
            try FileManager.default.createDirectory(at: zip.deletingLastPathComponent(), withIntermediateDirectories: true)
            let result = await WebGizmoBridge.exec("/usr/bin/ditto -c -k --sequesterRsrc --keepParent \"$1\" \"$2\"", args: [url.path, zip.path],
                                                   cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 600)
            guard result["code"] as? Int == 0 else { throw WebGizmo.Problem("share.link: could not zip \(url.lastPathComponent)") }
            zipped = zip
            url = zip
        }
        defer { if let zipped { try? FileManager.default.removeItem(at: zipped.deletingLastPathComponent()) } }
        var shared = try await drive(url, name: call.args["name"] as? String, folder: folder, anyone: anyone, asker: call.instance.gizmo.name)
        shared["name"] = (call.args["name"] as? String) ?? url.lastPathComponent
        return shared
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

    private static func drive(_ file: URL, name: String?, folder: String?, anyone: Bool, asker: String) async throws -> [String: Any] {
        let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        // A resumable session: Drive names an upload address and the bytes go there from disk, any size.
        let session = try await drive("POST", "https://www.googleapis.com/upload/drive/v3/files", query: ["uploadType": "resumable", "fields": "id"],
                                      body: ["name": name ?? file.lastPathComponent, "mimeType": type, "parents": [folder ?? "root"]], asker: asker)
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
        if anyone {
            _ = try await drive("POST", "https://www.googleapis.com/drive/v3/files/\(id)/permissions", body: ["role": "reader", "type": "anyone"], asker: asker)
        }
        return ["url": "https://drive.google.com/file/d/\(id)/view", "via": "drive", "id": id]
    }
}
