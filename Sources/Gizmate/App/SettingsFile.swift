import AppKit
import Combine

/// `~/Gizmos/settings.json`: every value on every settings page, as a file the
/// person's agent reads and edits like any other in the folder. Gizmate
/// rewrites it whenever a setting changes, from any page, and applies it
/// whenever someone else saves it, through the same intents the pages use.
/// A value it cannot take goes back to what it was and the reason is written
/// to `.gizmate/settings-error.txt`.
///
/// Keys are write-only: a provider reads "set" or "not set", and writing a
/// key in place of "not set" stores it and the file says "set" again, so a key
/// never sits in a file an agent might paste into a transcript.
@MainActor
final class SettingsFile {
    static let shared = SettingsFile()

    private weak var app: GizmateApp?
    private var lastWritten: Data?
    private var pendingWrite: DispatchWorkItem?
    private var observers: [Any] = []

    private var url: URL { WebGizmos.shared.root.appending(path: "settings.json") }
    private var errorURL: URL { WebGizmos.shared.root.appending(path: ".gizmate/settings-error.txt") }

    /// The app's own keys, by the name the file gives them. A shipped gizmo's
    /// key is under the gizmo's id (`GlobalShortcutAction.forGizmo`).
    static let appKeys: [String: GlobalShortcutAction] = [
        "ring": .quickMenu, "invisibility": .toggleInvisibility, "writingLanguage": .toggleWritingLanguage,
    ]

    private static let scopes: [(name: String, scope: ModelUseScope)] = [("fast", .fast), ("standard", .standard), ("deep", .deep)]

    /// Gizmate is the truth at launch: an edit made while it was closed has nobody to apply it.
    func start(app: GizmateApp) {
        self.app = app
        write()
        MCPComponent.describeAll()
        // Every page stores its values in UserDefaults, so one notification hears them all.
        // Heard on the writer's thread and passed on: with queue .main, a background
        // write would wait for the main thread, which deadlocked against model discovery's lock.
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.scheduleWrite() } }
        })
        // A gizmo added or removed adds or removes its key.
        observers.append(WebGizmos.shared.$revision.sink { [weak self] _ in self?.scheduleWrite() })
    }

    func scheduleWrite() {
        pendingWrite?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.write() } }
        pendingWrite = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func write() {
        guard let app else { return }
        let disk = try? Data(contentsOf: url)
        // Someone saved the file and the folder watch has not said so yet:
        // take their edit before writing over it.
        if let disk, let lastWritten, disk != lastWritten { return fileChanged() }
        guard let data = try? JSONSerialization.data(withJSONObject: document(app), options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        else { return }
        lastWritten = data
        if data != disk { try? data.write(to: url, options: .atomic) }
    }

    /// The folder watch saw `settings.json` change. Our own write is skipped.
    func fileChanged() {
        guard let app, let data = try? Data(contentsOf: url), data != lastWritten else { return }
        guard let document = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            // Left as it is, so the agent can fix what it wrote.
            return report(["settings.json is not a JSON object, so nothing in it was applied."])
        }
        var problems: [String] = []
        apply(document, app: app, problems: &problems)
        report(problems)
        app.mainWindowController?.bridge.refreshFromHost()
        lastWritten = nil
        write()
    }

    private func report(_ problems: [String]) {
        if problems.isEmpty {
            try? FileManager.default.removeItem(at: errorURL)
        } else {
            try? FileManager.default.createDirectory(at: errorURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? (problems.joined(separator: "\n") + "\n").write(to: errorURL, atomically: true, encoding: .utf8)
        }
    }

    // MARK: Reading

    private func document(_ app: GizmateApp) -> [String: Any] {
        let s = app.makeSettingsSnapshot()
        let snippets = app.snippets.snippets
        var models: [String: Any] = ["available": Self.usableModels(app)]
        for (name, scope) in Self.scopes {
            models[name] = ["model": s.modelID(for: scope), "thinking": s.thinkingLevel(for: scope).rawValue]
        }
        var shortcuts: [String: Any] = [:]
        for (name, action) in Self.appKeys { shortcuts[name] = s.shortcut(for: action).displayString }
        for id in WebGizmos.shared.gizmos.keys {
            if let action = GlobalShortcutAction.forGizmo(id) { shortcuts[id] = s.shortcut(for: action).displayString }
            else { shortcuts[id] = s.gizmoShortcuts[id]?.displayString ?? NSNull() }
        }
        return [
            "general": [
                "launchAtLogin": s.launchAtLogin,
                "hideFromScreenSharing": s.invisibilityEnabled,
                "notesAccess": s.notesAccessEnabled,
                "speakWithOpenAIVoice": s.speechUsesOpenAI,
                "selectionButton": s.selectionDisplayMode.rawValue,
            ],
            "languages": [
                "results": s.targetLanguage.id,
                "drafts": s.draftTargetLanguage.id,
                "writingAlternate": s.writingToggleAlternate.id,
            ],
            "edges": ["style": app.dockStore.style.rawValue, "displays": app.dockStore.displays.rawValue],
            "models": models,
            "providers": Dictionary(uniqueKeysWithValues: CloudProvider.allCases.map { provider in
                (provider.rawValue, provider.runsThroughCLI && CLIStatus.shared.state(provider) == .notInstalled
                    ? "not installed"
                    : provider.usesOAuth
                    ? (provider.hasCredentials ? "signed in" : "not signed in")
                    : (provider.hasCredentials ? "set" : "not set"))
            }),
            "connections": MCPConnection.all().mapValues { ["url": $0.url, "auth": $0.auth == nil ? "not set" : "set"] },
            "shortcuts": shortcuts,
            "style": Dictionary(uniqueKeysWithValues: AppCategory.allCases.map { ($0.rawValue, s.writingStyle(for: $0).rawValue) }),
            "apps": Dictionary(uniqueKeysWithValues: AppCategory.allCases.map { ($0.rawValue, s.apps(for: $0).map(\.bundleID)) }),
            "aboutYou": s.aboutYou,
            "dictionary": snippets.filter { $0.kind == .dictionaryTerm }.map(\.trigger),
            "snippets": snippets.filter { $0.kind == .snippet }.map { ["trigger": $0.trigger, "text": $0.value] },
        ]
    }

    /// Every model a slot can be set to right now: offered for that use and
    /// with its provider keyed, signed in or installed.
    private static func usableModels(_ app: GizmateApp) -> [String] {
        var seen = Set<String>()
        return scopes.flatMap { ModelGrouping.offered(for: $0.scope).flatMap(\.models) }
            .filter { model in
                if let provider = model.cloudProvider { return provider.hasCredentials }
                return app.bootstrap.state.isReady(for: model.id, requiresAccount: model.isCloud)
            }
            .map(\.id)
            .filter { seen.insert($0).inserted }
    }

    // MARK: Applying

    private func apply(_ document: [String: Any], app: GizmateApp, problems: inout [String]) {
        let s = app.makeSettingsSnapshot()
        func section(_ name: String) -> [String: Any] { document[name] as? [String: Any] ?? [:] }
        func choice(_ path: String, _ value: Any, _ allowed: [String]) {
            problems.append("\(path): \"\(value)\" is not one of \(allowed.joined(separator: ", ")).")
        }

        let general = section("general")
        if let on = general["launchAtLogin"] as? Bool, on != s.launchAtLogin {
            if app.isRunningFromAppBundle { app.performSettingsIntent(.setLaunchAtLogin(on)) }
            else { problems.append("general.launchAtLogin: only the installed app can start at login, not a development build.") }
        }
        if let on = general["hideFromScreenSharing"] as? Bool, on != s.invisibilityEnabled { app.performSettingsIntent(.toggleInvisibility) }
        if let on = general["notesAccess"] as? Bool, on != s.notesAccessEnabled { app.performSettingsIntent(.setNotesAccess(on)) }
        if let on = general["speakWithOpenAIVoice"] as? Bool, on != s.speechUsesOpenAI { app.performSettingsIntent(.setSpeechUsesOpenAI(on)) }
        if let raw = general["selectionButton"] as? String, raw != s.selectionDisplayMode.rawValue {
            if let mode = SelectionDisplayMode(rawValue: raw) { app.performSettingsIntent(.setSelectionDisplayMode(mode)) }
            else { choice("general.selectionButton", raw, SelectionDisplayMode.allCases.map(\.rawValue)) }
        }

        if let raw = section("edges")["style"] as? String, raw != app.dockStore.style.rawValue {
            if let style = DockStyle(rawValue: raw) { app.dockStore.setStyle(style) }
            else { choice("edges.style", raw, DockStyle.allCases.map(\.rawValue)) }
        }
        if let raw = section("edges")["displays"] as? String, raw != app.dockStore.displays.rawValue {
            if let displays = DockDisplays(rawValue: raw) { app.dockStore.setDisplays(displays) }
            else { choice("edges.displays", raw, DockDisplays.allCases.map(\.rawValue)) }
        }

        let languages = section("languages")
        let languageIDs = TranslationLanguage.all.map(\.id)
        let languageFields: [(String, TranslationLanguage, (TranslationLanguage) -> SettingsIntent)] = [
            ("results", s.targetLanguage, SettingsIntent.setTargetLanguage),
            ("drafts", s.draftTargetLanguage, SettingsIntent.setDraftTargetLanguage),
            ("writingAlternate", s.writingToggleAlternate, SettingsIntent.setWritingToggleAlternate),
        ]
        for (key, current, intent) in languageFields {
            guard let id = languages[key] as? String, id != current.id else { continue }
            if languageIDs.contains(id) { app.performSettingsIntent(intent(TranslationLanguage.language(id: id))) }
            else { choice("languages.\(key)", id, languageIDs) }
        }

        let models = section("models")
        for (name, scope) in Self.scopes {
            guard let slot = models[name] as? [String: Any] else { continue }
            if let id = slot["model"] as? String, id != s.modelID(for: scope) {
                let offered = ModelGrouping.offered(for: scope).flatMap(\.models)
                if let model = offered.first(where: { $0.id == id }) {
                    if let provider = model.cloudProvider, !provider.hasCredentials {
                        problems.append("models.\(name).model: \(id) needs \(provider.rawValue) in providers first.")
                    } else {
                        app.applyModelSelection(id, for: scope)
                    }
                } else {
                    problems.append("models.\(name).model: \"\(id)\" is not offered for \(name). models.available lists what can be used now.")
                }
            }
            if let raw = slot["thinking"] as? String, raw != s.thinkingLevel(for: scope).rawValue {
                if let level = ThinkingLevel(rawValue: raw) { app.performSettingsIntent(.setThinkingLevel(level, scope)) }
                else { choice("models.\(name).thinking", raw, ThinkingLevel.allCases.map(\.rawValue)) }
            }
        }

        let statuses = ["set", "not set", "signed in", "not signed in", "not installed"]
        for (name, value) in section("providers") {
            guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !statuses.contains(text) else { continue }
            guard let provider = CloudProvider(rawValue: name) else {
                choice("providers", name, CloudProvider.allCases.map(\.rawValue)); continue
            }
            if provider.usesOAuth {
                problems.append("providers.\(name): a subscription signs in on the Providers page; it takes no key.")
            } else if !text.isEmpty {
                app.performSettingsIntent(.setCredential(provider, text))
            }
        }

        applyShortcuts(section("shortcuts"), app: app, snapshot: s, problems: &problems)

        if let wanted = document["connections"] as? [String: Any] { applyConnections(wanted, problems: &problems) }

        for (name, value) in section("style") {
            guard let raw = value as? String else { continue }
            guard let category = AppCategory(rawValue: name) else { choice("style", name, AppCategory.allCases.map(\.rawValue)); continue }
            guard raw != s.writingStyle(for: category).rawValue else { continue }
            if let style = WritingStyle(rawValue: raw) { app.performSettingsIntent(.setWritingStyle(style, category)) }
            else { choice("style.\(name)", raw, WritingStyle.allCases.map(\.rawValue)) }
        }

        // An app moves to the category that lists it; one taken out of a
        // listed category without going anywhere else is removed.
        let apps = section("apps")
        var wanted: [String: AppCategory] = [:]
        for (name, value) in apps {
            guard let category = AppCategory(rawValue: name) else { choice("apps", name, AppCategory.allCases.map(\.rawValue)); continue }
            for bundleID in value as? [String] ?? [] { wanted[bundleID] = category }
        }
        let current = Dictionary(AppCategory.allCases.flatMap { category in s.apps(for: category).map { ($0.bundleID, category) } },
                                 uniquingKeysWith: { first, _ in first })
        for (bundleID, category) in wanted where current[bundleID] != category {
            let name = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
                .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID
            app.performSettingsIntent(.addApp(bundleID: bundleID, name: name, category: category))
        }
        for (bundleID, category) in current where wanted[bundleID] == nil && apps[category.rawValue] != nil {
            app.performSettingsIntent(.removeApp(bundleID))
        }

        if let about = document["aboutYou"] as? String, about != s.aboutYou { app.performSettingsIntent(.setAboutYou(about)) }
        if let terms = document["dictionary"] as? [String] {
            Self.sync(.dictionaryTerm, terms.map { ($0, "") }, store: app.snippets)
        }
        if let snippets = document["snippets"] as? [[String: Any]] {
            Self.sync(.snippet, snippets.map { (($0["trigger"] as? String) ?? "", ($0["text"] as? String) ?? "") }, store: app.snippets)
        }
    }

    /// A name left out of `connections` is removed; a key written over "set" replaces it, "" removes it.
    private func applyConnections(_ wanted: [String: Any], problems: inout [String]) {
        let before = MCPConnection.all()
        var all = before.filter { wanted[$0.key] != nil && !(wanted[$0.key] is NSNull) }
        for (name, value) in wanted where !(value is NSNull) {
            guard !name.isEmpty, name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
                problems.append("connections.\(name): a name of letters, digits, - and _."); continue
            }
            guard let entry = value as? [String: Any], let url = (entry["url"] as? String)?.trimmingCharacters(in: .whitespaces),
                  MCPConnection.allowed(url)
            else {
                problems.append("connections.\(name): {\"url\": \"https://...\", \"auth\": \"its key, or a header like x-api-key: abc\"}.")
                continue
            }
            var connection = all[name] ?? MCPConnection(url: url)
            connection.url = url
            if let auth = (entry["auth"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !["set", "not set"].contains(auth) {
                connection.auth = auth.isEmpty ? nil : auth
            }
            all[name] = connection
        }
        guard all != before else { return }
        do { try MCPConnection.save(all) } catch { problems.append("connections: \(error.localizedDescription)") }
        MCPComponent.forget()
    }

    private func applyShortcuts(_ shortcuts: [String: Any], app: GizmateApp, snapshot s: SettingsSnapshot, problems: inout [String]) {
        var gizmoKeysChanged = false
        for (name, value) in shortcuts {
            let action = Self.appKeys[name] ?? GlobalShortcutAction.forGizmo(name)
            guard action != nil || WebGizmos.shared.gizmos[name] != nil else {
                problems.append("shortcuts.\(name): no gizmo has that id, and the app's own keys are \(Self.appKeys.keys.sorted().joined(separator: ", ")).")
                continue
            }
            var shortcut: GlobalShortcut?
            if let text = value as? String {
                guard let parsed = GlobalShortcut(text: text) else {
                    problems.append("shortcuts.\(name): \"\(text)\" is not a key. Write it like ⌃⌥E, ⌥Space, ⌘⌘ (double tap), Mouse 4 or 3-finger tap.")
                    continue
                }
                shortcut = parsed
            } else if !(value is NSNull) {
                continue
            }
            if let action {
                // null puts an app key back to its default.
                guard shortcut?.displayString ?? action.defaultShortcut.displayString != s.shortcut(for: action).displayString else { continue }
                app.performSettingsIntent(.setShortcut(action, shortcut))
            } else {
                guard shortcut?.displayString != s.gizmoShortcuts[name]?.displayString else { continue }
                if let shortcut { GizmoShortcutStore.set(shortcut, for: name) } else { GizmoShortcutStore.clear(for: name) }
                gizmoKeysChanged = true
            }
        }
        if gizmoKeysChanged { app.setupGlobalHotKeys() }
    }

    /// Makes the store hold `wanted` of one kind: same trigger keeps its row.
    private static func sync(_ kind: SnippetKind, _ wanted: [(trigger: String, value: String)], store: SnippetsStore) {
        var existing = store.snippets.filter { $0.kind == kind }
        for item in wanted {
            if let index = existing.firstIndex(where: { $0.trigger == item.trigger }) {
                let snippet = existing.remove(at: index)
                if snippet.value != item.value { store.update(snippet.id, value: item.value) }
            } else {
                store.update(store.add(kind: kind).id, trigger: item.trigger, value: item.value)
            }
        }
        for leftover in existing { store.delete(leftover.id) }
    }
}
