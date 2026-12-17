// Draws what the app's own URL schemes give a gizmo page, for render.py:
//   macimage sf <name> <pointSize> <weight> <out.png>   an SF Symbol, white, at 2x
//   macimage icon <path> <size> <out.png>               Finder's icon or picture for a file, at 2x
import AppKit

func save(_ image: NSImage, _ px: NSSize, _ out: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px.width), pixelsHigh: Int(px.height), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(origin: .zero, size: px))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
}

let a = CommandLine.arguments
if a[1] == "sf" {
    let weights: [String: NSFont.Weight] = ["ultralight": .ultraLight, "thin": .thin, "light": .light, "regular": .regular,
                                           "medium": .medium, "semibold": .semibold, "bold": .bold, "heavy": .heavy, "black": .black]
    let config = NSImage.SymbolConfiguration(pointSize: CGFloat(Double(a[3]) ?? 13) * 2, weight: weights[a[4]] ?? .regular)
        .applying(.init(paletteColors: [.white]))
    let img = (NSImage(systemSymbolName: a[2], accessibilityDescription: nil) ?? NSImage(systemSymbolName: "questionmark", accessibilityDescription: nil)!)
        .withSymbolConfiguration(config)!
    save(img, img.size, a[5])
} else {
    let side = CGFloat(Double(a[3]) ?? 128) * 2
    let img = NSImage(contentsOfFile: a[2]).flatMap { ["png", "jpg", "jpeg", "heic"].contains(URL(fileURLWithPath: a[2]).pathExtension.lowercased()) ? $0 : nil }
        ?? NSWorkspace.shared.icon(forFile: a[2])
    let s = img.size, k = min(side / max(s.width, 1), side / max(s.height, 1))
    save(img, NSSize(width: (s.width * k).rounded(), height: (s.height * k).rounded()), a[4])
}
