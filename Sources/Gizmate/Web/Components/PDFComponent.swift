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
        },
    """

    static let docs = """
    // PDFs (the originals are never changed; out works as in image.convert)
    pdf.text(path, {from?, to?}?): Promise<{pageCount, pages: string[], title?, author?}>   // the text layer, a page each; from/to count from 1
        // a scanned page has none: render it and use ocr
    pdf.render(path, {page?: 1, width?: 1600}?): Promise<path>   // one page as a PNG
    pdf.merge(paths, {out?}?): Promise<path>      // one PDF, in the order given
    pdf.compress(path, {out?}?): Promise<{path, before, after}>   // pictures re-saved as JPEG for the screen; bytes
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
