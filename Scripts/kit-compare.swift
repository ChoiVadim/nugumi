// The gizmo kit beside AppKit's own controls, on the same glass, for a blind
// "which one is Apple's" check. Draws one panel of real NSControls and one
// WKWebView of the kit's CSS with the same controls at the same places, and
// writes native.png and web.png (plus sizes.txt, AppKit's own measurements).
//
//   swiftc -O Scripts/kit-compare.swift -o /tmp/kit-compare
//   /tmp/kit-compare Sources/Gizmate/Web/WebGizmoAssets.swift /tmp/kit-out
import AppKit
import WebKit

let args = CommandLine.arguments
let source = try! String(contentsOfFile: args[1], encoding: .utf8)
let out = URL(fileURLWithPath: args[2]); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
// The kit's CSS, as WebGizmoAssets.css holds it.
let cssStart = source.range(of: "private static let css = \"\"\"\n")!.upperBound
let css = String(source[cssStart...].prefix { _ in true }.components(separatedBy: "\n    \"\"\"")[0])
    .replacingOccurrences(of: "\n    ", with: "\n")
    // AppKit's regular controls are the kit's shapes in a window of 18px or less; at 24px they turn capsules.
    .replacingOccurrences(of: "__RADIUS__", with: "12")
    .replacingOccurrences(of: "__ACCENT__", with: { () -> String in
        let c = NSColor.controlAccentColor.usingColorSpace(.sRGB)!
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255)) }())

let size = NSSize(width: 440, height: 300)
let rowH: CGFloat = 32, top: CGFloat = 12
// kind, column x, row, width (0 = the control's own)
let specs: [(String, CGFloat, Int, CGFloat)] = [
    ("button", 16, 0, 0), ("primary", 230, 0, 0),
    ("destructive", 16, 1, 0), ("popup", 230, 1, 0),
    ("switchOff", 16, 2, 0), ("switchOn", 84, 2, 0), ("checkOff", 230, 2, 0),
    ("checkOn", 16, 3, 0), ("radioOn", 230, 3, 0),
    ("slider", 16, 4, 190), ("segmented", 230, 4, 0),
    ("field", 16, 5, 190), ("search", 230, 5, 190),
    ("progress", 16, 6, 190), ("large", 230, 6, 0),
    ("disabled", 16, 7, 0), ("radioOff", 230, 7, 0),
]

func native(_ kind: String) -> NSView {
    switch kind {
    case "button": return NSButton(title: "Edit Controls", target: nil, action: nil)
    case "primary": let b = NSButton(title: "Install", target: nil, action: nil); b.keyEquivalent = "\r"; return b
    case "destructive": let b = NSButton(title: "Move to Trash", target: nil, action: nil); b.hasDestructiveAction = true; return b
    case "popup": let p = NSPopUpButton(); p.addItems(withTitles: ["Built-in Display", "Studio Display"]); return p
    case "switchOff": return NSSwitch()
    case "switchOn": let s = NSSwitch(); s.state = .on; return s
    case "checkOff": return NSButton(checkboxWithTitle: "Wi-Fi", target: nil, action: nil)
    case "checkOn": let b = NSButton(checkboxWithTitle: "Show in Menu Bar", target: nil, action: nil); b.state = .on; return b
    case "radioOn": let b = NSButton(radioButtonWithTitle: "Automatic", target: nil, action: nil); b.state = .on; return b
    case "radioOff": return NSButton(radioButtonWithTitle: "Low Power", target: nil, action: nil)
    case "slider": return NSSlider(value: 40, minValue: 0, maxValue: 100, target: nil, action: nil)
    case "segmented": let s = NSSegmentedControl(labels: ["Day", "Week", "Month"], trackingMode: .selectOne, target: nil, action: nil); s.selectedSegment = 0; return s
    case "field": let f = NSTextField(); f.placeholderString = "Name"; f.bezelStyle = .roundedBezel; return f
    case "search": let f = NSSearchField(); f.placeholderString = "Search"; return f
    case "progress": let p = NSProgressIndicator(); p.style = .bar; p.isIndeterminate = false; p.doubleValue = 60; return p
    case "large": let b = NSButton(title: "Charge to Full Now", target: nil, action: nil); b.controlSize = .large; return b
    case "disabled": let b = NSButton(title: "Disabled", target: nil, action: nil); b.isEnabled = false; return b
    default: fatalError(kind)
    }
}

func html(_ kind: String) -> String {
    switch kind {
    case "button": return "<button>Edit Controls</button>"
    case "primary": return "<button class=\"primary\">Install</button>"
    case "destructive": return "<button class=\"destructive\">Move to Trash</button>"
    case "popup": return "<select><option>Built-in Display</option><option>Studio Display</option></select>"
    case "switchOff": return "<input type=\"checkbox\" switch>"
    case "switchOn": return "<input type=\"checkbox\" switch checked>"
    case "checkOff": return "<label><input type=\"checkbox\"> Wi-Fi</label>"
    case "checkOn": return "<label><input type=\"checkbox\" checked> Show in Menu Bar</label>"
    case "radioOn": return "<label><input type=\"radio\" checked> Automatic</label>"
    case "radioOff": return "<label><input type=\"radio\"> Low Power</label>"
    case "slider": return "<input type=\"range\" value=\"40\" style=\"width:100%;--value:40%\">"
    case "segmented": return "<div class=\"segmented\"><button class=\"selected\">Day</button><button>Week</button><button>Month</button></div>"
    case "field": return "<input placeholder=\"Name\" style=\"width:100%\">"
    case "search": return "<input type=\"search\" placeholder=\"Search\" style=\"width:100%\">"
    case "progress": return "<progress value=\"0.6\"></progress>"
    case "large": return "<button class=\"large\">Charge to Full Now</button>"
    case "disabled": return "<button disabled>Disabled</button>"
    default: fatalError(kind)
    }
}

/// `sf://name?size=&weight=&color=`, as Gizmate answers it.
/// A panel that can be key, so the default button and the accent draw as in use.
final class KeyPanel: NSPanel { override var canBecomeKey: Bool { true } }

final class Symbols: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let url = task.request.url!
        let q = Dictionary(URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        let weights: [String: NSFont.Weight] = ["light": .light, "regular": .regular, "medium": .medium, "semibold": .semibold, "bold": .bold, "heavy": .heavy, "black": .black]
        let hex = (q["color"] ?? "#ffffff").dropFirst()
        let v = Int(hex, radix: 16) ?? 0xffffff
        let color = NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        let config = NSImage.SymbolConfiguration(pointSize: CGFloat(Double(q["size"] ?? "14") ?? 14), weight: weights[q["weight"] ?? ""] ?? .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let image = NSImage(systemSymbolName: url.host ?? "", accessibilityDescription: nil)!.withSymbolConfiguration(config)!
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 2), pixelsHigh: Int(image.size.height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size)); NSGraphicsContext.restoreGraphicsState()
        let (w, h) = (String(format: "%.1f", image.size.width), String(format: "%.1f", image.size.height))
        let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="\#(w)" height="\#(h)" viewBox="0 0 \#(w) \#(h)"><image width="\#(w)" height="\#(h)" href="data:image/png;base64,\#(rep.representation(using: .png, properties: [:])!.base64EncodedString())"/></svg>"#
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/svg+xml", "Access-Control-Allow-Origin": "*"])!)
        task.didReceive(Data(svg.utf8)); task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

/// One window as Gizmate draws its panels: HUD glass over a fixed backdrop. Both halves
/// live in it, so they share the glass and the key state exactly.
let window = KeyPanel(contentRect: NSRect(x: 20, y: 200, width: size.width * 2, height: size.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
window.appearance = NSAppearance(named: .darkAqua)
window.level = .statusBar
let backdrop = NSView(frame: NSRect(x: 0, y: 0, width: size.width * 2, height: size.height)); backdrop.wantsLayer = true
backdrop.layer!.backgroundColor = NSColor(srgbRed: 0.20, green: 0.24, blue: 0.32, alpha: 1).cgColor
window.contentView = backdrop
func half(_ x: CGFloat) -> NSVisualEffectView {
    let glass = NSVisualEffectView(frame: NSRect(x: x, y: 0, width: size.width, height: size.height))
    glass.material = .hudWindow; glass.blendingMode = .withinWindow; glass.state = .active
    backdrop.addSubview(glass)
    return glass
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let leftGlass = half(0), rightGlass = half(size.width)
// An empty web view under the native controls too, so both sides sit on exactly the same glass.
let blank = WKWebView(frame: leftGlass.bounds); blank.setValue(false, forKey: "drawsBackground"); leftGlass.addSubview(blank)
blank.loadHTMLString("<html style=\"color-scheme:dark;background:transparent\"></html>", baseURL: nil)
var sizes = ""
for (kind, x, row, width) in specs {
    let view = native(kind)
    let fit = view.fittingSize
    let w = width > 0 ? width : fit.width
    view.frame = NSRect(x: x, y: size.height - top - CGFloat(row + 1) * rowH + (rowH - fit.height) / 2, width: w, height: fit.height)
    leftGlass.addSubview(view)
    sizes += "\(kind): \(Int(fit.width))×\(Int(fit.height))\n"
}
let cells = specs.map { kind, x, row, width in
    "<div style=\"position:absolute;left:\(Int(x))px;top:\(Int(top + CGFloat(row) * rowH))px;height:\(Int(rowH))px;\(width > 0 ? "width:\(Int(width))px;" : "")display:flex;align-items:center\">\(html(kind))</div>"
}.joined(separator: "\n")
let page = "<!doctype html><html><head><style>\(css)\nlabel{display:inline-flex;align-items:center;gap:6px}</style></head><body>\(cells)</body></html>"
try! page.write(to: out.appending(path: "page.html"), atomically: true, encoding: .utf8)
let config = WKWebViewConfiguration(); config.setURLSchemeHandler(Symbols(), forURLScheme: "sf")
let web = WKWebView(frame: rightGlass.bounds, configuration: config)
web.setValue(false, forKey: "drawsBackground")
rightGlass.addSubview(web)
web.loadHTMLString(page, baseURL: nil)
try! sizes.write(to: out.appending(path: "sizes.txt"), atomically: true, encoding: .utf8)
// Each control's cell, in points from the top left, for a probe to measure both sides in.
try! specs.map { kind, x, row, width in "\(kind) \(Int(x) - 4) \(Int(top + CGFloat(row) * rowH)) \(Int(width > 0 ? width + 8 : 200)) \(Int(rowH))" }
    .joined(separator: "\n").write(to: out.appending(path: "cells.txt"), atomically: true, encoding: .utf8)
// Key and active, as a ring window is while it is used: inactive AppKit controls go grey.
app.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil); window.makeFirstResponder(nil)

/// The window's left half as a PNG. The glass's faint dither depends on where in the window it
/// is, so both sides are pictured in the same half: comparing two halves leaks which is which.
func captureLeftHalf(_ name: String) {
    let shot = out.appending(path: "both.png")
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    task.arguments = ["-x", "-o", "-l\(window.windowNumber)", shot.path]
    try! task.run(); task.waitUntilExit()
    let image = NSBitmapImageRep(data: try! Data(contentsOf: shot))!.cgImage!
    let rep = NSBitmapImageRep(cgImage: image.cropping(to: CGRect(x: 0, y: 0, width: image.width / 2, height: image.height))!)
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appending(path: "\(name).png"))
}

DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
    // An inactive window draws AppKit's controls grey: that capture would compare the wrong thing.
    guard app.isActive, window.isKeyWindow else { print("not key; retry while input is idle"); exit(2) }
    captureLeftHalf("native")
    // Swap the halves: the page goes left, AppKit's controls right.
    let controls = leftGlass.subviews.filter { $0 !== blank }
    controls.forEach { rightGlass.addSubview($0) }
    web.removeFromSuperview(); leftGlass.addSubview(web)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        guard app.isActive, window.isKeyWindow else { print("not key; retry while input is idle"); exit(2) }
        captureLeftHalf("web")
        exit(0)
    }
}
app.run()
