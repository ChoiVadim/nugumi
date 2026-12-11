import AppKit

/// `gizmate.browser`: the tabs of the browsers that are running, through each
/// one's own scripting dictionary (macOS asks once per browser). Firefox and
/// its kin have none, so they are not in the list.
enum BrowserComponent: WebGizmoComponent {
    static let namespace = "browser"

    static let js = """
        browser: {
          tabs: (options = {}) => post('browser.tabs', options),
          focus: (tab) => post('browser.focus', { tabs: [tab] }),
          close: (tabs) => post('browser.close', { tabs: [].concat(tabs) }),
          run: (js, tab) => post('browser.run', { js: String(js), ...(tab ? { tab } : {}) }),
        },
    """

    static let docs = """
    // Browser tabs: Safari, Chrome, Arc, Aside, Brave, Edge, Vivaldi, Opera, Chromium, whichever are running (macOS asks once each; Firefox cannot be read)
    browser.tabs({app?: bundleID}?): Promise<{app, bundleID, window, index, title, url, active}[]>   // window by window, front first
    browser.focus(tab); browser.close(tabs)       // a tab or tabs as browser.tabs gave them
    browser.run(js, tab?): Promise<string>        // runs JavaScript in the page (the front browser's front tab, or tab) and returns its
        // last value as text (JSON for an object): document.designMode = 'on', a page's own data. Safari needs Develop › Allow
        // JavaScript from Apple Events, Chrome and its kin View › Developer › Allow JavaScript from Apple Events; the error says which
    """

    /// Bundle ID and the name its dictionary answers to; Safari names a tab's title `name`.
    static let browsers: [(id: String, name: String)] = [
        ("com.apple.Safari", "Safari"), ("com.google.Chrome", "Google Chrome"), ("company.thebrowser.Browser", "Arc"),
        ("com.brave.Browser", "Brave Browser"), ("com.microsoft.edgemac", "Microsoft Edge"), ("com.vivaldi.Vivaldi", "Vivaldi"),
        ("com.operasoftware.Opera", "Opera"), ("org.chromium.Chromium", "Chromium"), ("at.studio.AsideBrowser", "Aside"),
    ]

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "tabs":
            let wanted = call.args["app"] as? String
            let running = browsers.filter { browser in
                // A browser running without a window of its own (a test driver's) never answers.
                (wanted == nil || wanted == browser.id)
                    && NSRunningApplication.runningApplications(withBundleIdentifier: browser.id).contains { $0.activationPolicy == .regular }
            }
            var tabs: [[String: Any]] = []
            for browser in running {
                let result = await script(list, browser.name, browser.id == "com.apple.Safari" ? "safari" : "")
                guard let data = (result["stdout"] as? String)?.data(using: .utf8),
                      let found = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                    call.instance.log("browser.tabs: \(browser.name) could not be read: \(result["stderr"] as? String ?? "")")
                    continue
                }
                tabs += found.map { $0.merging(["app": browser.name, "bundleID": browser.id]) { $1 } }
            }
            return tabs
        case "run":
            let tab = call.args["tab"] as? [String: Any]
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
            let running = browsers.filter { browser in
                NSRunningApplication.runningApplications(withBundleIdentifier: browser.id).contains { $0.activationPolicy == .regular }
            }
            guard let browser = browsers.first(where: { $0.id == (tab?["bundleID"] as? String) })
                    ?? running.first(where: { $0.id == front }) ?? running.first else {
                throw WebGizmo.Problem("browser.run: no browser with a scripting dictionary is running")
            }
            guard call.acts("run JavaScript in \(browser.name)") else { return "" }
            let result = await script(run, browser.name, "\(tab?["window"] ?? "")", "\(tab?["index"] ?? "")", call.string("js"))
            guard result["code"] as? Int == 0 else {
                let error = (result["stderr"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let menu = browser.id == "com.apple.Safari" ? "Safari's Develop menu" : "\(browser.name)'s View › Developer menu"
                throw WebGizmo.Problem("browser.run: \(browser.name) would not run it (\(error)). Turn on Allow JavaScript from Apple Events in \(menu)")
            }
            // osascript prints a JXA string in quotes: the value is the JSON string inside them.
            let printed = (result["stdout"] as? String ?? "").trimmingCharacters(in: .newlines)
            return (try? JSONSerialization.jsonObject(with: Data(printed.utf8), options: .fragmentsAllowed) as? String) ?? printed
        case "focus", "close":
            let tabs = call.args["tabs"] as? [[String: Any]] ?? []
            guard call.acts("\(call.name) \(tabs.count) browser tabs") else { return true }
            // Highest index first, so closing one does not move the next.
            for tab in tabs.sorted(by: { ($0["index"] as? Int ?? 0) > ($1["index"] as? Int ?? 0) }) {
                guard let name = browsers.first(where: { $0.id == tab["bundleID"] as? String })?.name, let index = tab["index"] as? Int else {
                    throw WebGizmo.Problem("browser.\(call.name): pass tabs as browser.tabs() gave them")
                }
                let result = await script(call.name == "close" ? close : focus, name, "\(tab["window"] ?? "")", "\(index)")
                if result["code"] as? Int != 0 { throw WebGizmo.Problem("browser.\(call.name): \(result["stderr"] as? String ?? "")") }
            }
            return true
        default:
            throw call.unknown()
        }
    }

    private static func script(_ source: String, _ args: String...) async -> [String: Any] {
        await WebGizmoBridge.exec("osascript -l JavaScript -e \"$1\" \"${@:2}\"", args: [source] + args,
                                  cwd: FileManager.default.temporaryDirectory, stdin: nil, timeout: 10)
    }

    // One Apple event per property for every tab at once: per-tab calls take seconds on a big session.
    private static let list = """
    function run(argv) {
      const app = Application(argv[0]), safari = argv[1] === 'safari';
      const ids = app.windows.id(), urls = app.windows.tabs.url();
      const titles = safari ? app.windows.tabs.name() : app.windows.tabs.title();
      // Safari's tabs have no id, so its front tab is known by index; the others' by the active tab's id.
      let active = [], tabIDs = [];
      try {
        if (safari) active = app.windows.currentTab.index();
        else { tabIDs = app.windows.tabs.id(); active = app.windows.activeTab.id(); }
      } catch (e) {}
      const out = [];
      ids.forEach((id, w) => (urls[w] || []).forEach((url, t) => out.push({ window: id, index: t + 1,
        title: (titles[w] || [])[t] || '', url: url || '', active: safari ? active[w] === t + 1 : active[w] === (tabIDs[w] || [])[t] })));
      return JSON.stringify(out);
    }
    """

    private static let run = """
    function run(argv) {
      const app = Application(argv[0]), safari = argv[0] === 'Safari';
      const window = argv[1] ? app.windows.byId(isNaN(argv[1]) ? argv[1] : Number(argv[1])) : app.windows[0];
      const tab = argv[2] ? window.tabs[Number(argv[2]) - 1] : (safari ? window.currentTab : window.activeTab);
      const out = safari ? app.doJavaScript(argv[3], { in: tab }) : tab.execute({ javascript: argv[3] });
      return out === undefined || out === null ? '' : (typeof out === 'string' ? out : JSON.stringify(out));
    }
    """

    private static let close = """
    function run(argv) { Application(argv[0]).windows.byId(isNaN(argv[1]) ? argv[1] : Number(argv[1])).tabs[Number(argv[2]) - 1].close(); }
    """

    private static let focus = """
    function run(argv) {
      const app = Application(argv[0]), window = app.windows.byId(isNaN(argv[1]) ? argv[1] : Number(argv[1]));
      const tab = window.tabs[Number(argv[2]) - 1];
      if (argv[0] === 'Safari') window.currentTab = tab;
      else if (argv[0] === 'Arc') tab.select();
      else window.activeTabIndex = Number(argv[2]);
      window.index = 1;
      app.activate();
    }
    """
}
