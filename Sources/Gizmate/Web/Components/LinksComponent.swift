import AppKit

/// `gizmate.links`: Gizmate as the default browser, handing each web link to
/// the browser a gizmo picks for it (GitHub in Safari, work sites in Chrome).
/// The browser that was the default before stays the one links fall back to.
enum LinksComponent: WebGizmoComponent {
    static let namespace = "links"

    static let js = """
        links: {
          route: (fn) => {
            listeners['link'] = [async (e) => {
              let app = null;
              try { app = await fn(e.url, e.from) } catch (err) { console.error('links.route: ' + (err.message || err)) }
              post('links.open', { id: e.id, app: app || null });
            }];
            return post('links.listen');
          },
          status: () => post('links.status'),
          makeDefault: () => post('links.makeDefault'),
        },
    """

    static let docs = """
    // Web links: Gizmate as the default browser, routing each link to the browser a gizmo picks
    links.route((url, from) => bundleID | null | Promise)   // every http(s) link opened anywhere on the Mac comes here first; from
        // is {name, bundleID} of the app it was clicked in. Return a browser's bundle ID (even with a Chrome profile: open it yourself
        // with open(url, {app, args}) and return 'handled'), or null for the fallback browser. One gizmo routes; it must be resident
    links.status(): Promise<{isDefault, fallback: {name, bundleID}}>   // whether Gizmate is the default browser, and where links go otherwise
    links.makeDefault(): Promise<true>            // asks macOS to make Gizmate the default browser (the person confirms once);
        // the browser that was the default becomes the fallback. Only the installed app can be one
    """

    private static weak var router: WebGizmoInstance?
    private static var waiting: [String: (url: URL, timer: Timer)] = [:]
    private static let fallbackKey = "com.gizmate.app.links.fallback"

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "listen":
            if !call.preview { router = call.instance }
            return true
        case "open":
            guard let (url, timer) = waiting.removeValue(forKey: call.string("id")) else { return false }
            timer.invalidate()
            let app = call.args["app"] as? String
            if app != "handled" { open(url, in: app) }
            return true
        case "status":
            let fallback = fallbackBrowser()
            let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: fallback).map { FileManager.default.displayName(atPath: $0.path) } ?? fallback
            return ["isDefault": NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!).flatMap { Bundle(url: $0)?.bundleIdentifier } == Bundle.main.bundleIdentifier,
                    "fallback": ["name": name.replacingOccurrences(of: ".app", with: ""), "bundleID": fallback]]
        case "makeDefault":
            guard call.app.isRunningFromAppBundle, let me = Bundle.main.bundleIdentifier else {
                throw WebGizmo.Problem("links.makeDefault: only the installed Gizmate can be the default browser, not a development build")
            }
            guard call.acts("make Gizmate the default browser") else { return true }
            if let current = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!).flatMap({ Bundle(url: $0)?.bundleIdentifier }),
               current != me {
                UserDefaults.standard.set(current, forKey: fallbackKey)
            }
            for scheme in ["http", "https"] {
                try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
            }
            return true
        default:
            throw call.unknown()
        }
    }

    /// A web link macOS handed Gizmate as the default browser: to the routing gizmo, or straight on.
    @MainActor
    static func route(_ url: URL, fromPID pid: pid_t?) {
        let source = pid.flatMap(NSRunningApplication.init(processIdentifier:))
        // Gizmate's own opens (a gizmo's open(url)) go straight on, or they would come back here.
        guard let router, source?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return open(url, in: nil) }
        let id = UUID().uuidString
        // A page that does not answer in time does not keep the link from opening.
        let timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { _ in
            MainActor.assumeIsolated { if waiting.removeValue(forKey: id) != nil { open(url, in: nil) } }
        }
        waiting[id] = (url, timer)
        router.emit("link", ["id": id, "url": url.absoluteString,
                             "from": ["name": source?.localizedName ?? "", "bundleID": source?.bundleIdentifier ?? ""]])
    }

    private static func fallbackBrowser() -> String {
        UserDefaults.standard.string(forKey: fallbackKey) ?? "com.apple.Safari"
    }

    @MainActor
    private static func open(_ url: URL, in app: String?) {
        let me = Bundle.main.bundleIdentifier
        let chosen = [app, fallbackBrowser(), "com.apple.Safari"].compactMap { $0 }.first { $0 != me && NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        guard let chosen, let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: chosen) else { return }
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
    }
}
