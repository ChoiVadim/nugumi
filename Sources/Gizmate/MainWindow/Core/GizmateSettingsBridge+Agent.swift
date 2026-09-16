import CryptoKit
import Foundation
import GizmateToolAgentCore

extension Notification.Name {
    /// Posted by a bridge that changed settings on behalf of an agent, so
    /// every other bridge (the open Settings window's) re-reads the host.
    static let settingsChangedByBridge = Notification.Name("com.gizmate.app.settingsChangedByBridge")
}

/// The agent's view of Settings: every page's values under one revision.
/// Read through the same snapshot the pages bind to, so an agent and the
/// window cannot disagree. Spec: docs/superpowers/specs/2026-09-16-agent-settings-access.md.
extension GizmateSettingsBridge {
    /// The pages an agent can read and write, in sidebar order. Insights and
    /// Help have nothing to set.
    static let agentSettingsPages = ["general", "models", "providers", "shortcuts", "style", "languages", "aboutYou", "dictionary", "snippets"]

    func inspectSettings() -> GizmoValueV2 {
        refreshFromHost()
        let pages = settingsPages()
        return .object(["revision": .string(Self.settingsRevision(of: pages)), "options": settingsOptions(), "pages": pages])
    }

    /// The two long option lists, once each. Every model cell used to carry
    /// every model it could take, and every language cell every language, so
    /// a three-value change read and returned 92.7K characters (tester1 round
    /// 3, request 11). They stay out of the revision too: a model turning
    /// ready is not a change to Settings, and it moved the revision under an
    /// agent that had changed nothing.
    func settingsOptions() -> GizmoValueV2 {
        let offered = Dictionary(uniqueKeysWithValues: ModelUseScope.allCases.map { scope in
            (scope, Set(ModelGrouping.offered(for: scope).flatMap(\.models).map(\.id)))
        })
        var seen: Set<String> = []
        var models: [GizmoValueV2] = []
        for scope in ModelUseScope.allCases {
            for group in ModelGrouping.offered(for: scope) {
                for model in group.models where seen.insert(model.id).inserted {
                    let scopes = ModelUseScope.allCases.filter { offered[$0]?.contains(model.id) == true }
                    models.append(.object([
                        "id": .string(model.id), "name": .string(model.displayName), "provider": .string(group.title),
                        "ready": .bool(modelIsUsable(model)), "vision": .bool(model.supportsImages),
                        "contextTokens": .number(Double(model.contextWindow)),
                        "scopes": .array(scopes.map { .string(Self.agentName(of: $0)) }),
                    ]))
                }
            }
        }
        let languages = TranslationLanguage.all.map { GizmoValueV2.object(["id": .string($0.id), "name": .string($0.displayName)]) }
        return .object(["models": .array(models), "languages": .array(languages)])
    }

    /// The models a scope's cell takes: its picker's list.
    static func modelIDs(offeredFor scope: ModelUseScope) -> Set<String> {
        Set(ModelGrouping.offered(for: scope).flatMap(\.models).map(\.id))
    }

    /// A fingerprint of the whole document rather than a counter: settings
    /// are written from the window, the menu bar, credential sheets and the
    /// About you editor, and a counter would have to reach all of them.
    static func settingsRevision(of pages: GizmoValueV2) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(pages)) ?? Data()
        return String(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(16))
    }

    func settingsPages() -> GizmoValueV2 {
        .object([
            "general": generalPage(), "models": modelsPage(), "providers": providersPage(),
            "shortcuts": shortcutsPage(), "style": stylePage(), "languages": languagesPage(),
            "aboutYou": aboutYouPage(), "dictionary": dictionaryPage(), "snippets": snippetsPage(),
        ])
    }

    // MARK: Cells

    private func cell(_ value: GizmoValueV2, type: String, _ extra: [String: GizmoValueV2] = [:]) -> GizmoValueV2 {
        var fields = extra
        fields["value"] = value
        fields["type"] = .string(type)
        return .object(fields)
    }

    private func enumCell(_ value: String, options: [String]) -> GizmoValueV2 {
        cell(.string(value), type: "enum", ["options": .array(options.map(GizmoValueV2.string))])
    }

    // MARK: Pages

    private func generalPage() -> GizmoValueV2 {
        .object([
            "selectionDisplayMode": enumCell(settings.selectionDisplayMode.rawValue, options: SelectionDisplayMode.allCases.map(\.rawValue)),
            "floatingDefaultMode": enumCell(settings.floatingDefaultMode.rawValue, options: FloatingButtonDefaultMode.allCases.map(\.rawValue)),
            "invisibilityEnabled": cell(.bool(settings.invisibilityEnabled), type: "boolean"),
            "notesAccessEnabled": cell(.bool(settings.notesAccessEnabled), type: "boolean"),
            "speechUsesOpenAI": cell(.bool(settings.speechUsesOpenAI), type: "boolean"),
            "launchAtLogin": cell(.bool(settings.launchAtLogin), type: "boolean", ["available": .bool(isAppBundle)]),
        ])
    }

    static func agentName(of scope: ModelUseScope) -> String {
        switch scope {
        case .fast: return "fast"
        case .standard: return "standard"
        case .deep: return "deep"
        }
    }

    static func scope(named name: String) -> ModelUseScope? {
        ModelUseScope.allCases.first { agentName(of: $0) == name }
    }

    /// Whether a model can serve a request right now: the picker's rule.
    func modelIsUsable(_ model: LLMModel) -> Bool {
        if let provider = model.cloudProvider { return hasCredentials(provider) }
        return bootstrap.isReady(for: model.id, requiresAccount: model.isCloud)
    }

    private func modelsPage() -> GizmoValueV2 {
        var page: [String: GizmoValueV2] = [:]
        for scope in ModelUseScope.allCases {
            let name = Self.agentName(of: scope)
            page[name + "Model"] = cell(.string(settings.modelID(for: scope)), type: "model", ["scope": .string(name)])
            page[name + "Thinking"] = enumCell(settings.thinkingLevel(for: scope).rawValue, options: ThinkingLevel.allCases.map(\.rawValue))
        }
        return .object(page)
    }

    private func providersPage() -> GizmoValueV2 {
        var page: [String: GizmoValueV2] = [:]
        for provider in CloudProvider.allCases {
            page[provider.rawValue] = cell(.string(hasCredentials(provider) ? "set" : "not set"), type: "secret", [
                "auth": .string(provider.usesOAuth ? "oauth" : "apiKey"),
                "name": .string(provider.displayName),
            ])
        }
        return .object(page)
    }

    static func shortcutValue(_ shortcut: GlobalShortcut) -> GizmoValueV2 {
        .object([
            "kind": .string(shortcut.kind.rawValue),
            "keyCode": .number(Double(shortcut.keyCode)),
            "modifiers": .number(Double(shortcut.modifiers.rawValue)),
            "keyEquivalent": .string(shortcut.keyEquivalent),
            "keyDisplay": .string(shortcut.keyDisplay),
            "display": .string(shortcut.displayString),
        ])
    }

    private func shortcutsPage() -> GizmoValueV2 {
        var page: [String: GizmoValueV2] = [:]
        for action in GlobalShortcutAction.allCases {
            page[action.rawValue] = cell(Self.shortcutValue(settings.shortcut(for: action)), type: "shortcut",
                                         ["default": Self.shortcutValue(action.defaultShortcut)])
        }
        var gizmos: [String: GizmoValueV2] = [:]
        for (id, shortcut) in settings.toolShortcuts { gizmos[id.uuidString] = Self.shortcutValue(shortcut) }
        page["gizmos"] = cell(.object(gizmos), type: "shortcuts")
        return .object(page)
    }

    private func stylePage() -> GizmoValueV2 {
        var page: [String: GizmoValueV2] = [:]
        for category in AppCategory.allCases {
            page[category.rawValue + "Style"] = enumCell(settings.writingStyle(for: category).rawValue, options: WritingStyle.allCases.map(\.rawValue))
            page[category.rawValue + "Apps"] = cell(.array(settings.apps(for: category).map {
                .object(["bundleID": .string($0.bundleID), "name": .string($0.name)])
            }), type: "apps")
        }
        return .object(page)
    }

    private func languagesPage() -> GizmoValueV2 {
        .object([
            "targetLanguage": cell(.string(settings.targetLanguage.id), type: "language"),
            "draftTargetLanguage": cell(.string(settings.draftTargetLanguage.id), type: "language"),
            "writingToggleAlternate": cell(.string(settings.writingToggleAlternate.id), type: "language"),
        ])
    }

    private func aboutYouPage() -> GizmoValueV2 {
        .object(["text": cell(.string(settings.aboutYou), type: "text", ["maxLength": .number(Double(UserAboutContext.maxLength))])])
    }

    private func dictionaryPage() -> GizmoValueV2 {
        let terms = snippets.snippets.filter { $0.kind == .dictionaryTerm }.map {
            GizmoValueV2.object(["id": .string($0.id.uuidString), "term": .string($0.trigger)])
        }
        return .object(["terms": cell(.array(terms), type: "list")])
    }

    private func snippetsPage() -> GizmoValueV2 {
        let items = snippets.snippets.filter { $0.kind == .snippet }.map {
            GizmoValueV2.object(["id": .string($0.id.uuidString), "trigger": .string($0.trigger), "value": .string($0.value)])
        }
        return .object(["snippets": cell(.array(items), type: "list")])
    }
}
