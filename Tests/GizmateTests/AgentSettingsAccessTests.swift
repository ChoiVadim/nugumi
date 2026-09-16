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

        let types: Set<String> = ["boolean", "enum", "text", "secret", "shortcut", "shortcuts", "apps", "list"]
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
        let model = try XCTUnwrap(pages["models"]?["fastModel"]?["options"]?.arrayValue?.first)
        XCTAssertNotNil(model["id"]?.stringValue); XCTAssertNotNil(model["name"]?.stringValue)
        XCTAssertNotNil(model["provider"]?.stringValue); XCTAssertNotNil(model["ready"]?.boolValue)
        XCTAssertEqual(pages["providers"]?["openAI"]?["value"], .string("not set"))
        XCTAssertEqual(pages["providers"]?["openAI"]?["auth"], .string("apiKey"))
        XCTAssertEqual(pages["providers"]?["openAICodex"]?["auth"], .string("oauth"))
        XCTAssertEqual(pages["shortcuts"]?["askGizmate"]?["value"]?["display"], .string(GlobalShortcutAction.askGizmate.defaultShortcut.displayString))
        XCTAssertEqual(pages["style"]?["emailStyle"]?["options"], .array([.string("formal"), .string("polite"), .string("casual")]))
        XCTAssertEqual(pages["languages"]?["targetLanguage"]?["value"], .string("ko"))
        XCTAssertEqual(pages["languages"]?["targetLanguage"]?["options"]?.arrayValue?.first?["id"], .string("ru"))
        XCTAssertEqual(pages["aboutYou"]?["text"]?["value"], .string("I test things."))
        XCTAssertEqual(pages["aboutYou"]?["text"]?["maxLength"], .number(1000))
        XCTAssertEqual(pages["dictionary"]?["terms"]?["value"]?.arrayValue?.first?["term"], .string("Gizmate"))
        XCTAssertEqual(pages["snippets"]?["snippets"]?["value"]?.arrayValue?.first?["trigger"], .string("addr"))

        let again = try await inspect()
        XCTAssertEqual(again["revision"], document["revision"], "the same values fingerprint the same")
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
        case .setLaunchAtLogin(let enabled): snapshot.launchAtLogin = enabled
        case .clearToolShortcut(let id): snapshot.toolShortcuts[id] = nil
        case .resetShortcuts: for action in GlobalShortcutAction.allCases { snapshot.shortcuts[action] = action.defaultShortcut }
        case .signOutCloud(let provider): credentials.remove(provider)
        default: break
        }
    }

    func cloudProviderHasCredentials(_ provider: CloudProvider) -> Bool { credentials.contains(provider) }
    var bootstrapState: BootstrapState { BootstrapState() }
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
