import AppKit
import Foundation
import GizmateToolAgentCore

/// `settings_apply`: ordered typed operations at an expected revision.
/// Every operation is checked against the current document before any is
/// performed, so a batch either lands whole or changes nothing, and every
/// refusal names the field, the value it expected and the call to make.
extension GizmateSettingsBridge {
    /// A checked operation: an intent for the host, or an edit of a store
    /// the page itself edits directly (snippets, dictionary).
    private enum SettingsEdit {
        case intent(SettingsIntent)
        case store(() -> Void)
    }

    func applySettings(expectedRevision: String, operations: [GizmoValueV2]) throws -> GizmoValueV2 {
        refreshFromHost()
        let pages = settingsPages()
        let current = Self.settingsRevision(of: pages)
        guard current == expectedRevision else {
            throw GizmoPlatformError.execution("Settings are at revision \"\(current)\", not \"\(expectedRevision)\". Call settings_inspect and retry with its revision as expectedRevision.")
        }
        let edits = try operations.enumerated().map { index, operation in try edit(for: operation, at: index, pages: pages) }
        for edit in edits {
            switch edit {
            case .intent(let intent): perform(intent)
            case .store(let apply): apply()
            }
        }
        NotificationCenter.default.post(name: .settingsChangedByBridge, object: self)
        // The values and the new revision; the option lists are settings_inspect's.
        refreshFromHost()
        let after = settingsPages()
        return .object(["revision": .string(Self.settingsRevision(of: after)), "pages": after])
    }

    // MARK: Operations

    private static let operationNames = [
        "set", "setShortcut", "setGizmoShortcut", "resetShortcuts", "addApp", "removeApp",
        "setCredential", "clearCredential", "addSnippet", "updateSnippet", "removeSnippet", "addTerm", "updateTerm", "removeTerm",
    ]

    private func edit(for operation: GizmoValueV2, at index: Int, pages: GizmoValueV2) throws -> SettingsEdit {
        func reject(_ reason: String) -> GizmoPlatformError { .execution("operations[\(index)]: \(reason)") }
        func string(_ field: String) throws -> String {
            guard let value = operation[field]?.stringValue, !value.isEmpty else { throw reject("\(field) is required and must be a nonempty string") }
            return value
        }
        guard let op = operation["op"]?.stringValue else { throw reject("op is required; ops: " + Self.operationNames.joined(separator: ", ")) }
        switch op {
        case "set":
            return .intent(try setIntent(page: try string("page"), key: try string("key"), value: operation["value"] ?? .null, pages: pages, reject: reject))
        case "setShortcut":
            let name = try string("action")
            guard let action = GlobalShortcutAction(rawValue: name) else {
                throw reject("no shortcut action \"\(name)\"; actions: " + GlobalShortcutAction.allCases.map(\.rawValue).joined(separator: ", "))
            }
            let shortcut = try operation["shortcut"].flatMap { $0 == .null ? nil : $0 }.map { try parseShortcut($0, reject: reject) }
            return .intent(.setShortcut(action, shortcut))
        case "setGizmoShortcut":
            let raw = try string("gizmoID")
            guard let id = UUID(uuidString: raw.hasPrefix("tool.") ? String(raw.dropFirst("tool.".count)) : raw) else {
                throw reject("gizmoID \"\(raw)\" is not a gizmo's UUID; settings_inspect lists them under shortcuts.gizmos")
            }
            guard let value = operation["shortcut"], value != .null else { return .intent(.clearToolShortcut(id)) }
            return .intent(.setToolShortcut(id, try parseShortcut(value, reject: reject)))
        case "resetShortcuts":
            return .intent(.resetShortcuts)
        case "addApp":
            let name = try string("category")
            guard let category = AppCategory(rawValue: name) else {
                throw reject("no style category \"\(name)\"; categories: " + AppCategory.allCases.map(\.rawValue).joined(separator: ", "))
            }
            let bundleID = try string("bundleID")
            let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
                FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
            }
            guard let appName = operation["name"]?.stringValue ?? installed else {
                throw reject("no installed app has bundle id \"\(bundleID)\"; pass name to add it anyway")
            }
            return .intent(.addApp(bundleID: bundleID, name: appName, category: category))
        case "removeApp":
            let bundleID = try string("bundleID")
            guard settings.appsByCategory.values.contains(where: { $0.contains { $0.bundleID == bundleID } }) else {
                throw reject("no category lists \"\(bundleID)\"; settings_inspect lists apps under style.<category>Apps")
            }
            return .intent(.removeApp(bundleID))
        case "setCredential":
            let provider = try provider(try string("provider"), reject: reject)
            guard !provider.usesOAuth else {
                throw reject("\(provider.displayName) signs in with OAuth on the Mac; open Settings › Providers and press Sign in. settings_apply cannot set it.")
            }
            return .intent(.setCredential(provider, try string("apiKey")))
        case "clearCredential":
            return .intent(.signOutCloud(try provider(try string("provider"), reject: reject)))
        case "addSnippet":
            let trigger = try string("trigger"), value = try string("value")
            return .store { [snippets] in snippets.update(snippets.add(kind: .snippet).id, trigger: trigger, value: value) }
        case "updateSnippet":
            let id = try snippetID(try string("id"), kind: .snippet, reject: reject)
            let trigger = operation["trigger"]?.stringValue, value = operation["value"]?.stringValue
            guard trigger != nil || value != nil else { throw reject("updateSnippet needs trigger or value") }
            return .store { [snippets] in snippets.update(id, trigger: trigger, value: value) }
        case "removeSnippet":
            let id = try snippetID(try string("id"), kind: .snippet, reject: reject)
            return .store { [snippets] in snippets.delete(id) }
        case "addTerm":
            let term = try string("term")
            return .store { [snippets] in snippets.update(snippets.add(kind: .dictionaryTerm).id, trigger: term) }
        case "updateTerm":
            let id = try snippetID(try string("id"), kind: .dictionaryTerm, reject: reject)
            let term = try string("term")
            return .store { [snippets] in snippets.update(id, trigger: term) }
        case "removeTerm":
            let id = try snippetID(try string("id"), kind: .dictionaryTerm, reject: reject)
            return .store { [snippets] in snippets.delete(id) }
        default:
            throw reject("unknown op \"\(op)\"; ops: " + Self.operationNames.joined(separator: ", "))
        }
    }

    // MARK: set

    private func setIntent(page: String, key: String, value: GizmoValueV2, pages: GizmoValueV2,
                           reject: (String) -> GizmoPlatformError) throws -> SettingsIntent {
        guard let cells = pages[page]?.objectValue else {
            throw reject("no page \"\(page)\"; pages: " + Self.agentSettingsPages.joined(separator: ", "))
        }
        guard let cell = cells[key] else {
            throw reject("page \"\(page)\" has no key \"\(key)\"; keys: " + cells.keys.sorted().joined(separator: ", "))
        }
        let field = "\(page).\(key)"
        func enumValue() throws -> String {
            let options = cell["options"]?.arrayValue?.map { $0.stringValue ?? $0["id"]?.stringValue ?? "" } ?? []
            guard let chosen = value.stringValue else { throw reject("\(field) expects one of \(options.joined(separator: ", ")); got \(value.kindName)") }
            guard options.contains(chosen) else { throw reject("\(field) expects one of \(options.joined(separator: ", ")); got \"\(chosen)\"") }
            return chosen
        }
        func boolValue() throws -> Bool {
            guard let flag = value.boolValue else { throw reject("\(field) expects a boolean; got \(value.kindName)") }
            return flag
        }
        switch (page, key) {
        case ("general", "selectionDisplayMode"): return .setSelectionDisplayMode(SelectionDisplayMode(rawValue: try enumValue())!)
        case ("general", "floatingDefaultMode"): return .setFloatingDefaultMode(FloatingButtonDefaultMode(rawValue: try enumValue())!)
        case ("general", "invisibilityEnabled"):
            let wanted = try boolValue()
            // The host only has a toggle; a no-op keeps the batch idempotent.
            return wanted == settings.invisibilityEnabled ? .refreshBootstrap : .toggleInvisibility
        case ("general", "notesAccessEnabled"): return .setNotesAccess(try boolValue())
        case ("general", "speechUsesOpenAI"): return .setSpeechUsesOpenAI(try boolValue())
        case ("general", "launchAtLogin"):
            guard isAppBundle else { throw reject("\(field) is not available: Gizmate is not running from an app bundle") }
            return .setLaunchAtLogin(try boolValue())
        case ("aboutYou", "text"):
            guard let text = value.stringValue else { throw reject("\(field) expects a string; got \(value.kindName)") }
            guard text.count <= UserAboutContext.maxLength else {
                throw reject("\(field) is \(text.count) characters; the maximum is \(UserAboutContext.maxLength)")
            }
            return .setAboutYou(text)
        case ("languages", _):
            let ids = TranslationLanguage.all.map(\.id)
            guard let chosen = value.stringValue, ids.contains(chosen) else {
                throw reject("\(field) expects one of \(ids.joined(separator: ", ")); got \(value.stringValue.map { "\"\($0)\"" } ?? value.kindName)")
            }
            let language = TranslationLanguage.language(id: chosen)
            switch key {
            case "targetLanguage": return .setTargetLanguage(language)
            case "draftTargetLanguage": return .setDraftTargetLanguage(language)
            default: return .setWritingToggleAlternate(language)
            }
        case ("models", _):
            if key.hasSuffix("Thinking"), let scope = Self.scope(named: String(key.dropLast("Thinking".count))) {
                return .setThinkingLevel(ThinkingLevel(rawValue: try enumValue())!, scope)
            }
            guard key.hasSuffix("Model"), let scope = Self.scope(named: String(key.dropLast("Model".count))) else { break }
            guard let id = value.stringValue else { throw reject("\(field) expects a model id from settings_inspect's options.models; got \(value.kindName)") }
            guard Self.modelIDs(offeredFor: scope).contains(id) else {
                let elsewhere = ModelUseScope.allCases.filter { Self.modelIDs(offeredFor: $0).contains(id) }.map(Self.agentName(of:))
                guard !elsewhere.isEmpty else { throw reject("no model \"\(id)\"; settings_inspect lists every model under options.models") }
                throw reject("\(field) takes a model whose scopes include \(Self.agentName(of: scope)); \"\(id)\" is offered for \(elsewhere.joined(separator: ", "))")
            }
            let model = LLMModel.option(id: id)
            if let provider = model.cloudProvider, !hasCredentials(provider) {
                throw reject("model \"\(id)\" needs a credential for \(provider.displayName); call settings_apply with setCredential {provider: \"\(provider.rawValue)\", apiKey} first, or choose a model whose option says ready")
            }
            return .chooseModel(id, scope)
        case ("style", _):
            if key.hasSuffix("Style"), let category = AppCategory(rawValue: String(key.dropLast("Style".count))) {
                return .setWritingStyle(WritingStyle(rawValue: try enumValue())!, category)
            }
            if key.hasSuffix("Apps") { throw reject("\(field) is edited with addApp and removeApp, not set") }
        case ("providers", _): throw reject("\(field) is a secret; use setCredential or clearCredential")
        case ("shortcuts", _): throw reject("\(field) is edited with setShortcut, setGizmoShortcut or resetShortcuts")
        case ("dictionary", _): throw reject("\(field) is edited with addTerm, updateTerm and removeTerm")
        case ("snippets", _): throw reject("\(field) is edited with addSnippet, updateSnippet and removeSnippet")
        default: break
        }
        throw reject("\(field) cannot be set")
    }

    // MARK: Values

    private func provider(_ name: String, reject: (String) -> GizmoPlatformError) throws -> CloudProvider {
        guard let provider = CloudProvider(rawValue: name) else {
            throw reject("no provider \"\(name)\"; providers: " + CloudProvider.allCases.map(\.rawValue).joined(separator: ", "))
        }
        return provider
    }

    private func snippetID(_ raw: String, kind: SnippetKind, reject: (String) -> GizmoPlatformError) throws -> UUID {
        let page = kind == .snippet ? "snippets" : "dictionary"
        guard let id = UUID(uuidString: raw), snippets.snippets.contains(where: { $0.id == id && $0.kind == kind }) else {
            throw reject("no \(kind == .snippet ? "snippet" : "dictionary term") with id \"\(raw)\"; settings_inspect lists them under \(page)")
        }
        return id
    }

    /// `{kind:"combo", keyCode, modifiers, keyEquivalent?, keyDisplay?}`,
    /// `{kind:"doubleTap", modifiers}`, `{kind:"mouseButton", button}` or
    /// `{kind:"trackpadTap", fingers}`: the shapes settings_inspect returns.
    private func parseShortcut(_ value: GizmoValueV2, reject: (String) -> GizmoPlatformError) throws -> GlobalShortcut {
        guard let kindName = value["kind"]?.stringValue, let kind = GlobalShortcut.Kind(rawValue: kindName) else {
            throw reject("shortcut.kind must be one of combo, doubleTap, mouseButton, trackpadTap")
        }
        func number(_ field: String) throws -> UInt32 {
            guard let raw = value[field]?.numberValue, raw >= 0, let integer = UInt32(exactly: raw) else {
                throw reject("shortcut.\(field) must be a nonnegative integer for kind \(kindName)")
            }
            return integer
        }
        let shortcut: GlobalShortcut
        switch kind {
        case .combo:
            let keyCode = try number("keyCode")
            let modifiers = NSEvent.ModifierFlags(rawValue: UInt(try number("modifiers")))
            shortcut = GlobalShortcut(keyCode: keyCode, modifiers: modifiers,
                keyEquivalent: value["keyEquivalent"]?.stringValue ?? ShortcutKeyFormatter.menuEquivalent(keyCode: keyCode, characters: nil),
                keyDisplay: value["keyDisplay"]?.stringValue ?? ShortcutKeyFormatter.displayName(keyCode: keyCode, characters: nil))
            guard shortcut.isValid else { throw reject("a combo shortcut needs a key and at least one of control, option, shift, command in modifiers (⌃ 262144, ⌥ 524288, ⇧ 131072, ⌘ 1048576)") }
        case .doubleTap:
            shortcut = GlobalShortcut(doubleTapModifier: NSEvent.ModifierFlags(rawValue: UInt(try number("modifiers"))))
            guard shortcut.isValid else { throw reject("a doubleTap shortcut takes exactly one modifier: ⌃ 262144, ⌥ 524288, ⇧ 131072 or ⌘ 1048576") }
        case .mouseButton:
            shortcut = GlobalShortcut(mouseButton: try number("button"))
            guard shortcut.isValid else { throw reject("a mouseButton shortcut needs button 2 or higher; 0 and 1 are the left and right buttons") }
        case .trackpadTap:
            shortcut = GlobalShortcut(trackpadTap: try number("fingers"))
            guard shortcut.isValid else { throw reject("a trackpadTap shortcut needs fingers 3 to 5") }
        }
        return shortcut
    }
}
