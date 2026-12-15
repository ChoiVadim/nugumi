import CoreGraphics
// Prints the owner of the topmost on-screen window at a point, in global top-left coordinates (cliclick's):
// `swift Scripts/window-at.swift 1698 608` says "Gizmate" only when a click there lands on Gizmate. Gate every
// synthetic click on it: a dock that failed to open once sent a test's ⌘-clicks into the person's browser.
let a = CommandLine.arguments
guard a.count == 3, let x = Double(a[1]), let y = Double(a[2]) else { print("usage: topwin x y"); exit(2) }
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list where (w[kCGWindowLayer as String] as? Int ?? 0) < 1000 {
    guard let b = w[kCGWindowBounds as String] as? [String: Double],
          let r = Optional(CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)),
          r.contains(CGPoint(x: x, y: y)), (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
    print(w[kCGWindowOwnerName as String] as? String ?? "?")
    exit(0)
}
print("none")
