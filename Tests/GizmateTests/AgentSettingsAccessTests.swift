import AppKit
import Combine
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// `settings_inspect` / `settings_apply`: a connected agent has the person's
/// access to Settings through the same bridge contract the window uses.
/// Spec: docs/superpowers/specs/2026-09-16-agent-settings-access.md.
@MainActor
final class AgentSettingsAccessTests: XCTestCase {
    private var stub: AgentSettingsStubHost!
    private var bridge: GizmateSettingsBridge!
    private var host: GizmoHostTools!
    private var directory: URL!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("agent-settings-\(UUID().uuidString)"))
        stub = AgentSettingsStubHost(directory: directory)
        bridge = GizmateSettingsBridge(host: stub)
        let platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)), settings: bridge)
    }

    override func tearDown() {
        stub.cleanUp()
        try? FileManager.default.removeItem(at: directory)
    }

    private func inspect() async throws -> GizmoValueV2 {
        try await host.handle("settings.inspect", params: .object([:]), sessionID: "mcp")
    }

    func testInspectCoversEveryPageWithTypedCells() async throws {
        let document = try await inspect()
        let revision = try XCTUnwrap(document["revision"]?.stringValue)
        XCTAssertEqual(revision.count, 16)
        XCTAssertNotNil(revision.range(of: "^[0-9a-f]{16}$", options: .regularExpression))
        let pages = try XCTUnwrap(document["pages"]?.objectValue)

        let sidebar = MainWindowSection.settingsGroups.flatMap(\.pages).filter { ![.insights, .help].contains($0) }.map(\.rawValue)
        XCTAssertEqual(Set(pages.keys), Set(sidebar), "every settings page with values is a page here")
        XCTAssertEqual(Set(pages.keys), Set(GizmateSettingsBridge.agentSettingsPages))

        let types: Set<String> = ["boolean", "enum", "model", "language", "text", "secret", "shortcut", "shortcuts", "apps", "list"]
        for (page, cells) in pages {
            let cells = try XCTUnwrap(cells.objectValue, page)
            XCTAssertFalse(cells.isEmpty, "\(page) has values")
            for (key, cell) in cells {
                XCTAssertNotNil(cell["value"], "\(page).\(key) has a value")
                let type = try XCTUnwrap(cell["type"]?.stringValue, "\(page).\(key) has a type")
                XCTAssertTrue(types.contains(type), "\(page).\(key) type \(type)")
                if type == "enum" { XCTAssertFalse(cell["options"]?.arrayValue?.isEmpty ?? true, "\(page).\(key) lists its options") }
            }
        }

        XCTAssertEqual(pages["general"]?["selectionDisplayMode"]?["options"], .array([.string("floatingBar"), .string("off")]))
        XCTAssertEqual(pages["general"]?["launchAtLogin"]?["available"], .bool(false), "no app bundle in tests")
        XCTAssertEqual(pages["models"]?["standardThinking"]?["value"], .string("medium"))
        XCTAssertEqual(pages["models"]?["fastModel"]?["scope"], .string("fast"))
        let model = try XCTUnwrap(document["options"]?["models"]?.arrayValue?.first)
        XCTAssertNotNil(model["id"]?.stringValue); XCTAssertNotNil(model["name"]?.stringValue)
        XCTAssertNotNil(model["provider"]?.stringValue); XCTAssertNotNil(model["ready"]?.boolValue)
        XCTAssertNotNil(model["vision"]?.boolValue); XCTAssertNotNil(model["scopes"]?.arrayValue)
        XCTAssertNotNil(model["contextTokens"]?.numberValue, "what a prompt's input is cut to fit, to design around")
        XCTAssertEqual(pages["providers"]?["openAI"]?["value"], .string("not set"))
        XCTAssertEqual(pages["providers"]?["openAI"]?["auth"], .string("apiKey"))
        XCTAssertEqual(pages["providers"]?["openAICodex"]?["auth"], .string("oauth"))
        XCTAssertEqual(pages["shortcuts"]?["askGizmate"]?["value"]?["display"], .string(GlobalShortcutAction.askGizmate.defaultShortcut.displayString))
        XCTAssertEqual(pages["style"]?["emailStyle"]?["options"], .array([.string("formal"), .string("polite"), .string("casual")]))
        XCTAssertEqual(pages["languages"]?["targetLanguage"]?["value"], .string("ko"))
        XCTAssertEqual(document["options"]?["languages"]?.arrayValue?.first?["id"], .string("ru"))
        XCTAssertEqual(pages["aboutYou"]?["text"]?["value"], .string("I test things."))
        XCTAssertEqual(pages["aboutYou"]?["text"]?["maxLength"], .number(1000))
        XCTAssertEqual(pages["dictionary"]?["terms"]?["value"]?.arrayValue?.first?["term"], .string("Gizmate"))
        XCTAssertEqual(pages["snippets"]?["snippets"]?["value"]?.arrayValue?.first?["trigger"], .string("addr"))

        let again = try await inspect()
        XCTAssertEqual(again["revision"], document["revision"], "the same values fingerprint the same")
    }
}

@MainActor
extension AgentSettingsAccessTests {
    private func apply(_ revision: GizmoValueV2?, _ operations: [GizmoValueV2]) async throws -> GizmoValueV2 {
        try await host.handle("settings.apply", params: .object(["expectedRevision": revision ?? .null, "operations": .array(operations)]), sessionID: "mcp")
    }

    private func failure(_ revision: GizmoValueV2?, _ operations: [GizmoValueV2]) async -> String {
        do { _ = try await apply(revision, operations); return "no error" } catch { return MCPSession.errorText(error) }
    }

    private func set(_ page: String, _ key: String, _ value: GizmoValueV2) -> GizmoValueV2 {
        .object(["op": .string("set"), "page": .string(page), "key": .string(key), "value": value])
    }

    func testApplyChangesWhatThePageShowsAndMovesTheRevision() async throws {
        let before = try await inspect()
        let combo: GizmoValueV2 = .object(["kind": .string("combo"), "keyCode": .number(0), "modifiers": .number(Double(NSEvent.ModifierFlags.command.rawValue)), "keyDisplay": .string("A"), "keyEquivalent": .string("a")])
        let after = try await apply(before["revision"], [
            set("languages", "targetLanguage", .string("ja")),
            set("style", "emailStyle", .string("formal")),
            set("models", "fastThinking", .string("high")),
            set("general", "invisibilityEnabled", .bool(true)),
            set("aboutYou", "text", .string("I write Swift.")),
            .object(["op": .string("addSnippet"), "trigger": .string("sig"), "value": .string("Best, V")]),
            .object(["op": .string("addTerm"), "term": .string("Nugumi")]),
            .object(["op": .string("setShortcut"), "action": .string("askGizmate"), "shortcut": combo]),
            .object(["op": .string("removeApp"), "bundleID": .string("com.apple.mail")]),
            .object(["op": .string("addApp"), "category": .string("workMessages"), "bundleID": .string("com.example.chat"), "name": .string("Chat")]),
        ])
        XCTAssertNotEqual(after["revision"], before["revision"], "a changed document has a new revision")
        let pages = try XCTUnwrap(after["pages"])
        XCTAssertEqual(pages["languages"]?["targetLanguage"]?["value"], .string("ja"))
        XCTAssertEqual(pages["style"]?["emailStyle"]?["value"], .string("formal"))
        XCTAssertEqual(pages["models"]?["fastThinking"]?["value"], .string("high"))
        XCTAssertEqual(pages["general"]?["invisibilityEnabled"]?["value"], .bool(true))
        XCTAssertEqual(pages["aboutYou"]?["text"]?["value"], .string("I write Swift."))
        XCTAssertEqual(pages["snippets"]?["snippets"]?["value"]?.arrayValue?.map { $0["trigger"] }, [.string("addr"), .string("sig")])
        XCTAssertEqual(pages["dictionary"]?["terms"]?["value"]?.arrayValue?.map { $0["term"] }, [.string("Gizmate"), .string("Nugumi")])
        XCTAssertEqual(pages["shortcuts"]?["askGizmate"]?["value"]?["display"], .string("⌘A"))
        XCTAssertEqual(pages["style"]?["emailApps"]?["value"], .array([]))
        XCTAssertEqual(pages["style"]?["workMessagesApps"]?["value"]?.arrayValue?.first?["name"], .string("Chat"))

        // What the Settings page binds to is the same snapshot.
        XCTAssertEqual(bridge.settings.targetLanguage.id, "ja")
        XCTAssertEqual(bridge.settings.writingStyle(for: .email), .formal)
        XCTAssertEqual(bridge.settings.textThinkingLevel, .high)
        XCTAssertTrue(bridge.settings.invisibilityEnabled)
        XCTAssertEqual(bridge.settings.aboutYou, "I write Swift.")
        XCTAssertEqual(bridge.settings.shortcut(for: .askGizmate).displayString, "⌘A")
        XCTAssertEqual(stub.snippets.usableSnippets().count, 4)

        let idempotent = try await apply(after["revision"], [set("general", "invisibilityEnabled", .bool(true))])
        XCTAssertEqual(idempotent["pages"]?["general"]?["invisibilityEnabled"]?["value"], .bool(true), "setting a toggle to its value does not flip it")
    }

    /// tester2 round 6, step 4: About you left open while an agent changed it
    /// kept showing the old text until the person navigated away and back.
    /// The page binds to this binding; an apply over MCP publishes through it,
    /// and typing into it is what settings_inspect then reads.
    func testAnOpenAboutYouPageShowsWhatAnAgentApplied() async throws {
        let page = bridge.aboutYouBinding
        var published = 0
        let watching = bridge.objectWillChange.sink { published += 1 }
        defer { watching.cancel() }

        let before = try await inspect()
        _ = try await apply(before["revision"], [set("aboutYou", "text", .string("I write in Korean and Russian."))])
        XCTAssertEqual(page.wrappedValue, "I write in Korean and Russian.", "the open page's text is the applied one, with no reload")
        XCTAssertGreaterThan(published, 0, "and the page was told to redraw")

        page.wrappedValue = "I write Swift."
        let after = try await inspect()
        XCTAssertEqual(after["pages"]?["aboutYou"]?["text"]?["value"], .string("I write Swift."), "typing goes through the same path back")
    }

    // tester1 round 3, request 11: 92.7K characters, every model listed three
    // times, for a three-value change; and a revision that moved while no value did.
    func testOptionListsComeOnceAndReadinessDoesNotMoveTheRevision() async throws {
        let document = try await inspect()
        let models = try XCTUnwrap(document["options"]?["models"]?.arrayValue)
        let ids = models.compactMap { $0["id"]?.stringValue }
        XCTAssertEqual(ids.count, Set(ids).count, "each model once")
        let offered = ModelUseScope.allCases.reduce(into: Set<String>()) { $0.formUnion(GizmateSettingsBridge.modelIDs(offeredFor: $1)) }
        XCTAssertEqual(Set(ids), offered)
        for model in models {
            let scopes = Set(model["scopes"]?.arrayValue?.compactMap(\.stringValue) ?? [])
            XCTAssertEqual(scopes.contains("standard"), model["vision"] == .bool(true), "standard takes vision models only: \(model)")
        }
        let pages = try XCTUnwrap(document["pages"]?.objectValue)
        for (page, cells) in pages {
            for (key, cell) in cells.objectValue ?? [:] {
                XCTAssertLessThanOrEqual(cell["options"]?.arrayValue?.count ?? 0, 10, "\(page).\(key) carries no long list")
            }
        }
        stub.bootstrap.ollamaInstalled = .ok
        stub.bootstrap.serverRunning = .ok
        stub.bootstrap.modelReady["gemma4"] = .ok
        let ready = try await inspect()
        XCTAssertNotEqual(ready["options"], document["options"], "gemma4 turned ready")
        XCTAssertEqual(ready["revision"], document["revision"], "and no value changed")

        let applied = try await apply(ready["revision"], [set("models", "fastModel", .string("gemma4"))])
        XCTAssertNil(applied["options"], "apply answers with the values and the new revision")
        XCTAssertEqual(applied["pages"]?["models"]?["fastModel"]?["value"], .string("gemma4"))
    }

    func testAModelCellNamesTheScopesAModelFills() async throws {
        let revision = try await inspect()["revision"]
        let noVision = try XCTUnwrap(LLMModel.all.first { $0.id == "gpt-oss:20b" })
        XCTAssertFalse(noVision.supportsImages)
        let wrongScope = await failure(revision, [set("models", "standardModel", .string(noVision.id))])
        XCTAssertEqual(wrongScope, "operations[0]: models.standardModel takes a model whose scopes include standard; \"gpt-oss:20b\" is offered for fast, deep")
        let unknown = await failure(revision, [set("models", "fastModel", .string("nope:1b"))])
        XCTAssertEqual(unknown, "operations[0]: no model \"nope:1b\"; settings_inspect lists every model under options.models")
    }

    func testStaleApplyIsRejectedWithBothRevisionsAndTheNextCall() async throws {
        let document = try await inspect()
        let current = try XCTUnwrap(document["revision"]?.stringValue)
        let message = await failure(.string("0000000000000000"), [set("languages", "targetLanguage", .string("ja"))])
        XCTAssertEqual(message, "Settings are at revision \"\(current)\", not \"0000000000000000\". Call settings_inspect and retry with its revision as expectedRevision.")
        XCTAssertEqual(bridge.settings.targetLanguage.id, "ko", "nothing changed")
        XCTAssertTrue(stub.performed.isEmpty)
    }

    func testSecretRoundTripNeverEchoesTheKey() async throws {
        let key = "sk-test-9f8e7d6c5b4a"
        let revision = try await inspect()["revision"]
        let set = try await apply(revision, [.object(["op": .string("setCredential"), "provider": .string("openAI"), "apiKey": .string(key)])])
        XCTAssertEqual(set["pages"]?["providers"]?["openAI"]?["value"], .string("set"))
        let json = String(decoding: try JSONEncoder().encode(set), as: UTF8.self)
        XCTAssertFalse(json.contains(key), "the key never comes back")
        XCTAssertFalse(json.contains("9f8e7d6c"), "not even a fragment")
        if case .setCredential(.openAI, let stored)? = stub.performed.last { XCTAssertEqual(stored, key) } else { XCTFail("the host received the key") }

        let cleared = try await apply(set["revision"], [.object(["op": .string("clearCredential"), "provider": .string("openAI")])])
        XCTAssertEqual(cleared["pages"]?["providers"]?["openAI"]?["value"], .string("not set"))

        let oauth = await failure(cleared["revision"], [.object(["op": .string("setCredential"), "provider": .string("openAICodex"), "apiKey": .string("x")])])
        XCTAssertEqual(oauth, "operations[0]: Codex signs in with OAuth on the Mac; open Settings › Providers and press Sign in. settings_apply cannot set it.")
    }

    func testApplyErrorsNameTheFieldTheOptionsAndTheOperation() async throws {
        let revision = try await inspect()["revision"]
        let page = await failure(revision, [set("colours", "x", .string("y"))])
        XCTAssertEqual(page, "operations[0]: no page \"colours\"; pages: general, models, providers, shortcuts, style, languages, aboutYou, dictionary, snippets")
        let key = await failure(revision, [set("general", "darkMode", .bool(true))])
        XCTAssertEqual(key, "operations[0]: page \"general\" has no key \"darkMode\"; keys: floatingDefaultMode, invisibilityEnabled, launchAtLogin, notesAccessEnabled, selectionDisplayMode, speechUsesOpenAI")
        let option = await failure(revision, [set("style", "emailStyle", .string("shouty"))])
        XCTAssertEqual(option, "operations[0]: style.emailStyle expects one of formal, polite, casual; got \"shouty\"")
        let type = await failure(revision, [set("general", "notesAccessEnabled", .string("yes"))])
        XCTAssertEqual(type, "operations[0]: general.notesAccessEnabled expects a boolean; got a string")
        let second = await failure(revision, [set("languages", "targetLanguage", .string("ja")), set("languages", "targetLanguage", .string("xx"))])
        XCTAssertTrue(second.hasPrefix("operations[1]: languages.targetLanguage expects one of ru, en, ko"), second)
        XCTAssertEqual(bridge.settings.targetLanguage.id, "ko", "a batch with a bad operation changes nothing")
        let bundle = await failure(revision, [set("general", "launchAtLogin", .bool(true))])
        XCTAssertEqual(bundle, "operations[0]: general.launchAtLogin is not available: Gizmate is not running from an app bundle")
        let apps = await failure(revision, [set("style", "emailApps", .array([]))])
        XCTAssertEqual(apps, "operations[0]: style.emailApps is edited with addApp and removeApp, not set")
        let cloud = try XCTUnwrap(LLMModel.all.first { $0.cloudProvider != nil })
        let model = await failure(revision, [set("models", "deepModel", .string(cloud.id))])
        XCTAssertEqual(model, "operations[0]: model \"\(cloud.id)\" needs a credential for \(cloud.cloudProvider!.displayName); call settings_apply with setCredential {provider: \"\(cloud.cloudProvider!.rawValue)\", apiKey} first, or choose a model whose option says ready")
        let shortcut = await failure(revision, [.object(["op": .string("setShortcut"), "action": .string("askGizmate"), "shortcut": .object(["kind": .string("combo"), "keyCode": .number(0), "modifiers": .number(0)])])])
        XCTAssertEqual(shortcut, "operations[0]: a combo shortcut needs a key and at least one of control, option, shift, command in modifiers (⌃ 262144, ⌥ 524288, ⇧ 131072, ⌘ 1048576)")
        let term = await failure(revision, [.object(["op": .string("removeTerm"), "id": .string("nope")])])
        XCTAssertEqual(term, "operations[0]: no dictionary term with id \"nope\"; settings_inspect lists them under dictionary")
        let op = await failure(revision, [.object(["op": .string("explode")])])
        XCTAssertTrue(op.hasPrefix("operations[0]: unknown op \"explode\"; ops: set, setShortcut"), op)
    }
}

/// A `SettingsHost` that keeps a `SettingsSnapshot` in memory and applies
/// intents to it the way the app would, with credentials in a set and the
/// stores on their own defaults suite. Everything the bridge never reaches
/// is `fatalError`, so a later need names itself.
@MainActor
final class AgentSettingsStubHost: SettingsHost {
    private let suite: String
    let defaults: UserDefaults
    var snapshot: SettingsSnapshot
    var credentials: Set<CloudProvider> = []
    var performed: [SettingsIntent] = []

    let usageStats: UsageStatsStore
    let snippets: SnippetsStore
    let notes: NotesStore
    let dock: DockStore
    let tools: ToolsStore
    let ringLayout: RingLayoutStore
    let builtInOverrides: BuiltInOverridesStore
    let folderHub: FolderHubStore

    init(directory: URL) {
        suite = "agent-settings-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        usageStats = UsageStatsStore(defaults: defaults)
        snippets = SnippetsStore(defaults: defaults)
        notes = NotesStore(defaults: defaults, imagesDirectory: directory.appendingPathComponent("NoteImages"))
        dock = DockStore(defaults: defaults)
        tools = ToolsStore(directoryURL: directory.appendingPathComponent("Tools"), migrateLegacy: false)
        ringLayout = RingLayoutStore(defaults: defaults)
        builtInOverrides = BuiltInOverridesStore(defaults: defaults)
        folderHub = FolderHubStore(defaults: defaults)
        var shortcuts: [GlobalShortcutAction: GlobalShortcut] = [:]
        for action in GlobalShortcutAction.allCases { shortcuts[action] = action.defaultShortcut }
        snapshot = SettingsSnapshot(
            targetLanguage: TranslationLanguage.language(id: "ko"), draftTargetLanguage: TranslationLanguage.language(id: "en"),
            writingToggleAlternate: TranslationLanguage.language(id: "ru"),
            floatingDefaultMode: .translate, selectionDisplayMode: .floatingBar, invisibilityEnabled: false,
            writingStyles: [:], textModelID: LLMModel.defaultModel.id, askGizmateModelID: LLMModel.defaultModel.id, deepModelID: LLMModel.defaultModel.id,
            textThinkingLevel: .low, askGizmateThinkingLevel: .medium, deepThinkingLevel: .high,
            shortcuts: shortcuts, appsByCategory: [.email: [AppRef(bundleID: "com.apple.mail", name: "Mail", isBuiltIn: false)]],
            aboutYou: "I test things."
        )
        let term = snippets.add(kind: .dictionaryTerm)
        snippets.update(term.id, trigger: "Gizmate")
        let snippet = snippets.add(kind: .snippet)
        snippets.update(snippet.id, trigger: "addr", value: "1 Infinite Loop")
    }

    func cleanUp() { UserDefaults.standard.removePersistentDomain(forName: suite) }

    func makeSettingsSnapshot() -> SettingsSnapshot { snapshot }

    func performSettingsIntent(_ intent: SettingsIntent) {
        performed.append(intent)
        switch intent {
        case .setTargetLanguage(let language): snapshot.targetLanguage = language
        case .setDraftTargetLanguage(let language): snapshot.draftTargetLanguage = language
        case .setWritingToggleAlternate(let language): snapshot.writingToggleAlternate = language
        case .setFloatingDefaultMode(let mode): snapshot.floatingDefaultMode = mode
        case .setSelectionDisplayMode(let mode): snapshot.selectionDisplayMode = mode
        case .setWritingStyle(let style, let category): snapshot.writingStyles[category] = style
        case .removeApp(let bundleID): for key in snapshot.appsByCategory.keys { snapshot.appsByCategory[key]?.removeAll { $0.bundleID == bundleID } }
        case .setThinkingLevel(let level, let scope):
            switch scope {
            case .fast: snapshot.textThinkingLevel = level
            case .standard: snapshot.askGizmateThinkingLevel = level
            case .deep: snapshot.deepThinkingLevel = level
            }
        case .chooseModel(let id, let scope):
            switch scope {
            case .fast: snapshot.textModelID = id
            case .standard: snapshot.askGizmateModelID = id
            case .deep: snapshot.deepModelID = id
            }
        case .toggleInvisibility: snapshot.invisibilityEnabled.toggle()
        case .setNotesAccess(let enabled): snapshot.notesAccessEnabled = enabled
        case .setSpeechUsesOpenAI(let enabled): snapshot.speechUsesOpenAI = enabled
        case .setLaunchAtLogin(let enabled): snapshot.launchAtLogin = enabled
        case .clearToolShortcut(let id): snapshot.toolShortcuts[id] = nil
        case .resetShortcuts: for action in GlobalShortcutAction.allCases { snapshot.shortcuts[action] = action.defaultShortcut }
        case .signOutCloud(let provider): credentials.remove(provider)
        case .setShortcut(let action, let shortcut): snapshot.shortcuts[action] = shortcut ?? action.defaultShortcut
        case .setToolShortcut(let id, let shortcut): snapshot.toolShortcuts[id] = shortcut
        case .addApp(let bundleID, let name, let category):
            snapshot.appsByCategory[category, default: []].append(AppRef(bundleID: bundleID, name: name, isBuiltIn: false))
        case .setCredential(let provider, _): credentials.insert(provider)
        case .setAboutYou(let text): snapshot.aboutYou = text
        default: break
        }
    }

    func cloudProviderHasCredentials(_ provider: CloudProvider) -> Bool { credentials.contains(provider) }
    var bootstrap = BootstrapState()
    var bootstrapState: BootstrapState { bootstrap }
    func refreshBootstrap() {}
    var ollamaModels: [OllamaModelOption] { [] }
    var appVersionString: String { "0.0" }
    var isAppBundle: Bool { false }
    var availableUpdateVersion: String? { nil }
    func installAvailableUpdate() {}
    var askConversation: AskConversationStore { fatalError("unused by AgentSettingsAccessTests") }
    var surfaceRows: SurfaceRowsCache { fatalError("unused by AgentSettingsAccessTests") }
    func refreshSurface(_ tool: GizmateTool) async -> SurfaceRefreshOutcome { fatalError("unused by AgentSettingsAccessTests") }
    func approveSurface(_ tool: GizmateTool) async -> SurfaceRefreshOutcome { fatalError("unused by AgentSettingsAccessTests") }
    func runTool(_ tool: GizmateTool, selection: String) { fatalError("unused by AgentSettingsAccessTests") }
    func performBuiltIn(_ id: RingActionID) { fatalError("unused by AgentSettingsAccessTests") }
    func presentMainWindow(section: MainWindowSection?) { fatalError("unused by AgentSettingsAccessTests") }
    func runCloudTest(for provider: CloudProvider) async -> CloudTestResult { fatalError("unused by AgentSettingsAccessTests") }
}
