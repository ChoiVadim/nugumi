import AppKit
import Vision

/// `gizmate.pickColor` and `gizmate.barcodes`: the macOS eyedropper, and
/// QR codes and barcodes read out of a picture on this Mac.
enum PickComponent: WebGizmoComponent {
    static let namespace = "pick"

    static let js = """
        pickColor: () => post('pick.color'),
        barcodes: (path) => post('pick.barcodes', { path: String(path) }),
    """

    static let docs = """
    // Picking from the screen
    pickColor(): Promise<{hex, r, g, b, alpha} | null>   // the system eyedropper with its magnifier; sRGB, 0–255; null on Esc
    barcodes(path): Promise<{payload, symbology, x, y, width, height}[]>   // QR, EAN, Code 128, Data Matrix...; boxes 0–1 from top-left
        // with screenshot('area') this is "scan a QR code on screen"
    """

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "color":
            if call.preview { return ["hex": "#3478F6", "r": 52, "g": 120, "b": 246, "alpha": 1] }
            call.instance.interacting += 1
            defer { call.instance.interacting -= 1 }
            let picked: NSColor? = await withCheckedContinuation { continuation in
                NSColorSampler().show { continuation.resume(returning: $0) }
            }
            guard let color = picked?.usingColorSpace(.sRGB) else { return NSNull() }
            let (r, g, b) = (Int((color.redComponent * 255).rounded()), Int((color.greenComponent * 255).rounded()), Int((color.blueComponent * 255).rounded()))
            return ["hex": String(format: "#%02X%02X%02X", r, g, b), "r": r, "g": g, "b": b, "alpha": color.alphaComponent]
        case "barcodes":
            let url = WebGizmoBridge.url(call.string("path"), in: call.instance.gizmo)
            return try await Task.detached { () throws -> [[String: Any]] in
                guard let image = NSImage(contentsOf: url), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    throw WebGizmo.Problem("barcodes: \(url.lastPathComponent) is not a picture")
                }
                let request = VNDetectBarcodesRequest()
                try VNImageRequestHandler(cgImage: cg).perform([request])
                return (request.results ?? []).compactMap { code in
                    guard let payload = code.payloadStringValue else { return nil }
                    let box = code.boundingBox
                    return ["payload": payload, "symbology": code.symbology.rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: ""),
                            "x": box.minX, "y": 1 - box.maxY, "width": box.width, "height": box.height]
                }
            }.value
        default:
            throw call.unknown()
        }
    }
}
