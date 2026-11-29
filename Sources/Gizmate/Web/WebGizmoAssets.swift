import Foundation

/// The page-side half of a web gizmo: `window.gizmate`, the console capture,
/// a localStorage of its own, the house style, and the README an agent reads.
enum WebGizmoAssets {
    static let sampleSelection = "Gizmate preview: this is sample selected text. Lunch with Sam on Friday at 12:30 costs $42."

    @MainActor
    static func bridgeScript(gizmo: WebGizmo, mode: WebGizmoInstance.Mode, storage: [String: String]) -> String {
        let info: [String: Any] = ["id": gizmo.id, "name": gizmo.name, "place": gizmo.place.rawValue,
                                   "mode": mode.rawValue, "preview": mode == .preview]
        return script
            .replacingOccurrences(of: "__GIZMO__", with: json(info))
            .replacingOccurrences(of: "__STORAGE__", with: json(storage))
            .replacingOccurrences(of: "__CSS__", with: json(css))
    }

    private static func json(_ value: Any) -> String {
        if let s = value as? String, let data = try? JSONSerialization.data(withJSONObject: [s]) {
            return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
        }
        return (try? JSONSerialization.data(withJSONObject: value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    private static let script = #"""
    (() => {
      const handlers = window.webkit.messageHandlers;
      const post = (m, a) => handlers.gizmate.postMessage({ m, a: a ?? {} });
      const say = (level, text) => { try { handlers.gizmateLog.postMessage({ level, text }) } catch (_) {} };
      const fmt = (v) => v instanceof Error ? (v.stack ? `${v.message}\n${v.stack}` : String(v))
        : typeof v === 'string' ? v : (() => { try { return JSON.stringify(v) } catch (_) { return String(v) } })();
      for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
        const original = console[level].bind(console);
        console[level] = (...args) => { say(level, args.map(fmt).join(' ')); original(...args) };
      }
      window.addEventListener('error', (e) => say('error', `${e.message} (${(e.filename || '').split('/').pop()}:${e.lineno}:${e.colno})`));
      window.addEventListener('unhandledrejection', (e) => say('error', 'unhandled rejection: ' + fmt(e.reason)));

      // A localStorage of this gizmo's own, kept in .gizmate/storage.json.
      const data = __STORAGE__;
      const save = () => handlers.gizmateStore.postMessage(JSON.stringify(data));
      const has = (k) => Object.prototype.hasOwnProperty.call(data, k);
      const api = {
        getItem: (k) => has(String(k)) ? data[String(k)] : null,
        setItem: (k, v) => { data[String(k)] = String(v); save() },
        removeItem: (k) => { delete data[String(k)]; save() },
        clear: () => { for (const k of Object.keys(data)) delete data[k]; save() },
        key: (i) => Object.keys(data)[i] ?? null,
        get length() { return Object.keys(data).length },
      };
      const storage = new Proxy(api, {
        get: (t, p) => (p in t ? t[p] : (typeof p === 'string' && has(p) ? data[p] : undefined)),
        set: (t, p, v) => { api.setItem(p, v); return true },
        deleteProperty: (t, p) => { api.removeItem(p); return true },
        has: (t, p) => p in t || has(p),
        ownKeys: () => Object.keys(data),
        getOwnPropertyDescriptor: (t, p) => has(p) ? { value: data[p], enumerable: true, configurable: true, writable: true } : undefined,
      });
      try { Object.defineProperty(window, 'localStorage', { get: () => storage, configurable: true }) }
      catch (e) { say('warn', 'localStorage: ' + e) }

      const listeners = {};
      window.gizmate = {
        ...__GIZMO__,
        selection: () => post('selection'),
        finderSelection: () => post('finderSelection'),
        frontApp: () => post('frontApp'),
        clipboard: {
          read: () => post('clipboard.read'),
          write: (value) => post('clipboard.write', typeof value === 'string' ? { text: value } : value),
        },
        paste: (text) => post('paste', { text: String(text) }),
        screenshot: (mode = 'area') => post('screenshot', { mode }),
        ask: (prompt = '') => post('ask', { prompt: String(prompt) }),
        dictate: () => post('dictate'),
        llm: (prompt, options = {}) => post('llm', { prompt: String(prompt), ...options }),
        notify: (title, body = '') => post('notify', { title: String(title), body: String(body) }),
        speak: (text, options = {}) => post('speak', { text: String(text), ...options }),
        open: (target) => post('open', { target: String(target) }),
        reveal: (path) => post('reveal', { path: String(path) }),
        exec: (command, options = {}) => post('exec', { command: String(command), ...options }),
        fs: {
          read: (path, options = {}) => post('fs.read', { path: String(path), ...options }),
          write: (path, data, options = {}) => post('fs.write', { path: String(path), data: String(data), ...options }),
          list: (path, options = {}) => post('fs.list', { path: String(path), ...options }),
        },
        notes: { add: (text, title = '') => post('notes.add', { text: String(text), title: String(title) }) },
        fileURL: (path) => 'file://' + String(path).split('/').map(encodeURIComponent).join('/'),
        close: () => post('close'),
        resize: (width, height) => post('resize', { width, height }),
        on: (event, fn) => { (listeners[event] ||= []).push(fn); if (event === 'clipboard') post('subscribe', { event }) },
        _emit: (event, payload) => { for (const fn of listeners[event] || []) { try { fn(payload) } catch (e) { say('error', fmt(e)) } } },
      };

      // The house style, at zero specificity: any rule the page writes wins.
      document.addEventListener('DOMContentLoaded', () => {
        const style = document.createElement('style');
        style.textContent = __CSS__;
        document.head.prepend(style);
      });
    })();
    """#

    /// DESIGN.md §2, §3 and §21, as CSS: the dark glass the page sits on.
    private static let css = """
    :root { color-scheme: dark; --ink: #fff; --ink-2: #bdbdbd; --ink-3: #8c8c8c; --card: rgba(255,255,255,.06);
      --fill: rgba(255,255,255,.08); --hairline: rgba(255,255,255,.10); --accent: #c9c9c9;
      --accent-soft: rgba(255,255,255,.18); --danger: #ff8c8c; }
    :where(html, body) { margin: 0; background: transparent; color: var(--ink);
      font: 13px/1.4 -apple-system, system-ui, sans-serif; -webkit-font-smoothing: antialiased; }
    :where(body) { padding: 12px; box-sizing: border-box; }
    :where(*, *::before, *::after) { box-sizing: border-box; }
    :where(h1) { font-size: 15px; font-weight: 600; margin: 0 0 8px; }
    :where(h2, h3) { font-size: 14px; font-weight: 500; margin: 0 0 6px; }
    :where(p) { margin: 0 0 8px; }
    :where(small, .secondary) { color: var(--ink-2); font-size: 12px; }
    :where(.tertiary) { color: var(--ink-3); font-size: 11.5px; }
    :where(button) { font: 500 13px -apple-system, system-ui, sans-serif; color: var(--ink); background: var(--fill);
      border: 1px solid var(--hairline); border-radius: 9px; padding: 5px 12px; }
    :where(button:hover) { background: var(--accent-soft); }
    :where(button:active) { background: rgba(255,255,255,.24); }
    :where(button:disabled) { color: var(--ink-3); background: var(--card); }
    :where(input, textarea, select) { font: 13px -apple-system, system-ui, sans-serif; color: var(--ink);
      background: rgba(255,255,255,.05); border: 1px solid var(--hairline); border-radius: 9px; padding: 6px 9px; outline: none; }
    :where(input:focus, textarea:focus, select:focus) { border-color: var(--accent); }
    :where(.card) { background: var(--fill); border: 1px solid var(--hairline); border-radius: 14px; padding: 10px 12px; }
    :where(hr) { border: 0; height: 1px; background: var(--hairline); }
    :where(a) { color: var(--ink); }
    :where(code, pre, kbd) { font: 12px ui-monospace, SFMono-Regular, Menlo, monospace; }
    :where(pre) { white-space: pre-wrap; background: var(--card); padding: 8px 10px; border-radius: 9px; margin: 0 0 8px; }
    :where(.error) { color: var(--danger); font-size: 12px; }
    ::-webkit-scrollbar { width: 6px; height: 6px; }
    ::-webkit-scrollbar-thumb { background: rgba(255,255,255,.2); border-radius: 3px; }
    """

    static let readme = #"""
    # Gizmate gizmos

    Every folder here is a tool on this Mac. Gizmate watches this folder: create
    or save a file and the gizmo (re)loads within a second. There is nothing to
    register, install or approve.

    ```
    ~/Gizmos/<id>/        the id is the folder name: lowercase-with-dashes
      gizmo.json          where it lives (below)
      index.html          the whole tool: HTML, CSS, JavaScript, any library from a CDN
      ...                 anything else: scripts, images, a main.py
      test.json           optional: the inputs a preview uses (below)
      .gizmate/           written by Gizmate: log.txt, preview.png, storage.json
    ```

    ## gizmo.json

    ```json
    { "name": "Title Case", "icon": "textformat", "place": "ring" }
    ```

    - `name`: what the person sees.
    - `icon`: an SF Symbol name, or a .svg/.png file in the folder.
    - `place`: where it lives.
      - `"ring"`: a button on the ring the person opens over selected text or
        with a shortcut. Each press loads index.html fresh, in a small window at
        the pointer, with the selection captured at the press.
        `"window": false` runs it with no window, for a tool that only acts;
        call `gizmate.close()` when done.
        `"size": [w, h]` sets the window (default 360×280); `gizmate.resize` changes it.
      - `"left"`, `"right"`, `"top"`: a tab on that screen edge; hovering the
        edge opens the page as a panel (sides about 360 wide and tall,
        top about 640×320). The page is loaded once, when Gizmate starts and
        on every save, and stays running while the panel is closed: timers,
        listeners and fetches keep going.
      - `"background"`: no UI at all; like an edge page that is never shown.

    ## The page

    It sits on dark glass. `body` is transparent with 12px padding and white
    13px system text; `button`, `input`, `textarea`, `select`, `pre`, `.card`,
    `.secondary`, `.tertiary` and `.error` are already styled to match Gizmate,
    and CSS variables `--ink --ink-2 --ink-3 --card --fill --hairline --accent
    --danger` are defined. Your own CSS overrides any of it. Keep it compact:
    the window or the tab already shows the gizmo's name, so no title bar.

    - Persist with `localStorage`: it is this gizmo's own and survives restarts.
    - `fetch()` works against any site (no CORS from here).
    - `<img src>` takes any local file through `gizmate.fileURL(path)`.
    - A link opens in the browser.
    - An edge page is always current on its own: refresh with `setInterval`, or
      `gizmate.on('show', ...)` when its panel opens. Never a refresh button.

    ## window.gizmate

    Every method returns a Promise and rejects with a readable message.

    ```ts
    gizmate.id; gizmate.name; gizmate.place; gizmate.preview   // preview: true in a test render
    // What the person has
    selection(): Promise<string>                  // selected text ("" if none). Ring: captured at the press
    finderSelection(): Promise<string[]>          // paths selected in Finder (or files on the clipboard)
    frontApp(): Promise<{name, bundleID, pid} | null>   // the app the person is in
    clipboard.read(): Promise<{text?, image?, file?}>   // image: path of a PNG; file: a copied file's path
    screenshot(mode?: 'area' | 'text' | 'screen' | 'draw' | 'drawArea'): Promise<{path, text?} | null>
        // area: the person drags a rectangle; text: same, plus the text in it (OCR);
        // screen: the display under the pointer, no interaction;
        // draw: the person draws on the whole screen; drawArea: drags an area, then draws. null if cancelled
    ask(prompt?: string): Promise<string | null>  // a one-line text box at the pointer; null if dismissed
    dictate(): Promise<string | null>             // speech to text
    // Doing things for them
    paste(text): Promise<true>                    // types into the app they were in, replacing its selection
    clipboard.write(text | {text} | {image: path | dataURL}): Promise<true>
    notify(title, body?): Promise<true>
    speak(text, {language?: 'ko-KR', rate?: 'slow' | 'normal' | 'fast'}?): Promise<true>
    open(urlOrPath): Promise<boolean>             // a URL in the browser, a file in its app
    reveal(path): Promise<true>                   // select it in Finder
    notes.add(text, title?): Promise<string>      // a note in Gizmate's notes
    // Thinking
    llm(prompt, {system?, images?: string[], model?: 'fast' | 'standard' | 'deep'}?): Promise<string>
        // the person's own model from Gizmate Settings; images: paths or data URLs
    // Anything else
    exec(command, {args?, cwd?, stdin?, timeout?}?): Promise<{code, stdout, stderr}>
        // zsh -c command, args as "$1" "$2"...; cwd defaults to the gizmo folder; timeout seconds (120)
    fs.read(path, {encoding?: 'utf8' | 'base64'}?): Promise<string>
    fs.write(path, data, {encoding?, append?}?): Promise<true>   // creates folders
    fs.list(path, {hidden?}?): Promise<{name, path, isDirectory, size, modified, created}[]>   // ms timestamps
        // paths: absolute, ~/..., or relative to the gizmo folder
    // The gizmo itself
    on('clipboard', ({text?, image?, file?}) => void)   // every copy the person makes, while loaded
    on('show', () => void)                        // an edge panel opened
    close(): Promise<true>                        // ends a ring press (window or not)
    resize(width, height): Promise<true>          // a ring window
    fileURL(path): string
    ```

    Python, or any other program: write the script into the folder and run it
    with `exec`, e.g. `gizmate.exec('uv run main.py "$1"', {args: [path]})`
    (`uv` reads PEP 723 dependencies from the script itself). Run it yourself in
    your own shell before wiring it in.

    Another app: `exec('osascript -e ...')` for apps with a scripting dictionary
    (Music, Finder, Safari, Mail, Calendar, Reminders, System Events'
    appearance). macOS asks the person once per app. Never script clicks or
    keystrokes.

    ## Check your work: read .gizmate after every save

    About a second after each save Gizmate writes:

    - `.gizmate/log.txt`: the load, every console line and uncaught error, and
      every gizmate call with its arguments, result and time. "Not loaded: ..."
      means gizmo.json or index.html is wrong.
    - `.gizmate/preview.png`: the page as rendered, once it has loaded and its gizmate calls (llm, fetch...) have settled.

    A ring gizmo's save renders a preview with sample inputs, and nothing reaches
    the person's apps: paste, clipboard.write, notify, speak, open, reveal,
    exec, fs.write and notes.add are logged as "not performed" instead, and
    `gizmate.preview` is true. llm, fetch and fs.read are real. Choose the
    sample inputs with test.json:

    ```json
    { "selection": "text", "clipboard": "text", "ask": "typed answer", "files": ["/path"], "screenshotText": "text" }
    ```

    An edge or background gizmo runs for real on every save; its preview.png is
    the panel as the person will see it. Read both files, fix every error, look
    at the picture, and save again until it is right.

    To change a gizmo, edit its files. To remove one, delete its folder.

    ## Two small examples

    `~/Gizmos/title-case/gizmo.json`: `{ "name": "Title Case", "icon": "textformat", "place": "ring", "window": false }`

    ```html
    <script>
    (async () => {
      const text = await gizmate.selection();
      if (text) await gizmate.paste(text.replace(/\b\w/g, (c) => c.toUpperCase()));
      gizmate.close();
    })();
    </script>
    ```

    `~/Gizmos/world-clock/gizmo.json`: `{ "name": "World Clock", "icon": "globe", "place": "right" }`

    ```html
    <div id="clocks"></div>
    <script>
    const zones = ['Asia/Seoul', 'Europe/London', 'America/New_York'];
    function draw() {
      clocks.innerHTML = zones.map((z) => `<div class="card" style="margin-bottom:8px">
        <small>${z.split('/')[1].replace('_', ' ')}</small>
        <div style="font-size:22px">${new Date().toLocaleTimeString([], { timeZone: z, hour: '2-digit', minute: '2-digit' })}</div>
      </div>`).join('');
    }
    draw(); setInterval(draw, 10000);
    </script>
    ```
    """#
}
