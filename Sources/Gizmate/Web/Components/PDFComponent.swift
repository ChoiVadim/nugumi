import WebKit
import AppKit
import PDFKit

/// `gizmate.pdf`: what a PDF says, a page as a picture, joining PDFs and
/// making one lighter, through PDFKit. The originals are never touched.
enum PDFComponent: WebGizmoComponent {
    static let namespace = "pdf"

    static let js = """
        pdf: {
          text: (path, options = {}) => post('pdf.text', { path: String(path), ...options }),
          render: (path, options = {}) => post('pdf.render', { path: String(path), ...options }),
          merge: (paths, options = {}) => post('pdf.merge', { paths: [].concat(paths).map(String), ...options }),
          compress: (path, options = {}) => post('pdf.compress', { path: String(path), ...options }),
          fromURL: (url, options = {}) => post('pdf.fromURL', { url: String(url), ...options }),
        },
    """

    static let docs = """
    // PDFs (the originals are never changed; out works as in image.convert)
    pdf.text(path, {from?, to?}?): Promise<{pageCount, pages: string[], title?, author?}>   // the text layer, a page each; from/to count from 1
        // a scanned page has none: render it and use ocr
    pdf.render(path, {page?: 1, width?: 1600}?): Promise<path>   // one page as a PNG
    pdf.merge(paths, {out?}?): Promise<path>      // one PDF, in the order given
    pdf.compress(path, {out?}?): Promise<{path, before, after}>   // pictures re-saved as JPEG for the screen; bytes
    pdf.fromURL(url, {out?, width?: 1024}?): Promise<path>   // a web page saved as one long PDF page, as it looks loaded;
        // out defaults to .gizmate/data/<page title>.pdf and never overwrites
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        let gizmo = call.instance.gizmo
        func open(_ path: String) throws -> PDFDocument {
            let url = WebGizmoBridge.url(path, in: gizmo)
            guard let document = PDFDocument(url: url) else { throw WebGizmo.Problem("pdf.\(call.name): \(url.path) is not a PDF") }
            if document.isLocked { throw WebGizmo.Problem("pdf.\(call.name): \(url.lastPathComponent) is locked with a password") }
            return document
        }
        switch call.name {
        case "fromURL":
            guard let url = URL(string: call.string("url")), ["http", "https", "file"].contains(url.scheme ?? "") else {
                throw WebGizmo.Problem("pdf.fromURL: \(call.string("url")) is not a web address")
            }
            guard call.acts("save \(url.absoluteString) as a PDF") else { return "" }
            let (data, title) = try await PageToPDF.render(url, width: call.number("width") ?? 1024)
            let name = (title.isEmpty ? (url.host ?? "page") : title).replacingOccurrences(of: "/", with: "-").prefix(80)
            let wanted = WebGizmoBridge.url((call.args["out"] as? String) ?? ".gizmate/data/\(name).pdf", in: gizmo)
            let manager = FileManager.default
            try manager.createDirectory(at: wanted.deletingLastPathComponent(), withIntermediateDirectories: true)
            let to = FolderHubDrop.destination(for: wanted, in: wanted.deletingLastPathComponent()) { manager.fileExists(atPath: $0.path) }
            try data.write(to: to)
            return to.path
        case "text":
            let document = try open(call.string("path"))
            let from = max(call.args["from"] as? Int ?? 1, 1), to = min(call.args["to"] as? Int ?? document.pageCount, document.pageCount)
            let attributes = document.documentAttributes ?? [:]
            var out: [String: Any] = ["pageCount": document.pageCount,
                                      "pages": from <= to ? (from...to).map { document.page(at: $0 - 1)?.string ?? "" } : []]
            if let title = attributes[PDFDocumentAttribute.titleAttribute] as? String { out["title"] = title }
            if let author = attributes[PDFDocumentAttribute.authorAttribute] as? String { out["author"] = author }
            return out
        case "render":
            let document = try open(call.string("path"))
            let number = call.args["page"] as? Int ?? 1
            guard let page = document.page(at: number - 1) else { throw WebGizmo.Problem("pdf.render: it has \(document.pageCount) pages") }
            let bounds = page.bounds(for: .mediaBox), width = call.number("width") ?? 1600
            let size = NSSize(width: width, height: width * bounds.height / max(bounds.width, 1))
            let image = page.thumbnail(of: size, for: .mediaBox)
            guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                throw WebGizmo.Problem("pdf.render: the page could not be drawn")
            }
            return try WebGizmoBridge.temporary(png, ext: "png")
        case "merge":
            let paths = call.args["paths"] as? [String] ?? []
            guard paths.count >= 2 else { throw WebGizmo.Problem("pdf.merge: give two PDFs or more") }
            let merged = PDFDocument()
            for path in paths {
                let document = try open(path)
                for index in 0..<document.pageCount {
                    if let page = document.page(at: index)?.copy() as? PDFPage { merged.insert(page, at: merged.pageCount) }
                }
            }
            let name = URL(fileURLWithPath: paths[0]).deletingPathExtension().lastPathComponent + " merged.pdf"
            guard let target = try ImageComponent.output(call, name: name) else { return call.string("out") }
            guard merged.write(to: target) else { throw WebGizmo.Problem("pdf.merge: writing \(target.path) failed") }
            return target.path
        case "compress":
            let url = WebGizmoBridge.url(call.string("path"), in: gizmo)
            let document = try open(call.string("path"))
            let name = url.deletingPathExtension().lastPathComponent + " compressed.pdf"
            guard let target = try ImageComponent.output(call, name: name) else { return ["path": call.string("out")] }
            let options: [PDFDocumentWriteOption: Any] = [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true]
            guard document.write(to: target, withOptions: options) else { throw WebGizmo.Problem("pdf.compress: writing \(target.path) failed") }
            func bytes(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0 }
            return ["path": target.path, "before": bytes(url), "after": bytes(target)]
        default:
            throw call.unknown()
        }
    }
}

/// A page loaded in a web view of its own, off screen, and drawn whole into a PDF.
@MainActor
final class PageToPDF: NSObject, WKNavigationDelegate {
    private var finished: CheckedContinuation<Void, Error>?

    static func render(_ url: URL, width: Double) async throws -> (Data, String) {
        let loader = PageToPDF()
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: 800))
        view.navigationDelegate = loader
        try await withCheckedThrowingContinuation { continuation in
            loader.finished = continuation
            view.load(URLRequest(url: url, timeoutInterval: 60))
        }
        // Pages that build themselves after load get a moment, then the frame grows to the whole page.
        try await Task.sleep(nanoseconds: 800_000_000)
        let height = (try? await view.evaluateJavaScript("Math.max(document.body.scrollHeight, document.documentElement.scrollHeight)") as? Double) ?? 800
        view.frame.size.height = min(max(height, 400), 30000)
        let title = (try? await view.evaluateJavaScript("document.title") as? String) ?? ""
        let data = try await view.pdf(configuration: WKPDFConfiguration())
        return (data, title.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finished?.resume(); finished = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finished?.resume(throwing: error); finished = nil }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finished?.resume(throwing: error); finished = nil
    }
}
