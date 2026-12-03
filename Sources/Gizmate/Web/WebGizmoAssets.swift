import Foundation

/// The page-side half of a web gizmo: `window.gizmate`, the console capture,
/// a localStorage of its own, the house style, and the README an agent reads.
enum WebGizmoAssets {
    /// What a coding agent started in `~/Gizmos` reads: AGENTS.md (Codex, and
    /// Claude Code through CLAUDE.md's import), the README it points to, and the
    /// `gizmo` skill both harnesses load when asked to build or change one.
    /// Gizmate owns all of them but CLAUDE.md, which is the person's (and their
    /// agent's) to add to, so it is written once.
    @MainActor
    static func writeAgentFiles(into root: URL) {
        let fm = FileManager.default
        let readme = Self.readme.replacingOccurrences(of: "__BUNDLED__", with: WebGizmoLibrary.bundled?.path ?? "(not in this build)")
            .replacingOccurrences(of: "__COMPONENT_DOCS__", with: WebComponentRegistry.docs)
        try? readme.write(to: root.appending(path: "README.md"), atomically: true, encoding: .utf8)
        try? agents.write(to: root.appending(path: "AGENTS.md"), atomically: true, encoding: .utf8)
        let claude = root.appending(path: "CLAUDE.md")
        if !fm.fileExists(atPath: claude.path) {
            try? "@AGENTS.md\n\n## Notes\n\nAnything worth remembering about this person's tools goes here; Gizmate never rewrites this file.\n"
                .write(to: claude, atomically: true, encoding: .utf8)
        }
        for harness in [".claude", ".agents"] {
            let folder = root.appending(path: "\(harness)/skills/gizmo")
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? skill.write(to: folder.appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
        }
    }

    static let agents = #"""
    # This folder is Gizmate's

    You are running in ~/Gizmos, the folder of tools Gizmate runs on this Mac.
    The person opened you from Gizmate to make a tool, or to change one they have.

    - Every folder here is a gizmo: a button on the ring (the menu that opens under
      the pointer over selected text, or with a shortcut), a tab on a screen edge,
      or something running in the background. A gizmo is plain web code over
      `window.gizmate`, which is the Mac: the selection, the screen, the person's
      models, their notes, files, the clipboard. README.md is the whole API, how a
      gizmo is placed and how to check it. Read it before building or changing one.
    - The tools Gizmate ships are gizmos here too, listed with what each shows
      under "Learn from the shipped tools" in README.md.
      They are the best examples of how things are done here; read the one closest
      to what you are asked for before writing anything. They belong to the person:
      "make Explain shorter" means editing explain/index.html.
    - Saving a file reloads its gizmo. After every save, read <gizmo>/.gizmate/log.txt
      and look at <gizmo>/.gizmate/preview.png. Fix every error before saying it works.
    - layout.json is the person's arrangement of the ring and the edges. Change it
      only when asked to move something. To remove a tool, delete its folder.
    - settings.json is every Gizmate setting, the same values the Settings pages
      show: general, languages, models (slot fast/standard/deep: model and
      thinking; `available` lists the models that work now), providers, shortcuts
      (each gizmo's key by its id, and the app's own `ring`, `invisibility`,
      `writingLanguage`; written like ⌃⌥E, ⌥Space, ⌘⌘ for a double tap, Mouse 4,
      3-finger tap; null for none), style per app category, apps per category
      (bundle IDs), aboutYou, dictionary, snippets. "Use that model", "add this
      about me", "give Explain ⌃E" mean editing it. Saving applies it at once and
      Gizmate rewrites it with what it took; a value it refused goes back, and the
      reason is in .gizmate/settings-error.txt, so read that after every save.
      A provider says "set" or "not set": write an API key in place of the status
      to add one, and the file goes back to "set". Subscriptions (openAICodex,
      anthropicClaudeCode through `claude`, antigravity through `agy`) sign in on
      the Providers page and take no key.
    - Do not edit README.md, AGENTS.md or the skills: Gizmate rewrites them.
      Anything worth remembering goes in CLAUDE.md.
    - Gizmate has no chat of its own and nothing here should add one: you are the chat.
    - When done, say in a sentence or two where the tool lives (the ring, which
      edge) and how to use it.
    """#

    static let skill = #"""
    ---
    name: gizmo
    description: Build a new Gizmate tool (a gizmo on the ring, a screen edge or in the background) or change, fix, restyle or check one in ~/Gizmos. Use for any request to make, edit or debug a Mac tool, button, panel or edge widget here.
    ---

    # Building or changing a gizmo

    1. Find the shipped gizmo closest to the request (README.md lists them by
       pattern) and read its gizmo.json and index.html. Read README.md for the API.
    2. For a new tool, make `~/Gizmos/<id>/` (lowercase-with-dashes) with gizmo.json
       and index.html. For a change, edit the existing folder in place.
    3. Use `window.gizmate` for anything on the Mac and plain HTML, CSS and
       JavaScript for everything else. Prompts belong in the gizmo, filled from
       `gizmate.context()`. Scripts go in the folder and run through `gizmate.exec`;
       run them in your own shell first.
    4. Save, wait about two seconds, then read `.gizmate/log.txt` and look at
       `.gizmate/preview.png`. A ring-only gizmo previews with sample inputs
       (choose them in test.json) and nothing reaches the person's apps; a resident
       runs for real. Fix what the log and the picture show and save again.
    5. Stop when the log has no errors and the picture is what the person asked
       for. Say where it lives and how to use it.

    If something cannot be done with window.gizmate, say exactly what is missing
    rather than delivering half of it.
    """#

    static let sampleSelection = "Gizmate preview: this is sample selected text. Lunch with Sam on Friday at 12:30 costs $42."

    @MainActor
    static func bridgeScript(gizmo: WebGizmo, mode: WebGizmoInstance.Mode, storage: [String: String], option: String?) -> String {
        let places = WebGizmo.Place.allCases.filter(gizmo.places.contains).map(\.rawValue)
        let info: [String: Any] = ["id": gizmo.id, "name": gizmo.name, "places": places, "folder": gizmo.folder.path,
                                   "home": FileManager.default.homeDirectoryForCurrentUser.path, "edge": gizmo.edge?.rawValue ?? NSNull(),
                                   "mode": mode.rawValue, "preview": mode == .preview, "option": option ?? NSNull()]
        return script
            .replacingOccurrences(of: "__GIZMO__", with: json(info))
            .replacingOccurrences(of: "__STORAGE__", with: json(storage))
            .replacingOccurrences(of: "__CSS__", with: json(css))
            .replacingOccurrences(of: "__COMPONENTS__", with: WebComponentRegistry.js)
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
      const sub = (event, fn) => { (listeners[event] ||= []).push(fn); post('subscribe', { event }) };

      // Markdown a model writes, as HTML: headings, emphasis, code, lists, quotes, links.
      const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
      const inline = (s) => esc(s)
        .replace(/`([^`]+)`/g, '<code>$1</code>')
        .replace(/\*\*([^*]+)\*\*/g, '<b>$1</b>').replace(/__([^_]+)__/g, '<b>$1</b>')
        .replace(/(^|[^*])\*([^*\s][^*]*)\*/g, '$1<i>$2</i>')
        .replace(/\[([^\]]+)\]\((https?:[^)\s]+)\)/g, '<a href="$2">$1</a>');
      function markdown(text) {
        const out = []; let list = null, para = [];
        const flush = () => { if (para.length) out.push('<p>' + para.map(inline).join('<br>') + '</p>'); para = [] };
        const close = () => { if (list) { out.push(`</${list}>`); list = null } };
        const lines = text.replace(/\r/g, '').split('\n');
        for (let i = 0; i < lines.length; i++) {
          const line = lines[i];
          if (/^\s*```/.test(line)) {
            flush(); close(); const code = [];
            while (++i < lines.length && !/^\s*```/.test(lines[i])) code.push(lines[i]);
            out.push('<pre><code>' + esc(code.join('\n')) + '</code></pre>'); continue;
          }
          let m;
          if ((m = line.match(/^(#{1,6})\s+(.*)/))) { flush(); close(); const n = Math.min(m[1].length, 3); out.push(`<h${n}>${inline(m[2])}</h${n}>`) }
          else if ((m = line.match(/^\s*[-*+]\s+(.*)/)) || (m = line.match(/^\s*\d+[.)]\s+(.*)/))) {
            flush(); const kind = /^\s*\d/.test(line) ? 'ol' : 'ul';
            if (list !== kind) { close(); out.push(`<${kind}>`); list = kind }
            out.push('<li>' + inline(m[1]) + '</li>');
          }
          else if ((m = line.match(/^>\s?(.*)/))) { flush(); close(); out.push('<blockquote>' + inline(m[1]) + '</blockquote>') }
          else if (!line.trim()) { flush(); close() }
          else { close(); para.push(line) }
        }
        flush(); close();
        return out.join('');
      }
      window.gizmate = {
        ...__GIZMO__,
        selection: () => post('selection'),
        finderSelection: () => post('finderSelection'),
        frontApp: () => post('frontApp'),
        clipboard: {
          read: () => post('clipboard.read'),
          write: (value) => post('clipboard.write', typeof value === 'string' ? { text: value } : value),
        },
        paste: (value) => post('paste', typeof value === 'object' && value ? value : { text: String(value) }),
        screenshot: (mode = 'area') => post('screenshot', { mode }),
        ask: (prompt = '') => post('ask', { prompt: String(prompt) }),
        dictate: (options = {}) => post('dictate', options),
        pickFiles: (options = {}) => post('pickFiles', options),
        llm: (prompt, options = {}) => {
          const { onText, ...rest } = options;
          if (typeof onText !== 'function') return post('llm', { prompt: String(prompt), ...rest });
          const stream = 'llm:' + Math.random().toString(36).slice(2);
          listeners[stream] = [(d) => onText(d.text)];
          return post('llm', { prompt: String(prompt), ...rest, stream }).finally(() => { delete listeners[stream] });
        },
        markdown: (text) => markdown(String(text ?? '')),
        annotate: (marks, options = {}) => post('annotate', { marks: marks || [], ...options }),
        markup: (path) => post('markup', { path: String(path) }),
        show: (options = {}) => post('show', options),
        hide: () => post('hide'),
        dragWindow: () => post('dragWindow'),
        live: {
          start: (options = {}) => post('live.start', options),
          pause: () => post('live.pause'),
          resume: () => post('live.resume'),
          stop: () => post('live.stop'),
          setSource: (source) => post('live.setSource', { source }),
          setLanguage: (language) => post('live.setLanguage', { language }),
        },
        toast: (text, options = {}) => post('toast', { text: text == null ? null : String(text), ...options }),
        ocr: (path) => post('ocr', { path: String(path) }),
        symbols: (query = '', limit = 120) => post('symbols', { query: String(query), limit }),
        context: () => post('context'),
        readChat: (options = {}) => post('readChat', options),
        readPage: () => post('readPage'),
        text: {
          clean: (text) => post('text.clean', { text: String(text) }),
          unwrap: (text) => post('text.unwrap', { text: String(text) }),
        },
        setOptions: (options) => post('setOptions', { options }),
        notify: (title, body = '') => post('notify', { title: String(title), body: String(body) }),
        speak: (text, options = {}) => post('speak', { text: String(text), ...options }),
        open: (target) => post('open', { target: String(target) }),
        reveal: (path) => post('reveal', { path: String(path) }),
        exec: (command, options = {}) => post('exec', { command: String(command), ...options }),
        fs: {
          read: (path, options = {}) => post('fs.read', { path: String(path), ...options }),
          put: (paths, folder, options = {}) => post('fs.put', { paths: [].concat(paths), folder: String(folder), ...options }),
          move: (path, to) => post('fs.move', { path: String(path), to: String(to) }),
          trash: (paths) => post('fs.trash', { paths: [].concat(paths) }),
          write: (path, data, options = {}) => post('fs.write', { path: String(path), data: String(data), ...options }),
          list: (path, options = {}) => post('fs.list', { path: String(path), ...options }),
          stat: (path, options = {}) => post('fs.stat', { path: String(path), ...options }),
        },
        notes: {
          list: () => post('notes.list'),
          add: (text, title = '', tag) => post('notes.add', typeof text === 'object' ? text : { text: String(text), title: String(title), ...(tag !== undefined ? { tag } : {}) }),
          update: (id, fields) => post('notes.update', { id, ...fields }),
          delete: (id) => post('notes.delete', { id }),
          move: (id, to) => post('notes.move', { id, to }),
          attach: (id, paths) => post('notes.attach', { id, paths }),
          removeImage: (id, image) => post('notes.removeImage', { id, image }),
          addTag: (name, symbol) => post('notes.addTag', { name, symbol }),
          updateTag: (id, fields) => post('notes.updateTag', { id, ...fields }),
          deleteTag: (id) => post('notes.deleteTag', { id }),
        },
        quickLook: (paths, index = 0) => post('quickLook', { paths: [].concat(paths), index }),
        fileMenu: (paths) => post('fileMenu', { paths: [].concat(paths) }),
        watch: (path, fn) => {
          const id = Math.random().toString(36).slice(2);
          listeners['watch:' + id] = [fn];
          post('watch', { path: String(path), id });
          return () => { delete listeners['watch:' + id]; post('unwatch', { id }) };
        },
        drag: (what) => post('dragArm', what),
        symbol: (name, { size = 14, weight = 'regular', color = '#ffffff' } = {}) =>
          `sf://${name}?size=${size}&weight=${weight}&color=${encodeURIComponent(color)}`,
        thumbnail: (path, size = 128) => `thumb://${String(path).split('/').map(encodeURIComponent).join('/')}?size=${size}`,
        fileURL: (path) => 'file://' + String(path).split('/').map(encodeURIComponent).join('/'),
        close: () => post('close'),
        resize: (width, height) => post('resize', { width, height }),
        on: (event, fn) => sub(event, fn),
    __COMPONENTS__
        _emit: (event, payload) => { for (const fn of listeners[event] || []) { try { fn(payload) } catch (e) { say('error', fmt(e)) } } },
      };

      // Drag out: an element with data-drag-files (a JSON list of paths), data-drag-text or
      // data-drag-image carries that to Finder or another app. Bubble phase, so the page's
      // own mousedown can set the attribute first (say, to the whole selection).
      document.addEventListener('mousedown', (e) => {
        const el = e.target.closest && e.target.closest('[data-drag-files],[data-drag-text],[data-drag-image]');
        if (!el || e.button !== 0) return;
        post('dragArm', { files: el.dataset.dragFiles ? JSON.parse(el.dataset.dragFiles) : [],
                          text: el.dataset.dragText ?? null, image: el.dataset.dragImage ?? null });
      });

      // UI components: the app's own pieces, the same in every gizmo.
      const icons = {
        copy: '<svg viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.4"><rect x="5" y="5" width="8.5" height="8.5" rx="2"/><path d="M3 10.5V4a1.5 1.5 0 0 1 1.5-1.5H10"/></svg>',
        insert: '<svg viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"><path d="M8 2v8m-3-3 3 3 3-3M3 13.5h10"/></svg>',
        send: '<svg viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M8 13V3m-4 4 4-4 4 4"/></svg>',
        pencil: '<svg viewBox="0 0 16 16" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"><path d="m10.5 2.5 3 3L6 13H3v-3z"/></svg>',
      };
      const el = (tag, cls, html) => { const n = document.createElement(tag); if (cls) n.className = cls; if (html != null) n.innerHTML = html; return n };
      const fit = (() => {
        let queued = false;
        return () => {
          if (queued || gizmate.preview) return; queued = true;
          requestAnimationFrame(() => {
            queued = false;
            const h = Math.min(540, Math.max(120, Math.ceil(document.documentElement.scrollHeight)));
            gizmate.resize(window.innerWidth, h).catch(() => {});
          });
        };
      })();
      window.gizmate.ui = {
        icon: (name) => icons[name] || '',
        fit,
        /** The result panel Explain, Reply and Summarize share: a header, the answer
            (streamed, then rendered as Markdown and cleaned), Copy, optional Replace,
            and a follow-up field. ⌘C copies and closes; Esc closes. */
        answer(options) {
          const { label = '', loading = 'Thinking', run, followUp, replace = false, empty } = options;
          let text = '', busy = false, source = '';
          document.body.classList.add('g-answer-page');
          const root = el('div', 'g-answer');
          const head = el('div', 'g-head');
          const title = el('span', 'g-label', '');
          title.textContent = label;
          const tools = el('span', 'g-tools');
          const copy = el('button', 'g-icon', icons.copy); copy.title = 'Copy';
          tools.append(copy);
          let put;
          if (replace) { put = el('button', 'g-icon', icons.insert); put.title = 'Replace'; tools.append(put) }
          head.append(title, tools);
          const body = el('div', 'g-body');
          root.append(head, body);
          let field;
          if (followUp) {
            const foot = el('div', 'g-foot', icons.pencil);
            field = el('input'); field.placeholder = 'Revise or ask a follow-up';
            foot.append(field); root.append(foot);
          }
          document.body.append(root);
          const show = (value, final) => {
            if (final) body.innerHTML = gizmate.markdown(value); else body.textContent = value;
            fit();
          };
          const working = (word) => { body.innerHTML = `<span class="g-shimmer">${word}…</span>`; fit() };
          async function go(job, word) {
            busy = true; working(word);
            try {
              const raw = await job((partial) => show(partial, false));
              text = await gizmate.text.clean(raw || '');
              show(text, true);
            } catch (e) {
              body.innerHTML = ''; const err = el('div', 'error'); err.textContent = e.message || String(e); body.append(err); fit();
            } finally { busy = false }
          }
          const finish = async (act) => { if (!text || busy) return; await act(text); gizmate.close() };
          copy.onclick = () => finish(async (t) => { await gizmate.clipboard.write(t); await gizmate.toast('Copied') });
          if (put) put.onclick = () => finish((t) => gizmate.paste(t));
          document.addEventListener('keydown', (e) => {
            // e.code, not e.key: ⌘C on a Russian or Korean layout is still KeyC.
            if (e.metaKey && e.code === 'KeyC' && window.getSelection().isCollapsed && document.activeElement !== field) {
              e.preventDefault(); copy.click();
            }
          });
          if (field) field.addEventListener('keydown', (e) => {
            if (e.key !== 'Enter' || e.isComposing || busy || !field.value.trim() || !text) return;
            const instruction = field.value.trim(); field.value = '';
            const previous = text;
            go((onText) => followUp(instruction, previous, onText), 'Revising');
          });
          if (empty) { body.innerHTML = ''; const n = el('div', 'secondary'); n.textContent = empty; body.append(n); fit(); return { root } }
          go(run, loading);
          return { root, get text() { return text } };
        },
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
    [hidden] { display: none !important; }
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
    :where(blockquote) { margin: 0 0 8px; padding-left: 10px; border-left: 2px solid var(--hairline); color: var(--ink-2); }
    :where(ul, ol) { margin: 0 0 8px; padding-left: 20px; }
    :where(li) { margin: 2px 0; }
    .g-answer-page { padding: 0; }
    .g-answer { display: flex; flex-direction: column; }
    .g-head { display: flex; align-items: center; justify-content: space-between; padding: 10px 12px 4px 14px; }
    .g-label { font-size: 12px; font-weight: 600; color: var(--ink-2); }
    .g-tools { display: flex; gap: 2px; }
    .g-icon { background: transparent; border: 0; padding: 5px; border-radius: 7px; color: var(--ink-2); display: grid; place-items: center; }
    .g-icon:hover { background: var(--fill); color: var(--ink); }
    .g-body { padding: 2px 14px 12px; font-size: 13.5px; line-height: 1.5; user-select: text; -webkit-user-select: text; }
    .g-body > :last-child { margin-bottom: 0; }
    .g-foot { display: flex; align-items: center; gap: 8px; padding: 8px 12px; border-top: 1px solid var(--hairline); color: var(--ink-3); }
    .g-foot input { flex: 1; background: transparent; border: 0; padding: 2px 0; }
    .g-shimmer { color: var(--ink-3); animation: g-pulse 1.2s ease-in-out infinite; }
    @keyframes g-pulse { 50% { opacity: .45; } }
    ::-webkit-scrollbar { width: 6px; height: 6px; }
    ::-webkit-scrollbar-thumb { background: rgba(255,255,255,.2); border-radius: 3px; }
    """

    static let readme = #"""
    # Gizmate gizmos

    Every folder here is a tool on this Mac, and that includes the ones Gizmate
    ships (Explain, Ask, Note, Clipboard, Live...): they are ordinary gizmos the
    person may change like any other. Gizmate watches this folder: create or save
    a file and the gizmo (re)loads within a second. Nothing to register or install.

    ```
    ~/Gizmos/<id>/        the id is the folder name: lowercase-with-dashes
      gizmo.json          what it is and where it lives (below)
      index.html          the whole tool: HTML, CSS, JavaScript, any library from a CDN
      ...                 anything else: scripts, images, a main.py
      test.json           optional: the inputs a preview uses (below)
      .gizmate/           written by Gizmate: log.txt, preview.png, storage.json, data/
    ~/Gizmos/layout.json  the person's arrangement of the ring and the edges
    ~/Gizmos/settings.json  every Gizmate setting, two-way (AGENTS.md says how)
    ```

    ## Learn from the shipped tools

    Read them before writing one of your own; each is short and shows a pattern:

    - `explain`, `reply`: a ring button that answers about the selection in a panel at the pointer (`gizmate.ui.answer`).
    - `rewrite`, `gen-z`: a ring button with no window that replaces the selection (`paste`, a held `toast`).
    - `summarize-page`, `summarize-chat`: a ring button only in certain apps (`apps`), with a fan of choices (`options`), wearing the app's icon.
    - `capture`, `capture-extract`, `shot-*`: screen capture, a model looking at a picture, on-device OCR with boxes.
    - `note`: an edge list that is also a ring button (`place` with two places, the `press` event), tags as ring choices (`setOptions`), Gizmate's notes.
    - `clipboard`: an edge that hears every copy, keeps pictures in its data folder, drags cards out, pastes into the app in front.
    - `folder-hub`: a file grid with Quick Look thumbnails, drag out, drop in, Finder's context menu, a watched folder.
    - `mac-usage`: a Python script run from the page, work that stops while the panel is closed.
    - `ask`: a chat on an edge that sends the screen and draws its answer on it (`screenshot`, `annotate`).
    - `live`: a floating window of its own, streaming audio translation, a window you drag by its header.
    - `image-batch`, `dictate`: files picked in a panel and processed with `exec`; dictation typed into the app.
    - `window-layout`, `paste-plain`: a ring button with no window that acts on the app in front, its fan picking how (`windows.snap`, `paste`).
    - `keep-awake`, `mic-mute`, `screen-recorder`: a ring button whose effect outlives the press (ring and background, the `press` event), with a menu bar item while it is on.
    - `system-monitor`, `network`, `menubar-readouts`: live readings on an edge or in the menu bar (`sensors`, `power.battery`, `system.usage`), taken only while someone looks.
    - `alerts`, `clean-url`, `dmg-installer`: background gizmos that act when something happens (`system.on`, the `clipboard` event, `volumes`), with `notify` or a window of their own.
    - `sound`, `displays`, `now-playing`: sliders and buttons over devices that follow changes made elsewhere (`audio`, `display`, `media` and their events).
    - `quick-toggles`: a grid of switches over the Mac; anything that cannot be undone asks for a second press.
    - `command-bar`: one search field over apps, files and the front app's menu commands (`apps.installed`, `spotlight.search`, `menus`).
    - `color-picker`, `qr-from-screen`: picking from the screen (`pickColor`, `screenshot('area')` with `barcodes`), with a picture in test.json for the preview.
    - `port-manager`, `homebrew`, `app-updates`, `uninstaller`, `cleaner`: the Mac's own programs from a panel: readings through `exec` with `readOnly`, live output through `spawn`, a look before anything is removed.
    - `shelf`, `scratchpad`: an edge that keeps things: files and text dropped in and dragged out; tabs of Markdown saved as you type.
    - `ai-usage`: a Python reader of other apps' local logs, its results cached in the data folder.

    The prompts they use are in their index.html, verbatim, to be edited.
    The originals as shipped stay inside the app: `__BUNDLED__`.

    ## gizmo.json

    ```json
    { "name": "Title Case", "icon": "textformat", "place": "ring" }
    ```

    - `name`: what the person sees.
    - `icon`: an SF Symbol name, a .svg/.png file in the folder, or `"frontApp"` (the icon of the app the person is in).
    - `place`: one of these, or a list such as `["left", "ring"]`:
      - `"ring"`: a button on the ring the person opens over selected text or
        with a shortcut. A gizmo that lives only on the ring loads index.html fresh
        on every press, in a small window at the pointer, with the selection
        captured at the press. `"window": false` runs it with no window (it can
        still `gizmate.show()` one); call `gizmate.close()` when done.
        `"size": [w, h]` sets the window (default 360×280); `gizmate.resize` changes it.
      - `"left"`, `"right"`, `"top"`: a tab on that screen edge; hovering the
        edge opens the page as a panel (sides about 360×560, top 640×320 or `size`).
      - `"background"`: no tab; it may open a window of its own (`show`).
      A gizmo with an edge or background is **resident**: its page is loaded once,
      when Gizmate starts and on every save, and keeps running while closed
      (timers, listeners, fetches). If it is also on the ring, a press does not
      load a new page: the resident page hears a `press` event.
    - `options`: a fan of choices around the ring button, `["Today", "Week"]` or
      `[{ "label": "Work", "icon": "briefcase" }]`; the pick is `gizmate.option`
      (or the press event's `option`). Pressing the button itself gives null.
      `gizmate.setOptions([...])` replaces them from the page.
    - `apps`: bundle IDs the ring button shows in (`["com.apple.Safari"]`); left out, everywhere.

    `layout.json` says which ring slot holds what (`null` a gap, `{ "folder": "Shots",
    "icon": "camera", "items": [...] }` a folder, `"*"` every ring gizmo not named
    anywhere), the order of each edge's tabs, and `off`: gizmos taken off the ring
    and the edges, which then do not run at all, background ones included. Leave it alone unless asked:
    a new ring gizmo lands in the folder holding `"*"` while its fan has room
    (a fan holds 16), a new edge gizmo at the end of its edge.

    ## The page

    It sits on dark glass. `body` is transparent with 12px padding and white
    13px system text; `button`, `input`, `textarea`, `select`, `pre`, `blockquote`,
    lists, `.card`, `.secondary`, `.tertiary` and `.error` are already styled to
    match Gizmate, and CSS variables `--ink --ink-2 --ink-3 --card --fill --hairline
    --accent --danger` are defined. Your own CSS overrides any of it. Keep it
    compact: the window or the tab already shows the gizmo's name.

    - Persist with `localStorage`: it is this gizmo's own and survives restarts.
      Bigger things (pictures) go in `${gizmate.folder}/.gizmate/data/`.
    - `fetch()` works against any site (no CORS from here).
    - `<img src>` takes any local file through `gizmate.fileURL(path)`, any file's
      Quick Look thumbnail through `gizmate.thumbnail(path, size)`, and any SF
      Symbol through `gizmate.symbol(name, {size, weight, color})`.
    - A link opens in the browser. Pages are UTF-8.
    - `document.hidden` is true while an edge panel is closed: stop work only a
      viewer needs (`visibilitychange`, `gizmate.on('show', ...)`), and never add
      a refresh button; a resident keeps itself current.

    ## window.gizmate

    Every method returns a Promise and rejects with a readable message.

    ```ts
    gizmate.id; gizmate.name; gizmate.places; gizmate.edge; gizmate.folder; gizmate.home
    gizmate.preview            // true in a test render
    gizmate.option             // the ring choice this press was made with, or null

    // What the person has
    selection(): Promise<string>                  // selected text ("" if none). Ring: captured at the press
    finderSelection(): Promise<string[]>          // paths selected in Finder (or files on the clipboard)
    frontApp(): Promise<{name, bundleID, pid} | null>
    clipboard.read(): Promise<{text?, image?, file?}>   // image: path of a PNG; file: a copied file's path
    screenshot(mode?: 'area' | 'text' | 'screen' | 'draw' | 'drawArea'): Promise<{path, text?} | null>
        // area: the person drags a rectangle; text: same, plus the text in it (OCR);
        // screen: the display under the pointer, no interaction;
        // draw: the person draws on the whole screen; drawArea: drags an area, then draws. null if cancelled
    ask(prompt?): Promise<string | null>          // a one-line text box at the pointer
    dictate(): Promise<string | null>             // speech to text, returned
    pickFiles({multiple?, folders?, files?, types?: ['png'], message?, prompt?}?): Promise<string[]>
    readPage(): Promise<{app, title, text}>       // the page open in the browser in front
    readChat({range?: 'today' | 'week' | 'month'}?): Promise<{app, chat, transcript}>  // KakaoTalk or Telegram in front
        // both ask the person once before chat or page contents go to a cloud model
    context(): Promise<{language: {id, name}, draftLanguage, app: {name, bundleID, category},
        style: {id, directive, resultsDirective}, glossary, aboutYou, notes}>
        // Settings as prompt-ready text: append glossary, notes and aboutYou ("" when empty) to a system prompt
    ocr(path): Promise<{text, lines: [{text, x, y, width, height}], width, height}>   // on this Mac; boxes are 0–1 from top-left
    notes.list(): Promise<{notes: [{id, title, text, tag, images: [{id, path, thumb}], created, updated}], tags: [{id, name, symbol}]}>

    // Doing things for the person
    paste(text | {image: path}): Promise<true>    // into the app they were in, replacing its selection
    clipboard.write(text | {text} | {image: path | dataURL}): Promise<true>
    toast(text, {held?}?): Promise<true>          // a word at the pointer ("Copied"); toast(null) ends a held one
    notify(title, body?): Promise<true>
    speak(text, {language?: 'ko-KR', rate?: 'slow' | 'normal' | 'fast'}?): Promise<true>
    open(urlOrPath): Promise<boolean>; reveal(path): Promise<true>; quickLook(paths, index?): Promise<true>
    fileMenu(paths): Promise<boolean>             // Finder's menu: Open With, Get Info, Rename, Trash...
    annotate(marks, {screenshot}): Promise<number> // draws over the real screen a screenshot('screen'|'draw'|'drawArea') came from;
        // marks: {type: 'ellipse'|'rect', cx, cy, w, h} | {type: 'arrow', fromX, fromY, toX, toY} | {type: 'label', x, y, text},
        // 0–1 over the screenshot, optional color: green red blue yellow orange purple pink cyan. annotate([]) clears
    markup(path): Promise<{path} | null>          // the person draws on a picture in red; a new file, never the original
    dictate({into: 'app'}): Promise<true>         // types what is said into the app with the caret; again to stop
    notes.add({text, title?, tag?}): Promise<id>; notes.update(id, {title?, text?, tag?}); notes.delete(id)
    notes.move(id, beforeId); notes.attach(id, paths); notes.removeImage(id, imageId)
    notes.addTag(name, symbol?); notes.updateTag(id, {name?, symbol?}); notes.deleteTag(id)

    // Thinking
    llm(prompt, {system?, images?: string[], model?: 'fast' | 'standard' | 'deep', onText?: (soFar) => void}?): Promise<string>
        // the person's own model from Settings; images: paths or data URLs; onText streams the answer so far
    text.clean(answer): Promise<string>           // the cleanup every Gizmate answer gets (no em dashes...)
    text.unwrap(selection): Promise<string>       // joins hard-wrapped lines of selected prose
    markdown(text): string                        // model Markdown as HTML, synchronous
    ui.answer({label?, loading?, run: (onText) => Promise<string>, followUp?: (instruction, previous, onText) => Promise<string>,
               replace?, empty?})                 // the result panel Explain uses: streams, Copy, ⌘C, Replace, follow-up field

    // Anything else
    exec(command, {args?, cwd?, stdin?, timeout?, readOnly?}?): Promise<{code, stdout, stderr}>
        // zsh -c command, args as "$1" "$2"...; cwd defaults to the gizmo folder; timeout seconds (120);
        // readOnly: true promises it changes nothing, and then it runs in a ring preview too
    fs.read(path, {encoding?: 'utf8' | 'base64'}?): Promise<string>
    fs.write(path, data, {encoding?, append?}?): Promise<true>    // creates folders
    fs.list(path, {hidden?}?): Promise<{name, path, isDirectory, size, modified, created}[]>   // ms timestamps
    fs.stat(path, {deep?}?): Promise<{name, path, isDirectory, size, modified, created} | null>   // null if nothing is there;
        // a folder's size is 0, or with deep: true all it holds, as Get Info counts it (seconds for a big folder)
    fs.put(paths, folder, {copy?}?): Promise<string[]>   // Finder's rules: same disk moves, else copies; never overwrites
    fs.move(path, to): Promise<string>            // moves or renames a file to the path to, making its folder; never overwrites ("a 2.mov"); returns where it went
    fs.trash(paths): Promise<true>
    watch(folder, () => void): () => void         // called when the folder changes; returns unwatch
    symbols(query?, limit?): Promise<string[]>    // SF Symbol names, for an icon picker
    live.start({language?, source?: 'microphone' | 'system'}?); live.pause(); live.resume(); live.stop()
    live.setSource(source); live.setLanguage(id)  // events on 'live': {status, rows: [{source, translation}], translation, seconds, message?}

    __COMPONENT_DOCS__

    // The gizmo itself
    on('press', ({selection, option, app}) => void)   // a resident's ring button or shortcut
    on('show', () => void)                        // its panel or window opened
    on('clipboard', ({text?, image?, file?}) => void) // every copy the person makes
    on('notes', ({notes, tags}) => void)          // Gizmate's notes changed, by anyone
    on('drop', ({paths, x, y, option}) => void); on('dragover', ({x, y}) => void)  // files dropped on the page
    on('live', (event) => void)
    show({at?: 'pointer' | 'bottomRight'}?): Promise<true>   // an edge panel opens; a background gizmo gets a window
    hide(); close(); resize(width, height); dragWindow()   // dragWindow on mousedown moves its window
    setOptions(options); fileURL(path); thumbnail(path, size); symbol(name, opts)
    ```

    Drag out: give an element `data-drag-files='["/path"]'`, `data-drag-text="..."` or
    `data-drag-image="/path.png"` and dragging it carries that to Finder or any app.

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
      every gizmate call with its arguments, result and time (what the person
      had, such as the selection or the clipboard, only by its size).
      "Not loaded: ..." means gizmo.json or index.html is wrong. A call that
      fails is "rejected: ..." and the page gets the reason; "error: ..." is
      what the page left unhandled (an exception, a rejection, console.error).
    - `.gizmate/preview.png`: the page as rendered, once it has loaded and its
      gizmate calls (llm, fetch...) have settled.

    A gizmo that lives only on the ring renders a preview with sample inputs, and
    nothing reaches the person's apps: paste, clipboard.write, notify, speak, open,
    reveal, exec (unless `readOnly`), fs.write, toast and notes changes are logged as
    "not performed" instead, and `gizmate.preview` is true. llm, fetch, fs.read and
    every reading (windows, audio, apps...) are real, so a preview shows real data:
    never put made-up samples in a gizmo for its picture. Choose
    the sample inputs with test.json:

    ```json
    { "selection": "text", "clipboard": "text", "ask": "typed answer", "files": ["/path"], "screenshot": "sample.png", "screenshotText": "text", "page": "text", "chat": "Sam: hi" }
    ```

    `screenshot` is a picture in the folder that `screenshot()` returns in the preview.

    A resident runs for real on every save; its preview.png is the panel as the
    person will see it. So its load only reads: anything that deletes, quits,
    installs, toggles, moves a window or changes a volume waits for the person
    to press for it. Read both files, fix every error, look at the picture,
    and save again until it is right.

    To change a gizmo, edit its files. To remove one, delete its folder.
    """#
}
