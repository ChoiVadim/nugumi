import AppKit
import QuickLookThumbnailing
import WebKit

/// Pictures the Mac draws, as URLs a page can put in `<img>` or a CSS mask:
/// `sf://trash?size=14&weight=semibold&color=%23ffffff` is an SF Symbol, the
/// glyph the ring and the tabs use; `thumb:///Users/me/a.pdf?size=128` is the
/// Quick Look thumbnail Finder shows for any file.
final class WebGizmoSchemes: NSObject, WKURLSchemeHandler {
    static let schemes = ["sf", "thumb"]
    private var live = Set<ObjectIdentifier>()

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        live.insert(id)
        guard let url = task.request.url else { return finish(task, nil) }
        let query = Dictionary(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.compactMap { item in
            item.value.map { (item.name, $0) } } ?? [], uniquingKeysWith: { $1 })
        let size = CGFloat(Double(query["size"] ?? "") ?? (url.scheme == "sf" ? 14 : 128))
        if url.scheme == "sf" {
            finish(task, Self.symbol(url.host ?? "", size: size, weight: Self.weights[query["weight"] ?? ""] ?? .regular,
                                     color: NSColor(hex: query["color"] ?? "#ffffff") ?? .white).map(Self.pointSized))
            return
        }
        let file = URL(fileURLWithPath: url.path.removingPercentEncoding ?? url.path)
        let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: size, height: size), scale: 2, representationTypes: .all)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] thumbnail, _ in
            let image = thumbnail?.nsImage ?? NSWorkspace.shared.icon(forFile: file.path)
            let bitmap = image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }
            let png = bitmap?.representation(using: .png, properties: [:]).map { data -> (Data, NSSize) in
                // Thumbnails come at twice the points asked for; fit the picture inside `size` points.
                let pixels = NSSize(width: bitmap?.pixelsWide ?? 1, height: bitmap?.pixelsHigh ?? 1)
                let scale = min(1, size / max(pixels.width / 2, pixels.height / 2))
                return (data, NSSize(width: pixels.width / 2 * scale, height: pixels.height / 2 * scale))
            }
            DispatchQueue.main.async { self?.finish(task, png.map(Self.pointSized)) }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        live.remove(ObjectIdentifier(task))
    }

    /// A 2× PNG inside an SVG the size of its points: `<img>` lays it out at its
    /// real size with no CSS, and it stays sharp on a Retina screen.
    private static func pointSized(_ picture: (png: Data, points: NSSize)) -> Data {
        let (w, h) = (String(format: "%.1f", picture.points.width), String(format: "%.1f", picture.points.height))
        return Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="\#(w)" height="\#(h)" viewBox="0 0 \#(w) \#(h)"><image width="\#(w)" height="\#(h)" href="data:image/png;base64,\#(picture.png.base64EncodedString())"/></svg>"#.utf8)
    }

    private func finish(_ task: any WKURLSchemeTask, _ svg: Data?) {
        // Answering a task WebKit already stopped raises an exception.
        guard live.remove(ObjectIdentifier(task)) != nil, let url = task.request.url else { return }
        guard let svg else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
        // Allowed from any origin, so a CSS mask (fetched with CORS) can use it too.
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "image/svg+xml", "Access-Control-Allow-Origin": "*"])!
        task.didReceive(response)
        task.didReceive(svg)
        task.didFinish()
    }

    private static let weights: [String: NSFont.Weight] = [
        "ultralight": .ultraLight, "thin": .thin, "light": .light, "regular": .regular, "medium": .medium,
        "semibold": .semibold, "bold": .bold, "heavy": .heavy, "black": .black,
    ]

    static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight, color: NSColor) -> (png: Data, points: NSSize)? {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration),
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 2), pixelsHigh: Int(image.size.height * 2),
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return bitmap.representation(using: .png, properties: [:]).map { ($0, image.size) }
    }
}

private extension NSColor {
    convenience init?(hex: String) {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((value >> 16) & 0xff) / 255, green: CGFloat((value >> 8) & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }
}
